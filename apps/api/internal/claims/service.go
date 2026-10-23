package claims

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

type Service struct {
	Pool *db.Pool
}

// HandleEncounterClosed opens the claim for a closed NHIS visit. Lines are
// (re)assembled again at validation, so charges whose events were relayed
// after the close are never missed.
func HandleEncounterClosed(ctx context.Context, tx pgx.Tx, e outbox.Event) error {
	var ev struct {
		EncounterID string `json:"encounterId"`
	}
	if err := json.Unmarshal(e.Payload, &ev); err != nil {
		return err
	}
	var payer, facility, patient string
	var nhis *string
	if err := tx.QueryRow(ctx, `select e.payer, e.facility_id, e.patient_id, p.nhis_number from encounters e
		join patients p on p.id = e.patient_id where e.id = $1`, ev.EncounterID).Scan(&payer, &facility, &patient, &nhis); err != nil {
		return err
	}
	if payer != "nhis" {
		return nil
	}
	var claimID string
	err := tx.QueryRow(ctx, `insert into claims (tenant_id, facility_id, encounter_id, patient_id, nhis_number)
		values ($1, $2, $3, $4, coalesce($5, '')) on conflict (encounter_id) do update set updated_at = now() returning id`,
		e.TenantID, facility, ev.EncounterID, patient, nhis).Scan(&claimID)
	if err != nil {
		return err
	}
	_, err = refresh(ctx, tx, claimID)
	return err
}

// refresh pulls in any NHIS charges not yet on the claim, re-validates and
// stores issues + status. Returns the claim.
func refresh(ctx context.Context, tx pgx.Tx, claimID string) (Claim, error) {
	c, err := load(ctx, tx, claimID, true)
	if err != nil {
		return c, err
	}
	if c.Status == StatusSubmitted || c.Status == StatusAccepted || c.Status == StatusPaid {
		return c, nil // frozen
	}
	if _, err := tx.Exec(ctx, `insert into claim_lines (tenant_id, claim_id, charge_id, description, nhis_code, quantity, amount_pesewas)
		select ch.tenant_id, $1, ch.id, ch.description, i.nhis_gdrg, ch.quantity, ch.amount_pesewas
		from charges ch join catalog_items i on i.id = ch.item_id
		where ch.encounter_id = $2 and ch.payer = 'nhis' and ch.status = 'open'
		on conflict (charge_id) do update set nhis_code = excluded.nhis_code`, claimID, c.EncounterID); err != nil {
		return c, err
	}
	if c, err = load(ctx, tx, claimID, false); err != nil {
		return c, err
	}
	c.Issues = Validate(c)
	if c.Status, err = StatusAfterValidation(c.Status, c.Issues); err != nil {
		return c, err
	}
	if c.Issues == nil {
		c.Issues = []string{}
	}
	_, err = tx.Exec(ctx, `update claims set status = $2, issues = $3, total_pesewas = $4, updated_at = now() where id = $1`,
		claimID, c.Status, c.Issues, c.Total())
	return c, err
}

func load(ctx context.Context, tx pgx.Tx, claimID string, lock bool) (Claim, error) {
	var c Claim
	q := `select c.id, c.encounter_id, c.patient_id, p.given_name || ' ' || p.family_name, c.nhis_number, c.status,
		coalesce(e.closed_at, e.opened_at), c.issues, coalesce(c.rejection_code, ''), coalesce(c.rejection_note, '')
		from claims c join patients p on p.id = c.patient_id join encounters e on e.id = c.encounter_id where c.id = $1`
	if lock {
		q += ` for update of c`
	}
	err := tx.QueryRow(ctx, q, claimID).Scan(&c.ID, &c.EncounterID, &c.PatientID, &c.PatientName, &c.NHISNumber,
		&c.Status, &c.AttendedOn, &c.Issues, &c.RejectionCode, &c.RejectionNote)
	if errors.Is(err, pgx.ErrNoRows) {
		return c, ErrNotFound
	}
	if err != nil {
		return c, err
	}
	rows, err := tx.Query(ctx, `select d.icd10_code, d.is_primary from diagnoses d where d.encounter_id = $1
		order by d.is_primary desc, d.created_at`, c.EncounterID)
	if err != nil {
		return c, err
	}
	for rows.Next() {
		var code string
		var primary bool
		if err := rows.Scan(&code, &primary); err != nil {
			return c, err
		}
		c.Diagnoses = append(c.Diagnoses, code)
		c.HasPrimary = c.HasPrimary || primary
	}
	if err := rows.Err(); err != nil {
		return c, err
	}
	rows, err = tx.Query(ctx, `select charge_id, description, coalesce(nhis_code, ''), quantity, amount_pesewas
		from claim_lines where claim_id = $1 order by description`, claimID)
	if err != nil {
		return c, err
	}
	c.Lines, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (Line, error) {
		var l Line
		err := r.Scan(&l.ChargeID, &l.Description, &l.NHISCode, &l.Quantity, &l.Pesewas)
		return l, err
	})
	return c, err
}

