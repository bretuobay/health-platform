package ipd

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/audit"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/encounter"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/db"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/outbox"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

const EventBedNight = "ipd.bed_night"

type Service struct {
	Pool *db.Pool
	Now  func() time.Time
	Loc  *time.Location
	Gate func(ctx context.Context, patientID string) error // need-to-know on the bedside chart
}

func notifyBoard(ctx context.Context, tx pgx.Tx) error {
	p, err := tenant.From(ctx)
	if err != nil {
		return err
	}
	_, err = tx.Exec(ctx, `select pg_notify('bed_board', $1)`, fmt.Sprintf("%s/%s", p.TenantID, p.FacilityID))
	return err
}

// ── Bed board ────────────────────────────────────────────────────────────

type Occupant struct {
	AdmissionID, PatientID, PatientName, MRN, Sex, Reason, Status string
	AdmittedAt                                                    time.Time
}

type Bed struct {
	ID, Label string
	Status    BedStatus
	Since     time.Time
	Occupant  *Occupant
}

type Ward struct {
	ID, Name, Class string
	Beds            []Bed
}

func (w Ward) Count(s BedStatus) int {
	n := 0
	for _, b := range w.Beds {
		if b.Status == s {
			n++
		}
	}
	return n
}

func (s *Service) Board(ctx context.Context) ([]Ward, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return nil, err
	}
	var out []Ward
	err = s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `select w.id, w.name, w.bed_class, b.id, b.label, b.status, b.status_at,
			a.id, a.patient_id, pt.given_name || ' ' || pt.family_name, pt.mrn, pt.sex, a.reason, a.status, a.admitted_at
			from wards w join beds b on b.ward_id = w.id
			left join admissions a on a.bed_id = b.id and a.status <> 'discharged'
			left join patients pt on pt.id = a.patient_id
			where w.facility_id = $1 order by w.name, b.label`, p.FacilityID)
		if err != nil {
			return err
		}
		defer rows.Close()
		idx := map[string]int{}
		for rows.Next() {
			var wid, wname, wclass string
			var b Bed
			var aid, pid, pname, mrn, sex, reason, astatus *string
			var admitted *time.Time
			if err := rows.Scan(&wid, &wname, &wclass, &b.ID, &b.Label, &b.Status, &b.Since,
				&aid, &pid, &pname, &mrn, &sex, &reason, &astatus, &admitted); err != nil {
				return err
			}
			if aid != nil {
				b.Occupant = &Occupant{AdmissionID: *aid, PatientID: *pid, PatientName: *pname, MRN: *mrn, Sex: *sex,
					Reason: *reason, Status: *astatus, AdmittedAt: *admitted}
			}
			i, ok := idx[wid]
			if !ok {
				i = len(out)
				idx[wid] = i
				out = append(out, Ward{ID: wid, Name: wname, Class: wclass})
			}
			out[i].Beds = append(out[i].Beds, b)
		}
		return rows.Err()
	})
	return out, err
}

func lockBed(ctx context.Context, tx pgx.Tx, bedID string) (BedStatus, error) {
	var st BedStatus
	err := tx.QueryRow(ctx, `select status from beds where id = $1 for update`, bedID).Scan(&st)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", fmt.Errorf("%w: bed", ErrNotFound)
	}
	return st, err
}

func setBed(ctx context.Context, tx pgx.Tx, bedID string, st BedStatus) error {
	_, err := tx.Exec(ctx, `update beds set status = $2, status_at = now() where id = $1`, bedID, st)
	return err
}

// SetBedStatus is for housekeeping and maintenance (cleaning → available etc.).
// Occupancy changes only through admit/transfer/discharge.
func (s *Service) SetBedStatus(ctx context.Context, bedID string, to BedStatus) error {
	if to == BedOccupied {
		return fmt.Errorf("%w: beds become occupied only by admission", ErrInvalid)
	}
	return s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		from, err := lockBed(ctx, tx, bedID)
		if err != nil {
			return err
		}
		if err := CanMoveBed(from, to); err != nil {
			return err
		}
		if err := setBed(ctx, tx, bedID, to); err != nil {
			return err
		}
		return notifyBoard(ctx, tx)
	})
}

