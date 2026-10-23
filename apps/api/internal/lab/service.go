package lab

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/audit"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/db"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/outbox"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

type Service struct {
	Pool *db.Pool
	Now  func() time.Time
}

// WorkItem is a row on the lab bench worklist.
type WorkItem struct {
	OrderID, Test, Status, PatientID, PatientName, MRN, Accession string
	OrderedAt                                                     time.Time
	Analytes, Resulted                                            int
	Critical                                                      bool
}

// Worklist shows pending (ordered/in_progress) lab orders at the facility,
// plus anything completed today, oldest first so nothing waits forever.
func (s *Service) Worklist(ctx context.Context) ([]WorkItem, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return nil, err
	}
	var out []WorkItem
	err = s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `select o.id, i.name, o.status, pt.id, pt.given_name || ' ' || pt.family_name, pt.mrn,
			coalesce(sm.accession, ''), o.ordered_at,
			(select count(*) from lab_analytes a where a.item_id = o.item_id),
			(select count(*) from lab_results r where r.order_id = o.id),
			exists(select 1 from lab_results r where r.order_id = o.id and r.flag like 'critical%')
			from orders o
			join catalog_items i on i.id = o.item_id
			join encounters e on e.id = o.encounter_id
			join patients pt on pt.id = o.patient_id
			left join lab_samples sm on sm.order_id = o.id
			where o.kind = 'lab' and e.facility_id = $1
			  and (o.status in ('ordered', 'in_progress') or o.verified_at >= current_date)
			order by (o.status = 'completed'), o.ordered_at limit 200`, p.FacilityID)
		if err != nil {
			return err
		}
		out, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (WorkItem, error) {
			var w WorkItem
			err := r.Scan(&w.OrderID, &w.Test, &w.Status, &w.PatientID, &w.PatientName, &w.MRN, &w.Accession,
				&w.OrderedAt, &w.Analytes, &w.Resulted, &w.Critical)
			return w, err
		})
		return err
	})
	return out, err
}

type orderRow struct {
	ID, ItemID, Test, Status, PatientID, OrderedBy string
}

func loadOrder(ctx context.Context, tx pgx.Tx, orderID string, lock bool) (orderRow, error) {
	var o orderRow
	q := `select o.id, o.item_id, i.name, o.status, o.patient_id, o.ordered_by from orders o
		join catalog_items i on i.id = o.item_id where o.id = $1 and o.kind = 'lab'`
	if lock {
		q += ` for update of o`
	}
	err := tx.QueryRow(ctx, q, orderID).Scan(&o.ID, &o.ItemID, &o.Test, &o.Status, &o.PatientID, &o.OrderedBy)
	if errors.Is(err, pgx.ErrNoRows) {
		return o, ErrNotFound
	}
	return o, err
}

func analytes(ctx context.Context, tx pgx.Tx, itemID string) ([]Analyte, error) {
	rows, err := tx.Query(ctx, `select id, code, name, coalesce(unit, ''), value_type, coalesce(choices, '{}'),
		coalesce(abnormal_choices, '{}'), ref_low::float8, ref_high::float8, crit_low::float8, crit_high::float8
		from lab_analytes where item_id = $1 order by sort, name`, itemID)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(r pgx.CollectableRow) (Analyte, error) {
		var a Analyte
		err := r.Scan(&a.ID, &a.Code, &a.Name, &a.Unit, &a.Type, &a.Choices, &a.Abnormal,
			&a.RefLow, &a.RefHigh, &a.CritLow, &a.CritHigh)
		return a, err
	})
}

// Collect records the specimen and assigns the accession number.
func (s *Service) Collect(ctx context.Context, orderID, specimen string) (string, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return "", err
	}
	var acc string
	err = s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		o, err := loadOrder(ctx, tx, orderID, true)
		if err != nil {
			return err
		}
		if o.Status != StatusOrdered {
			return fmt.Errorf("%w: sample already collected", ErrState)
		}
		now := s.Now()
		day := time.Date(now.Year(), now.Month(), now.Day(), 0, 0, 0, 0, time.UTC)
		var seq int
		if err := tx.QueryRow(ctx, `insert into lab_accession_counters (tenant_id, day, last) values ($1, $2, 1)
			on conflict (tenant_id, day) do update set last = lab_accession_counters.last + 1 returning last`,
			p.TenantID, day).Scan(&seq); err != nil {
			return err
		}
		acc = Accession(day, seq)
		if specimen == "" {
			specimen = "blood"
		}
		if _, err := tx.Exec(ctx, `insert into lab_samples (tenant_id, order_id, accession, specimen, collected_by, collected_at)
			values ($1,$2,$3,$4,$5,$6)`, p.TenantID, orderID, acc, specimen, p.StaffID, now); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `update orders set status = 'in_progress' where id = $1`, orderID); err != nil {
			return err
		}
		return audit.Record(ctx, tx, audit.Event{Action: audit.ActionUpdate, Resource: "lab.sample", SubjectID: o.PatientID,
			Meta: map[string]any{"order_id": orderID, "accession": acc}})
	})
	return acc, err
}

// ResultLine pairs an analyte with its (possibly empty) result.
type ResultLine struct {
	Analyte Analyte
	Value   *Value
}

