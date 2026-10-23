package encounter

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/audit"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/db"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/outbox"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

type PostgresUoW struct{ Pool *db.Pool }

func (u PostgresUoW) InTx(ctx context.Context, fn func(Store) error) error {
	return u.Pool.InTx(ctx, func(tx pgx.Tx) error { return fn(pgStore{tx}) })
}

type pgStore struct{ tx pgx.Tx }

const encCols = `id, kind, patient_id, coalesce(token_id::text, ''), payer, status, clinician_id, opened_at`

func scanEnc(row pgx.Row) (Encounter, error) {
	var e Encounter
	err := row.Scan(&e.ID, &e.Kind, &e.PatientID, &e.TokenID, &e.Payer, &e.Status, &e.ClinicianID, &e.OpenedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return Encounter{}, ErrNotFound
	}
	return e, err
}

// PatientContext reads the patient's payer and allergies. This is a read-only
// look into the patient context's tables. Acceptable inside the monolith; it
// becomes a patient-context query API if the contexts ever split.
func (s pgStore) PatientContext(ctx context.Context, patientID string) (Payer, []string, error) {
	var hasNHIS bool
	if err := s.tx.QueryRow(ctx, `select nhis_number is not null from patients where id = $1`, patientID).Scan(&hasNHIS); err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return "", nil, fmt.Errorf("%w: unknown patient", ErrInvalid)
		}
		return "", nil, err
	}
	rows, err := s.tx.Query(ctx, `select substance from patient_allergies where patient_id = $1`, patientID)
	if err != nil {
		return "", nil, err
	}
	allergies, err := pgx.CollectRows(rows, pgx.RowTo[string])
	payer := PayerCash
	if hasNHIS {
		payer = PayerNHIS // eligibility/expiry check against NHIA comes in Phase 2
	}
	return payer, allergies, err
}

func (s pgStore) FindByToken(ctx context.Context, tokenID string) (Encounter, bool, error) {
	e, err := scanEnc(s.tx.QueryRow(ctx, `select `+encCols+` from encounters where token_id = $1`, tokenID))
	if errors.Is(err, ErrNotFound) {
		return Encounter{}, false, nil
	}
	return e, err == nil, err
}

// OpenInpatient creates the IPD encounter inside the caller's transaction.
// The IPD context uses it at admission so encounter rows are only ever written here.
func OpenInpatient(ctx context.Context, tx pgx.Tx, patientID, clinicianID string, at time.Time) (Encounter, error) {
	st := pgStore{tx}
	payer, _, err := st.PatientContext(ctx, patientID)
	if err != nil {
		return Encounter{}, err
	}
	return st.Insert(ctx, Encounter{Kind: "ipd", PatientID: patientID, Payer: payer, Status: StatusOpen,
		ClinicianID: clinicianID, OpenedAt: at})
}

// CloseForDischarge closes an inpatient encounter inside the IPD discharge
// transaction and emits encounter.closed (claims and queue consume it).
func CloseForDischarge(ctx context.Context, tx pgx.Tx, id ID, by string, at time.Time) error {
	st := pgStore{tx}
	e, err := st.Get(ctx, id)
	if err != nil {
		return err
	}
	n, err := st.DiagnosisCount(ctx, id)
	if err != nil {
		return err
	}
	if err := CanClose(e, n); err != nil {
		return err
	}
	if err := st.Close(ctx, id, by, at); err != nil {
		return err
	}
	return st.Emit(ctx, EventClosed, Closed{EncounterID: string(id), PatientID: e.PatientID})
}

func (s pgStore) Insert(ctx context.Context, e Encounter) (Encounter, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return Encounter{}, err
	}
	kind := e.Kind
	if kind == "" {
		kind = "opd"
	}
	return scanEnc(s.tx.QueryRow(ctx, `insert into encounters (tenant_id, facility_id, patient_id, token_id, payer, status, clinician_id, opened_at, kind)
		values ($1, $2, $3, nullif($4, '')::uuid, $5, $6, $7, $8, $9) returning `+encCols,
		p.TenantID, p.FacilityID, e.PatientID, e.TokenID, e.Payer, e.Status, e.ClinicianID, e.OpenedAt, kind))
}