// ── Admission / transfer ─────────────────────────────────────────────────

type AdmitCmd struct {
	PatientID, SourceEncounterID, BedID, Reason string
}

// Admit locks the bed (two clerks cannot fill one bed), opens the IPD
// encounter and records the admission in one transaction.
func (s *Service) Admit(ctx context.Context, c AdmitCmd) (string, string, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return "", "", err
	}
	if c.Reason == "" {
		return "", "", fmt.Errorf("%w: admission reason required", ErrInvalid)
	}
	var admissionID string
	var enc encounter.Encounter
	err = s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		st, err := lockBed(ctx, tx, c.BedID)
		if err != nil {
			return err
		}
		if err := CanMoveBed(st, BedOccupied); err != nil {
			return err
		}
		if enc, err = encounter.OpenInpatient(ctx, tx, c.PatientID, string(p.StaffID), s.Now()); err != nil {
			return err
		}
		err = tx.QueryRow(ctx, `insert into admissions (tenant_id, facility_id, patient_id, encounter_id, source_encounter_id,
			bed_id, admitting_doctor, reason, admitted_at) values ($1,$2,$3,$4,nullif($5,'')::uuid,$6,$7,$8,$9) returning id`,
			p.TenantID, p.FacilityID, c.PatientID, enc.ID, c.SourceEncounterID, c.BedID, p.StaffID, c.Reason, s.Now()).Scan(&admissionID)
		if db.IsCode(err, db.CodeUniqueViolation) {
			return fmt.Errorf("%w: patient is already admitted", ErrState)
		}
		if err != nil {
			return err
		}
		if err := setBed(ctx, tx, c.BedID, BedOccupied); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `insert into bed_moves (tenant_id, admission_id, to_bed, moved_by) values ($1,$2,$3,$4)`,
			p.TenantID, admissionID, c.BedID, p.StaffID); err != nil {
			return err
		}
		if err := notifyBoard(ctx, tx); err != nil {
			return err
		}
		return audit.Record(ctx, tx, audit.Event{Action: audit.ActionCreate, Resource: "ipd.admission", SubjectID: c.PatientID,
			Meta: map[string]any{"admission_id": admissionID, "bed_id": c.BedID}})
	})
	return admissionID, string(enc.ID), err
}

func (s *Service) Transfer(ctx context.Context, admissionID, toBed string) error {
	p, err := tenant.From(ctx)
	if err != nil {
		return err
	}
	return s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		var fromBed, status, patientID string
		if err := tx.QueryRow(ctx, `select bed_id, status, patient_id from admissions where id = $1 for update`, admissionID).
			Scan(&fromBed, &status, &patientID); err != nil {
			if errors.Is(err, pgx.ErrNoRows) {
				return fmt.Errorf("%w: admission", ErrNotFound)
			}
			return err
		}
		if status == "discharged" || fromBed == toBed {
			return fmt.Errorf("%w: cannot transfer this admission to that bed", ErrState)
		}
		// Lock both beds in a fixed order to avoid deadlocks between opposite transfers.
		first, second := min(fromBed, toBed), max(fromBed, toBed)
		if _, err := lockBed(ctx, tx, first); err != nil {
			return err
		}
		if _, err := lockBed(ctx, tx, second); err != nil {
			return err
		}
		to, _ := lockBed(ctx, tx, toBed)
		if err := CanMoveBed(to, BedOccupied); err != nil {
			return err
		}
		if err := setBed(ctx, tx, fromBed, BedCleaning); err != nil {
			return err
		}
		if err := setBed(ctx, tx, toBed, BedOccupied); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `update admissions set bed_id = $2 where id = $1`, admissionID, toBed); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `insert into bed_moves (tenant_id, admission_id, from_bed, to_bed, moved_by) values ($1,$2,$3,$4,$5)`,
			p.TenantID, admissionID, fromBed, toBed, p.StaffID); err != nil {
			return err
		}
		if err := notifyBoard(ctx, tx); err != nil {
			return err
		}
		return audit.Record(ctx, tx, audit.Event{Action: audit.ActionUpdate, Resource: "ipd.transfer", SubjectID: patientID,
			Meta: map[string]any{"admission_id": admissionID, "from": fromBed, "to": toBed}})
	})
}