type Report struct {
	OrderID, Test, Status, Accession, PatientID string
	Lines                                       []ResultLine
	VerifiedAt                                  *time.Time
}

func (s *Service) Report(ctx context.Context, orderID string) (Report, error) {
	var r Report
	err := s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		o, err := loadOrder(ctx, tx, orderID, false)
		if err != nil {
			return err
		}
		r = Report{OrderID: o.ID, Test: o.Test, Status: o.Status, PatientID: o.PatientID}
		_ = tx.QueryRow(ctx, `select accession from lab_samples where order_id = $1`, orderID).Scan(&r.Accession)
		_ = tx.QueryRow(ctx, `select verified_at from orders where id = $1`, orderID).Scan(&r.VerifiedAt)
		as, err := analytes(ctx, tx, o.ItemID)
		if err != nil {
			return err
		}
		vals := map[string]Value{}
		rows, err := tx.Query(ctx, `select analyte_id, value_num::float8, coalesce(value_text, ''), flag from lab_results where order_id = $1`, orderID)
		if err != nil {
			return err
		}
		for rows.Next() {
			var id string
			var v Value
			if err := rows.Scan(&id, &v.Num, &v.Text, &v.Flag); err != nil {
				return err
			}
			vals[id] = v
		}
		if err := rows.Err(); err != nil {
			return err
		}
		for _, a := range as {
			line := ResultLine{Analyte: a}
			if v, ok := vals[a.ID]; ok {
				line.Value = &v
			}
			r.Lines = append(r.Lines, line)
		}
		return audit.Record(ctx, tx, audit.Event{Action: audit.ActionRead, Resource: "lab.report", SubjectID: o.PatientID,
			Meta: map[string]any{"order_id": orderID}})
	})
	return r, err
}

// Enter records results (raw text keyed by analyte id). Critical values emit
// an alert immediately: panic values are phoned in before sign-off.
func (s *Service) Enter(ctx context.Context, orderID string, raw map[string]string) ([]ResultLine, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return nil, err
	}
	var out []ResultLine
	err = s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		o, err := loadOrder(ctx, tx, orderID, true)
		if err != nil {
			return err
		}
		if o.Status != StatusInProgress {
			return fmt.Errorf("%w: collect the sample before entering results", ErrState)
		}
		as, err := analytes(ctx, tx, o.ItemID)
		if err != nil {
			return err
		}
		var errs []error
		for _, a := range as {
			in, ok := raw[a.ID]
			if !ok {
				continue // partial entry is allowed; verification requires all
			}
			v, err := Interpret(a, in)
			if err != nil {
				errs = append(errs, err)
				continue
			}
			if _, err := tx.Exec(ctx, `insert into lab_results (tenant_id, order_id, analyte_id, value_num, value_text, flag, entered_by)
				values ($1,$2,$3,$4,nullif($5,''),$6,$7)
				on conflict (order_id, analyte_id) do update set value_num = excluded.value_num, value_text = excluded.value_text,
				  flag = excluded.flag, entered_by = excluded.entered_by, entered_at = now()`,
				p.TenantID, orderID, a.ID, v.Num, v.Text, v.Flag, p.StaffID); err != nil {
				return err
			}
			out = append(out, ResultLine{Analyte: a, Value: &v})
			if v.Flag.Critical() {
				if err := outbox.Write(ctx, tx, EventCritical, CriticalResult{OrderID: orderID, PatientID: o.PatientID,
					OrderedBy: o.OrderedBy, Test: o.Test, Analyte: a.Name, Value: v.String(), Unit: a.Unit, Flag: v.Flag}); err != nil {
					return err
				}
			}
		}
		if err := errors.Join(errs...); err != nil {
			return err
		}
		return audit.Record(ctx, tx, audit.Event{Action: audit.ActionUpdate, Resource: "lab.results", SubjectID: o.PatientID,
			Meta: map[string]any{"order_id": orderID, "count": len(out)}})
	})
	return out, err
}

// Verify signs off the results, completes the order and tells the patient.
func (s *Service) Verify(ctx context.Context, orderID string) error {
	p, err := tenant.From(ctx)
	if err != nil {
		return err
	}
	return s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		o, err := loadOrder(ctx, tx, orderID, true)
		if err != nil {
			return err
		}
		var total, resulted int
		var enteredBy []string
		if err := tx.QueryRow(ctx, `select (select count(*) from lab_analytes where item_id = $2),
			(select count(*) from lab_results where order_id = $1),
			coalesce((select array_agg(distinct entered_by::text) from lab_results where order_id = $1), '{}')`,
			orderID, o.ItemID).Scan(&total, &resulted, &enteredBy); err != nil {
			return err
		}
		if err := CanVerify(o.Status, total, resulted, enteredBy, string(p.StaffID)); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `update orders set status = 'completed', verified_by = $2, verified_at = $3 where id = $1`,
			orderID, p.StaffID, s.Now()); err != nil {
			return err
		}
		if err := outbox.Write(ctx, tx, EventVerified, ResultsVerified{OrderID: orderID, PatientID: o.PatientID, Test: o.Test}); err != nil {
			return err
		}
		return audit.Record(ctx, tx, audit.Event{Action: audit.ActionUpdate, Resource: "lab.verify", SubjectID: o.PatientID,
			Meta: map[string]any{"order_id": orderID}})
	})
}