func (s pgStore) Get(ctx context.Context, id ID) (Encounter, error) {
	return scanEnc(s.tx.QueryRow(ctx, `select `+encCols+` from encounters where id = $1`, id))
}

func (s pgStore) InsertVitals(ctx context.Context, id ID, v Vitals) error {
	p, _ := tenant.From(ctx)
	_, err := s.tx.Exec(ctx, `insert into vitals (id, tenant_id, encounter_id, recorded_by, recorded_at,
		systolic, diastolic, pulse, temp_c, resp_rate, spo2, weight_kg)
		values (coalesce(nullif($12,'')::uuid, gen_random_uuid()),$1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)
		on conflict (id) do nothing`, // offline replay is a no-op
		p.TenantID, id, v.RecordedBy, v.RecordedAt, v.Systolic, v.Diastolic, v.Pulse, v.TempC, v.RespRate, v.SpO2, v.WeightKg, v.ID)
	return err
}

func (s pgStore) InsertNote(ctx context.Context, id ID, n Note) (Note, error) {
	p, _ := tenant.From(ctx)
	body, err := json.Marshal(n.Body)
	if err != nil {
		return Note{}, err
	}
	err = s.tx.QueryRow(ctx, `insert into clinical_notes (tenant_id, encounter_id, author_id, template, body, created_at)
		values ($1,$2,$3,$4,$5,$6) returning id`, p.TenantID, id, n.AuthorID, n.Template, body, n.CreatedAt).Scan(&n.ID)
	return n, err
}

func (s pgStore) AddDiagnosis(ctx context.Context, id ID, code string, primary bool) error {
	p, _ := tenant.From(ctx)
	if primary { // one primary diagnosis per encounter
		if _, err := s.tx.Exec(ctx, `update diagnoses set is_primary = false where encounter_id = $1`, id); err != nil {
			return err
		}
	}
	_, err := s.tx.Exec(ctx, `insert into diagnoses (tenant_id, encounter_id, icd10_code, is_primary) values ($1,$2,$3,$4)
		on conflict (encounter_id, icd10_code) do update set is_primary = excluded.is_primary`, p.TenantID, id, code, primary)
	if db.IsCode(err, db.CodeForeignKeyViolation) {
		return fmt.Errorf("%w: unknown ICD-10 code %s", ErrInvalid, code)
	}
	return err
}

const itemCols = `id, kind, code, name, coalesce(ingredient, ''), coalesce(unit, '')`

func scanItem(row pgx.Row) (CatalogItem, error) {
	var i CatalogItem
	err := row.Scan(&i.ID, &i.Kind, &i.Code, &i.Name, &i.Ingredient, &i.Unit)
	return i, err
}

func (s pgStore) Item(ctx context.Context, itemID string) (CatalogItem, error) {
	i, err := scanItem(s.tx.QueryRow(ctx, `select `+itemCols+` from catalog_items where id = $1 and active`, itemID))
	if errors.Is(err, pgx.ErrNoRows) {
		return i, fmt.Errorf("%w: unknown catalogue item", ErrInvalid)
	}
	return i, err
}

func (s pgStore) ItemByCode(ctx context.Context, code string) (CatalogItem, bool, error) {
	i, err := scanItem(s.tx.QueryRow(ctx, `select `+itemCols+` from catalog_items where code = $1 and active`, code))
	if errors.Is(err, pgx.ErrNoRows) {
		return i, false, nil
	}
	return i, err == nil, err
}