// ── Bed-night accrual ────────────────────────────────────────────────────

type activeAdmission struct {
	ID, TenantID, FacilityID, EncounterID, PatientID, ItemID, Payer string
	AdmittedAt                                                      time.Time
}

// accrue emits one bed_night event per not-yet-charged night up to `until`.
// The tariff is the current ward's (a transfer mid-stay charges the new ward
// from the next night).
func (s *Service) accrue(ctx context.Context, tx pgx.Tx, a activeAdmission, until time.Time) (int, error) {
	n := 0
	tctx := tenant.With(ctx, tenant.Principal{TenantID: tenant.TenantID(a.TenantID), FacilityID: tenant.FacilityID(a.FacilityID)})
	for _, night := range Nights(a.AdmittedAt, until, s.Loc) {
		tag, err := tx.Exec(ctx, `insert into bed_day_charges (admission_id, night, tenant_id) values ($1, $2, $3)
			on conflict do nothing`, a.ID, night, a.TenantID)
		if err != nil {
			return n, err
		}
		if tag.RowsAffected() == 0 {
			continue // already charged
		}
		if err := outbox.Write(tctx, tx, EventBedNight, map[string]string{"admissionId": a.ID, "encounterId": a.EncounterID,
			"patientId": a.PatientID, "itemId": a.ItemID, "night": night.Format(time.DateOnly), "payer": a.Payer}); err != nil {
			return n, err
		}
		n++
	}
	return n, nil
}

// accrueNow charges any outstanding nights for one admission in its own
// committed transaction (billing creates the charges asynchronously).
func (s *Service) accrueNow(ctx context.Context, admissionID string) (int, error) {
	n := 0
	err := s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		a, err := scanActive(tx.QueryRow(ctx, activeAdmissionSQL+` where a.id = $1`, admissionID))
		if errors.Is(err, pgx.ErrNoRows) {
			return nil // discharged / no bed
		}
		if err != nil {
			return err
		}
		n, err = s.accrue(ctx, tx, a, s.Now())
		return err
	})
	return n, err
}

const activeAdmissionSQL = `select a.id, a.tenant_id, a.facility_id, a.encounter_id, a.patient_id, w.tariff_item, e.payer, a.admitted_at
	from admissions a join beds b on b.id = a.bed_id join wards w on w.id = b.ward_id join encounters e on e.id = a.encounter_id`

func scanActive(r pgx.Row) (activeAdmission, error) {
	var a activeAdmission
	err := r.Scan(&a.ID, &a.TenantID, &a.FacilityID, &a.EncounterID, &a.PatientID, &a.ItemID, &a.Payer, &a.AdmittedAt)
	return a, err
}

// AccrueAll is the scheduled job (all tenants, owner role). Safe to run any
// number of times: nights are unique per admission.
func (s *Service) AccrueAll(ctx context.Context) (int, error) {
	total := 0
	err := pgx.BeginFunc(ctx, s.Pool.Pool, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, activeAdmissionSQL+` where a.status <> 'discharged'`)
		if err != nil {
			return err
		}
		as, err := pgx.CollectRows(rows, func(r pgx.CollectableRow) (activeAdmission, error) { return scanActive(r) })
		if err != nil {
			return err
		}
		for _, a := range as {
			n, err := s.accrue(ctx, tx, a, s.Now())
			if err != nil {
				return err
			}
			total += n
		}
		return nil
	})
	return total, err
}