// List returns claims at the caller's facility, optionally filtered by status.
func (s *Service) List(ctx context.Context, status Status) ([]Claim, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return nil, err
	}
	var out []Claim
	err = s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `select id from claims where facility_id = $1 and ($2 = '' or status = $2)
			order by updated_at desc limit 300`, p.FacilityID, status)
		if err != nil {
			return err
		}
		ids, err := pgx.CollectRows(rows, pgx.RowTo[string])
		if err != nil {
			return err
		}
		for _, id := range ids {
			c, err := load(ctx, tx, id, false)
			if err != nil {
				return err
			}
			out = append(out, c)
		}
		return nil
	})
	return out, err
}

// Revalidate re-assembles a claim after a fix (e.g. a diagnosis added or a
// tariff code set).
func (s *Service) Revalidate(ctx context.Context, claimID string) (Claim, error) {
	var c Claim
	err := s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		var err error
		c, err = refresh(ctx, tx, claimID)
		return err
	})
	return c, err
}

// Export batches all ready claims attended in period (YYYY-MM) and returns the file.
func (s *Service) Export(ctx context.Context, period string) ([]byte, int, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return nil, 0, err
	}
	start, err := time.Parse("2006-01", period)
	if err != nil {
		return nil, 0, fmt.Errorf("%w: period must be YYYY-MM", ErrInvalid)
	}
	var file []byte
	var n int
	err = s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		// Refresh everything in the period first so late charges are included.
		rows, err := tx.Query(ctx, `select c.id from claims c join encounters e on e.id = c.encounter_id
			where c.facility_id = $1 and c.status in ('draft', 'ready')
			  and coalesce(e.closed_at, e.opened_at) >= $2 and coalesce(e.closed_at, e.opened_at) < $3`,
			p.FacilityID, start, start.AddDate(0, 1, 0))
		if err != nil {
			return err
		}
		ids, err := pgx.CollectRows(rows, pgx.RowTo[string])
		if err != nil {
			return err
		}
		var ready []Claim
		for _, id := range ids {
			c, err := refresh(ctx, tx, id)
			if err != nil {
				return err
			}
			if c.Status == StatusReady {
				ready = append(ready, c)
			}
		}
		if len(ready) == 0 {
			return fmt.Errorf("%w: no ready claims for %s", ErrInvalid, period)
		}
		var batchID, facilityCode string
		if err := tx.QueryRow(ctx, `insert into claim_batches (tenant_id, facility_id, period, status, exported_at)
			values ($1, $2, $3, 'exported', now())
			on conflict (facility_id, period) do update set exported_at = now(), status = 'exported' returning id`,
			p.TenantID, p.FacilityID, period).Scan(&batchID); err != nil {
			return err
		}
		_ = tx.QueryRow(ctx, `select coalesce(nhia_code, id::text) from facilities where id = $1`, p.FacilityID).Scan(&facilityCode)
		for _, c := range ready {
			if _, err := tx.Exec(ctx, `update claims set status = 'submitted', batch_id = $2, updated_at = now() where id = $1`,
				c.ID, batchID); err != nil {
				return err
			}
		}
		if file, err = ExportCSV(facilityCode, period, ready); err != nil {
			return err
		}
		n = len(ready)
		return audit.Record(ctx, tx, audit.Event{Action: audit.ActionExport, Resource: "claims.batch",
			Meta: map[string]any{"period": period, "claims": n}})
	})
	return file, n, err
}

// RecordOutcome stores NHIA's decision. Rejections need a reason code.
func (s *Service) RecordOutcome(ctx context.Context, claimID string, outcome Status, code, note string) error {
	if outcome == StatusRejected {
		if _, ok := RejectionReasons[code]; !ok {
			return fmt.Errorf("%w: unknown rejection code %q", ErrInvalid, code)
		}
	}
	return s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		c, err := load(ctx, tx, claimID, true)
		if err != nil {
			return err
		}
		if err := ApplyOutcome(c.Status, outcome); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, `update claims set status = $2, rejection_code = nullif($3, ''), rejection_note = nullif($4, ''),
			updated_at = now() where id = $1`, claimID, outcome, code, note); err != nil {
			return err
		}
		return audit.Record(ctx, tx, audit.Event{Action: audit.ActionUpdate, Resource: "claims.outcome", SubjectID: c.PatientID,
			Meta: map[string]any{"claim_id": claimID, "outcome": outcome, "code": code}})
	})
}