func (s pgStore) Interactions(ctx context.Context, id ID, ingredient string) ([]Interaction, error) {
	rows, err := s.tx.Query(ctx, `select i.name, di.severity, di.note
		from orders o join catalog_items i on i.id = o.item_id
		join drug_interactions di on (di.ingredient_a = least(i.ingredient, $2) and di.ingredient_b = greatest(i.ingredient, $2))
		where o.encounter_id = $1 and o.kind = 'drug' and o.status <> 'cancelled' and i.ingredient <> $2`, id, ingredient)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(r pgx.CollectableRow) (Interaction, error) {
		var x Interaction
		err := r.Scan(&x.With, &x.Severity, &x.Note)
		return x, err
	})
}

func (s pgStore) InsertOrder(ctx context.Context, e Encounter, o Order) (Order, error) {
	p, _ := tenant.From(ctx)
	err := s.tx.QueryRow(ctx, `insert into orders (tenant_id, encounter_id, patient_id, item_id, kind, quantity,
		instructions, status, allergy_override_reason, interaction_override_reason, ordered_by, ordered_at,
		frequency, duration_days)
		values ($1,$2,$3,$4,$5,$6,nullif($7,''),$8,nullif($9,''),nullif($12,''),$10,$11,nullif($13,''),nullif($14,0)) returning id`,
		p.TenantID, e.ID, e.PatientID, o.Item.ID, o.Item.Kind, o.Quantity, o.Instructions, o.Status,
		o.OverrideReason, o.OrderedBy, o.OrderedAt, o.InteractionOverride, o.Frequency, o.DurationDays).Scan(&o.ID)
	return o, err
}

func (s pgStore) Summary(ctx context.Context, id ID) (Summary, error) {
	var out Summary
	var err error
	if out.Encounter, err = s.Get(ctx, id); err != nil {
		return out, err
	}
	if _, out.Allergies, err = s.PatientContext(ctx, out.Encounter.PatientID); err != nil {
		return out, err
	}
	rows, err := s.tx.Query(ctx, `select systolic, diastolic, pulse, temp_c::float8, resp_rate, spo2, weight_kg::float8,
		recorded_at, recorded_by from vitals where encounter_id = $1 order by recorded_at`, id)
	if err != nil {
		return out, err
	}
	if out.Vitals, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (Vitals, error) {
		var v Vitals
		err := r.Scan(&v.Systolic, &v.Diastolic, &v.Pulse, &v.TempC, &v.RespRate, &v.SpO2, &v.WeightKg, &v.RecordedAt, &v.RecordedBy)
		return v, err
	}); err != nil {
		return out, err
	}
	rows, err = s.tx.Query(ctx, `select id, template, body, author_id, created_at from clinical_notes
		where encounter_id = $1 order by created_at`, id)
	if err != nil {
		return out, err
	}
	if out.Notes, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (Note, error) {
		var n Note
		err := r.Scan(&n.ID, &n.Template, &n.Body, &n.AuthorID, &n.CreatedAt)
		return n, err
	}); err != nil {
		return out, err
	}
	if out.Diagnoses, err = s.diagnoses(ctx, string(id)); err != nil {
		return out, err
	}
	rows, err = s.tx.Query(ctx, `select o.id, i.id, i.kind, i.code, i.name, coalesce(i.ingredient,''), coalesce(i.unit,''),
		o.quantity, coalesce(o.instructions,''), o.status, coalesce(o.allergy_override_reason,''), o.ordered_by, o.ordered_at,
		coalesce(o.frequency,''), coalesce(o.duration_days, 0)
		from orders o join catalog_items i on i.id = o.item_id where o.encounter_id = $1 order by o.ordered_at`, id)
	if err != nil {
		return out, err
	}
	if out.Orders, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (Order, error) {
		var o Order
		err := r.Scan(&o.ID, &o.Item.ID, &o.Item.Kind, &o.Item.Code, &o.Item.Name, &o.Item.Ingredient, &o.Item.Unit,
			&o.Quantity, &o.Instructions, &o.Status, &o.OverrideReason, &o.OrderedBy, &o.OrderedAt, &o.Frequency, &o.DurationDays)
		return o, err
	}); err != nil {
		return out, err
	}
	// Verified lab results only: unverified values must not drive treatment.
	for i, o := range out.Orders {
		if o.Item.Kind != KindLab || o.Status != "completed" {
			continue
		}
		rows, err := s.tx.Query(ctx, `select a.name, coalesce(r.value_num::text, r.value_text, ''), coalesce(a.unit, ''), r.flag,
			case when a.ref_low is not null then a.ref_low::text || '–' || a.ref_high::text else '' end
			from lab_results r join lab_analytes a on a.id = r.analyte_id where r.order_id = $1 order by a.sort`, o.ID)
		if err != nil {
			return out, err
		}
		if out.Orders[i].Results, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (ResultView, error) {
			var v ResultView
			err := r.Scan(&v.Name, &v.Value, &v.Unit, &v.Flag, &v.RefRange)
			return v, err
		}); err != nil {
			return out, err
		}
	}
	return out, nil
}