// RunAccrual runs AccrueAll hourly until ctx ends.
func (s *Service) RunAccrual(ctx context.Context) {
	t := time.NewTicker(time.Hour)
	defer t.Stop()
	for {
		if n, err := s.AccrueAll(ctx); err != nil {
			slog.Error("bed-night accrual", "err", err)
		} else if n > 0 {
			slog.Info("bed-night accrual", "nights", n)
		}
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}

// ── Medication administration record ─────────────────────────────────────

// HandleOrderPlaced schedules MAR doses for inpatient drug orders.
func (s *Service) HandleOrderPlaced(ctx context.Context, tx pgx.Tx, e outbox.Event) error {
	var ev struct {
		OrderID       string    `json:"orderId"`
		EncounterID   string    `json:"encounterId"`
		EncounterKind string    `json:"encounterKind"`
		Kind          string    `json:"kind"`
		Frequency     string    `json:"frequency"`
		DurationDays  int       `json:"durationDays"`
		OrderedAt     time.Time `json:"orderedAt"`
	}
	if err := json.Unmarshal(e.Payload, &ev); err != nil {
		return err
	}
	if ev.EncounterKind != "ipd" || ev.Kind != "drug" || ev.Frequency == "" {
		return nil
	}
	f, err := ParseFrequency(ev.Frequency)
	if err != nil {
		return err
	}
	var admissionID string
	if err := tx.QueryRow(ctx, `select id from admissions where encounter_id = $1`, ev.EncounterID).Scan(&admissionID); err != nil {
		return err
	}
	for _, due := range DoseTimes(f, ev.DurationDays, ev.OrderedAt, s.Loc) {
		if _, err := tx.Exec(ctx, `insert into mar_doses (tenant_id, order_id, admission_id, due_at) values ($1,$2,$3,$4)
			on conflict (order_id, due_at) do nothing`, e.TenantID, ev.OrderID, admissionID, due); err != nil {
			return err
		}
	}
	return nil
}

type Dose struct {
	ID, OrderID, Drug, Instructions, Frequency, Status, Note string
	DueAt                                                    time.Time
	RecordedAt                                               *time.Time
	Overdue                                                  bool
}

type Chart struct {
	AdmissionID, EncounterID, PatientID, PatientName, MRN, Ward, Bed, Reason, Status string
	AdmittedAt                                                                       time.Time
	Doses                                                                            []Dose
}

// Chart is the bedside view: the admission plus doses from 24 h ago to 24 h ahead.
func (s *Service) Chart(ctx context.Context, admissionID string) (Chart, error) {
	var c Chart
	err := s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		err := tx.QueryRow(ctx, `select a.id, a.encounter_id, a.patient_id, pt.given_name || ' ' || pt.family_name, pt.mrn,
			coalesce(w.name, ''), coalesce(b.label, ''), a.reason, a.status, a.admitted_at
			from admissions a join patients pt on pt.id = a.patient_id
			left join beds b on b.id = a.bed_id left join wards w on w.id = b.ward_id where a.id = $1`, admissionID).
			Scan(&c.AdmissionID, &c.EncounterID, &c.PatientID, &c.PatientName, &c.MRN, &c.Ward, &c.Bed, &c.Reason, &c.Status, &c.AdmittedAt)
		if errors.Is(err, pgx.ErrNoRows) {
			return fmt.Errorf("%w: admission", ErrNotFound)
		}
		if err != nil {
			return err
		}
		if s.Gate != nil {
			if err := s.Gate(ctx, c.PatientID); err != nil {
				return err
			}
		}
		rows, err := tx.Query(ctx, `select d.id, d.order_id, i.name, coalesce(o.instructions, ''), coalesce(o.frequency, ''),
			d.status, coalesce(d.note, ''), d.due_at, d.recorded_at
			from mar_doses d join orders o on o.id = d.order_id join catalog_items i on i.id = o.item_id
			where d.admission_id = $1 and d.due_at between $2 and $3 order by d.due_at, i.name`,
			admissionID, s.Now().Add(-24*time.Hour), s.Now().Add(24*time.Hour))
		if err != nil {
			return err
		}
		now := s.Now()
		c.Doses, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (Dose, error) {
			var d Dose
			err := r.Scan(&d.ID, &d.OrderID, &d.Drug, &d.Instructions, &d.Frequency, &d.Status, &d.Note, &d.DueAt, &d.RecordedAt)
			d.Overdue = Overdue(d.DueAt, d.Status, now)
			return d, err
		})
		if err != nil {
			return err
		}
		return audit.Record(ctx, tx, audit.Event{Action: audit.ActionRead, Resource: "ipd.chart", SubjectID: c.PatientID,
			Meta: map[string]any{"admission_id": admissionID}})
	})
	return c, err
}

// RecordDose marks a scheduled dose given/held/refused (a reason is required
// unless given).
func (s *Service) RecordDose(ctx context.Context, doseID, status, note string) error {
	p, err := tenant.From(ctx)
	if err != nil {
		return err
	}
	switch status {
	case "given":
	case "held", "refused":
		if note == "" {
			return fmt.Errorf("%w: say why the dose was %s", ErrInvalid, status)
		}
	default:
		return fmt.Errorf("%w: status must be given, held or refused", ErrInvalid)
	}
	return s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		var cur, patientID string
		var due time.Time
		err := tx.QueryRow(ctx, `select d.status, a.patient_id, d.due_at from mar_doses d join admissions a on a.id = d.admission_id
			where d.id = $1 for update of d`, doseID).Scan(&cur, &patientID, &due)
		if errors.Is(err, pgx.ErrNoRows) {
			return fmt.Errorf("%w: dose", ErrNotFound)
		}
		if err != nil {
			return err
		}
		if cur != "due" {
			return fmt.Errorf("%w: dose already recorded as %s", ErrState, cur)
		}
		if status == "given" {
			if err := CanGive(due, s.Now(), s.Loc); err != nil {
				return err
			}
		}
		if _, err := tx.Exec(ctx, `update mar_doses set status = $2, note = nullif($3, ''), recorded_by = $4, recorded_at = now()
			where id = $1`, doseID, status, note, p.StaffID); err != nil {
			return err
		}
		return audit.Record(ctx, tx, audit.Event{Action: audit.ActionUpdate, Resource: "ipd.mar", SubjectID: patientID,
			Meta: map[string]any{"dose_id": doseID, "status": status}})
	})
}

// WardRound lists current inpatients with their pending/overdue dose counts.
type RoundRow struct {
	AdmissionID, PatientName, MRN, Ward, Bed, Reason, Status string
	AdmittedAt                                               time.Time
	DueNow, Overdue                                          int
}

func (s *Service) Round(ctx context.Context) ([]RoundRow, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return nil, err
	}
	var out []RoundRow
	err = s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `select a.id, pt.given_name || ' ' || pt.family_name, pt.mrn, w.name, b.label, a.reason, a.status,
			a.admitted_at,
			(select count(*) from mar_doses d where d.admission_id = a.id and d.status = 'due' and d.due_at <= $2
			   and d.due_at >= $3),
			(select count(*) from mar_doses d where d.admission_id = a.id and d.status = 'due' and d.due_at < $3)
			from admissions a join patients pt on pt.id = a.patient_id join beds b on b.id = a.bed_id join wards w on w.id = b.ward_id
			where a.facility_id = $1 and a.status <> 'discharged' order by w.name, b.label`,
			p.FacilityID, s.Now().Add(EarliestGive), s.Now().Add(-GraceForDose))
		if err != nil {
			return err
		}
		out, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (RoundRow, error) {
			var x RoundRow
			err := r.Scan(&x.AdmissionID, &x.PatientName, &x.MRN, &x.Ward, &x.Bed, &x.Reason, &x.Status, &x.AdmittedAt,
				&x.DueNow, &x.Overdue)
			return x, err
		})
		return err
	})
	return out, err
}

// ── Discharge ────────────────────────────────────────────────────────────

type DischargeView struct {
	AdmissionID, Status string
	StartedAt           *time.Time
	Summary             map[string]string
	Signed              bool
	Checklist           Checklist
	BalancePesewas      int64
}