func (s pgStore) diagnoses(ctx context.Context, encounterID string) ([]Diagnosis, error) {
	rows, err := s.tx.Query(ctx, `select d.icd10_code, c.title, d.is_primary from diagnoses d
		join icd10_codes c on c.code = d.icd10_code where d.encounter_id = $1 order by d.is_primary desc, d.created_at`, encounterID)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(r pgx.CollectableRow) (Diagnosis, error) {
		var d Diagnosis
		err := r.Scan(&d.Code, &d.Title, &d.Primary)
		return d, err
	})
}

func (s pgStore) History(ctx context.Context, patientID string, limit int) ([]HistoryEntry, error) {
	rows, err := s.tx.Query(ctx, `select `+encCols+` from encounters where patient_id = $1 order by opened_at desc limit $2`,
		patientID, limit)
	if err != nil {
		return nil, err
	}
	encs, err := pgx.CollectRows(rows, func(r pgx.CollectableRow) (Encounter, error) { return scanEnc(r) })
	if err != nil {
		return nil, err
	}
	out := make([]HistoryEntry, len(encs))
	for i, e := range encs {
		out[i].Encounter = e
		if out[i].Diagnoses, err = s.diagnoses(ctx, string(e.ID)); err != nil {
			return nil, err
		}
	}
	return out, nil
}

func (s pgStore) SearchICD(ctx context.Context, q string, limit int) ([]Diagnosis, error) {
	rows, err := s.tx.Query(ctx, `select code, title, false from icd10_codes
		where search like '%' || lower($1) || '%' or search % lower($1)
		order by (lower(code) = lower($1)) desc, similarity(search, lower($1)) desc limit $2`, q, limit)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(r pgx.CollectableRow) (Diagnosis, error) {
		var d Diagnosis
		err := r.Scan(&d.Code, &d.Title, &d.Primary)
		return d, err
	})
}

func (s pgStore) Catalog(ctx context.Context, kind OrderKind, q string, limit int) ([]CatalogItem, error) {
	rows, err := s.tx.Query(ctx, `select `+itemCols+` from catalog_items
		where active and ($1 = '' or kind = $1) and ($2 = '' or name ilike '%' || $2 || '%' or code ilike $2 || '%')
		order by kind, name limit $3`, kind, q, limit)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(r pgx.CollectableRow) (CatalogItem, error) { return scanItem(r) })
}

func (s pgStore) DiagnosisCount(ctx context.Context, id ID) (int, error) {
	var n int
	err := s.tx.QueryRow(ctx, `select count(*) from diagnoses where encounter_id = $1`, id).Scan(&n)
	return n, err
}

func (s pgStore) Close(ctx context.Context, id ID, by string, at time.Time) error {
	_, err := s.tx.Exec(ctx, `update encounters set status = 'closed', closed_at = $2, closed_by = $3 where id = $1`, id, at, by)
	return err
}

func (s pgStore) Emit(ctx context.Context, typ string, payload any) error {
	return outbox.Write(ctx, s.tx, typ, payload)
}

func (s pgStore) Audit(ctx context.Context, e audit.Event) error { return audit.Record(ctx, s.tx, e) }