func (s *Service) loadDischarge(ctx context.Context, tx pgx.Tx, admissionID string) (DischargeView, string, error) {
	v := DischargeView{AdmissionID: admissionID}
	var encID string
	var summary []byte
	var signedBy *string
	err := tx.QueryRow(ctx, `select a.status, a.discharge_started_at, a.discharge_summary, a.summary_signed_by::text,
		a.take_home_done, a.encounter_id,
		coalesce((select sum(amount_pesewas) from charges c where c.encounter_id = a.encounter_id and c.status = 'open' and c.payer = 'cash'), 0)
		- coalesce((select sum(amount_pesewas) from payments m where m.encounter_id = a.encounter_id and m.status = 'succeeded'), 0),
		exists(select 1 from diagnoses d where d.encounter_id = a.encounter_id),
		(select count(*) from mar_doses d where d.admission_id = a.id and d.status = 'due' and d.due_at > now())
		from admissions a where a.id = $1`, admissionID).
		Scan(&v.Status, &v.StartedAt, &summary, &signedBy, &v.Checklist.TakeHomeDone, &encID, &v.BalancePesewas,
			&v.Checklist.Diagnosed, &v.Checklist.PendingDoses)
	if errors.Is(err, pgx.ErrNoRows) {
		return v, "", fmt.Errorf("%w: admission", ErrNotFound)
	}
	if err != nil {
		return v, "", err
	}
	if len(summary) > 0 {
		_ = json.Unmarshal(summary, &v.Summary)
	}
	v.Signed = signedBy != nil
	v.Checklist.SummarySigned = v.Signed
	v.Checklist.BillSettled = v.BalancePesewas <= 0
	return v, encID, nil
}

// draftSummary pre-fills the discharge summary from the record so the doctor
// edits rather than writes: diagnoses, abnormal verified results, medicines.
func draftSummary(ctx context.Context, tx pgx.Tx, encID, reason string) (map[string]string, error) {
	var dx, results, meds string
	err := tx.QueryRow(ctx, `select
		coalesce((select string_agg(d.icd10_code || ' ' || c.title, '; ' order by d.is_primary desc)
		          from diagnoses d join icd10_codes c on c.code = d.icd10_code where d.encounter_id = $1), ''),
		coalesce((select string_agg(a.name || ' ' || coalesce(r.value_num::text, r.value_text) || coalesce(' ' || a.unit, '') || ' (' || r.flag || ')', '; ')
		          from orders o join lab_results r on r.order_id = o.id join lab_analytes a on a.id = r.analyte_id
		          where o.encounter_id = $1 and o.status = 'completed' and r.flag <> 'normal'), ''),
		coalesce((select string_agg(i.name || coalesce(' ' || o.frequency, '') || coalesce(' x' || o.duration_days || 'd', ''), '; ')
		          from orders o join catalog_items i on i.id = o.item_id where o.encounter_id = $1 and o.kind = 'drug'), '')`,
		encID).Scan(&dx, &results, &meds)
	return map[string]string{"reason": reason, "diagnoses": dx, "keyResults": results, "treatment": meds,
		"dischargeMedication": "", "followUp": "Review at OPD in 1 week"}, err
}

func (s *Service) StartDischarge(ctx context.Context, admissionID string) (DischargeView, error) {
	var v DischargeView
	if _, err := s.accrueNow(ctx, admissionID); err != nil { // the final bill starts complete
		return v, err
	}
	err := s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		var status, encID, reason, patientID string
		if err := tx.QueryRow(ctx, `select status, encounter_id, reason, patient_id from admissions where id = $1 for update`,
			admissionID).Scan(&status, &encID, &reason, &patientID); err != nil {
			if errors.Is(err, pgx.ErrNoRows) {
				return fmt.Errorf("%w: admission", ErrNotFound)
			}
			return err
		}
		if status == "admitted" {
			draft, err := draftSummary(ctx, tx, encID, reason)
			if err != nil {
				return err
			}
			b, _ := json.Marshal(draft)
			if _, err := tx.Exec(ctx, `update admissions set status = 'discharge_pending', discharge_started_at = $2,
				discharge_summary = $3 where id = $1`, admissionID, s.Now(), b); err != nil {
				return err
			}
			if err := notifyBoard(ctx, tx); err != nil {
				return err
			}
			if err := audit.Record(ctx, tx, audit.Event{Action: audit.ActionUpdate, Resource: "ipd.discharge_start",
				SubjectID: patientID, Meta: map[string]any{"admission_id": admissionID}}); err != nil {
				return err
			}
		} else if status == "discharged" {
			return fmt.Errorf("%w: already discharged", ErrState)
		}
		var err error
		v, _, err = s.loadDischarge(ctx, tx, admissionID)
		return err
	})
	return v, err
}

func (s *Service) Discharge(ctx context.Context, admissionID string) (DischargeView, error) {
	var v DischargeView
	err := s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		var err error
		v, _, err = s.loadDischarge(ctx, tx, admissionID)
		return err
	})
	return v, err
}

// SignSummary stores the doctor's final summary.
func (s *Service) SignSummary(ctx context.Context, admissionID string, body map[string]string) error {
	p, err := tenant.From(ctx)
	if err != nil {
		return err
	}
	if body["diagnoses"] == "" || body["followUp"] == "" {
		return fmt.Errorf("%w: summary needs diagnoses and follow-up", ErrInvalid)
	}
	b, _ := json.Marshal(body)
	return s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		tag, err := tx.Exec(ctx, `update admissions set discharge_summary = $2, summary_signed_by = $3
			where id = $1 and status = 'discharge_pending'`, admissionID, b, p.StaffID)
		if err == nil && tag.RowsAffected() == 0 {
			return fmt.Errorf("%w: start the discharge first", ErrState)
		}
		return err
	})
}

func (s *Service) TakeHomeDone(ctx context.Context, admissionID string) error {
	return s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		tag, err := tx.Exec(ctx, `update admissions set take_home_done = true where id = $1 and status = 'discharge_pending'`, admissionID)
		if err == nil && tag.RowsAffected() == 0 {
			return fmt.Errorf("%w: start the discharge first", ErrState)
		}
		return err
	})
}

// Complete discharges: final bed-night accrual, remaining doses held, bed to
// cleaning, encounter closed (→ NHIS claim). Returns minutes since start.
func (s *Service) Complete(ctx context.Context, admissionID string) (int, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return 0, err
	}
	// A midnight may have passed since the discharge started: charge it (committed)
	// and send the patient back to billing rather than discharging with a balance.
	if n, err := s.accrueNow(ctx, admissionID); err != nil {
		return 0, err
	} else if n > 0 {
		return 0, fmt.Errorf("%w: %d new bed-night charge(s) were added; settle the bill and retry", ErrState, n)
	}
	minutes := 0
	err = s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `select 1 from admissions where id = $1 for update`, admissionID); err != nil {
			return err
		}
		v, encID, err := s.loadDischarge(ctx, tx, admissionID)
		if err != nil {
			return err
		}
		if v.Status != "discharge_pending" {
			return fmt.Errorf("%w: start the discharge first", ErrState)
		}
		if missing := v.Checklist.Missing(); len(missing) > 0 {
			return &IncompleteError{Missing: missing}
		}
		var patientID string
		if err := tx.QueryRow(ctx, `select patient_id from admissions where id = $1`, admissionID).Scan(&patientID); err != nil {
			return err
		}
		var bedID string
		if err := tx.QueryRow(ctx, `select bed_id from admissions where id = $1`, admissionID).Scan(&bedID); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `update mar_doses set status = 'held', note = 'Discharged', recorded_by = $2, recorded_at = now()
			where admission_id = $1 and status = 'due'`, admissionID, p.StaffID); err != nil {
			return err
		}
		if err := setBed(ctx, tx, bedID, BedCleaning); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `update admissions set status = 'discharged', discharged_at = $2, bed_id = null where id = $1`,
			admissionID, s.Now()); err != nil {
			return err
		}
		if err := encounter.CloseForDischarge(ctx, tx, encounter.ID(encID), string(p.StaffID), s.Now()); err != nil {
			return err
		}
		if v.StartedAt != nil {
			minutes = DischargeMinutes(*v.StartedAt, s.Now())
		}
		if err := notifyBoard(ctx, tx); err != nil {
			return err
		}
		return audit.Record(ctx, tx, audit.Event{Action: audit.ActionUpdate, Resource: "ipd.discharged", SubjectID: patientID,
			Meta: map[string]any{"admission_id": admissionID, "minutes": minutes}})
	})
	return minutes, err
}

// IncompleteError lists the checklist items still blocking discharge.
type IncompleteError struct{ Missing []string }

func (e *IncompleteError) Error() string {
	return fmt.Sprintf("discharge blocked: %d item(s) outstanding", len(e.Missing))
}
