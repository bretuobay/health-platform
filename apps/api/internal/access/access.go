// Package access enforces need-to-know on clinical records. A clinician may
// open a patient's clinical record when they have a care relationship;
// otherwise they "break the glass": state a reason, get time-limited access,
// and the event goes to a privacy officer's review queue. Demographics
// (search, registration, billing) are not gated.
package access

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/audit"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/db"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

var (
	// ErrNeedsBreakGlass tells the client to offer the break-the-glass dialog.
	ErrNeedsBreakGlass = errors.New("no care relationship with this patient")
	ErrInvalid         = errors.New("invalid")
)

// DeniedError carries the patient so clients can offer break-the-glass
// straight from the screen that was refused.
type DeniedError struct{ PatientID string }

func (e *DeniedError) Error() string { return ErrNeedsBreakGlass.Error() }
func (e *DeniedError) Unwrap() error { return ErrNeedsBreakGlass }

// GrantDuration is how long emergency access lasts.
const GrantDuration = 12 * time.Hour

// RecentCare is how far back "I treated this patient" counts.
const RecentCare = 30 * 24 * time.Hour

// Relationship lists why a staff member may see a record. The rules are data
// so hospitals can tune them without touching call sites.
type Relationship struct {
	QueuedToday, OpenEncounter, Admitted, TreatedRecently, Grant bool
}

func (r Relationship) Any() bool {
	return r.QueuedToday || r.OpenEncounter || r.Admitted || r.TreatedRecently || r.Grant
}

// ValidReason requires a real explanation, not "x".
func ValidReason(s string) error {
	if len(strings.TrimSpace(s)) < 10 {
		return fmt.Errorf("%w: give a reason of at least 10 characters (e.g. 'Unconscious patient in ER, no relative present')", ErrInvalid)
	}
	return nil
}

type Service struct {
	Pool *db.Pool
	Now  func() time.Time
}

func (s *Service) relationship(ctx context.Context, tx pgx.Tx, p tenant.Principal, patientID string) (Relationship, error) {
	var r Relationship
	err := tx.QueryRow(ctx, `select
		exists(select 1 from queue_tokens where patient_id = $1 and facility_id = $2 and issued_at >= current_date),
		exists(select 1 from encounters where patient_id = $1 and facility_id = $2 and status = 'open'),
		exists(select 1 from admissions where patient_id = $1 and facility_id = $2 and status <> 'discharged'),
		exists(select 1 from encounters where patient_id = $1 and clinician_id = $3 and opened_at >= $4)
		  or exists(select 1 from orders where patient_id = $1 and ordered_by = $3 and ordered_at >= $4),
		exists(select 1 from access_grants where patient_id = $1 and staff_id = $3 and expires_at > $5)`,
		patientID, p.FacilityID, p.StaffID, s.Now().Add(-RecentCare), s.Now()).
		Scan(&r.QueuedToday, &r.OpenEncounter, &r.Admitted, &r.TreatedRecently, &r.Grant)
	return r, err
}

// Check is the gate clinical-record reads call. Patient-portal sessions are
// gated by profile ownership instead and pass straight through.
func (s *Service) Check(ctx context.Context, patientID string) error {
	p, err := tenant.From(ctx)
	if err != nil {
		return err
	}
	if p.PatientPhone != "" {
		return nil
	}
	return s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		r, err := s.relationship(ctx, tx, p, patientID)
		if err != nil {
			return err
		}
		if !r.Any() {
			return &DeniedError{PatientID: patientID}
		}
		return nil
	})
}

// BreakGlass grants emergency access (caller must have passed a recent-MFA check).
func (s *Service) BreakGlass(ctx context.Context, patientID, reason string) (time.Time, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return time.Time{}, err
	}
	if err := ValidReason(reason); err != nil {
		return time.Time{}, err
	}
	exp := s.Now().Add(GrantDuration)
	err = s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `insert into access_grants (tenant_id, patient_id, staff_id, reason, granted_at, expires_at)
			values ($1,$2,$3,$4,$5,$6)`, p.TenantID, patientID, p.StaffID, strings.TrimSpace(reason), s.Now(), exp); err != nil {
			if db.IsCode(err, db.CodeForeignKeyViolation) {
				return fmt.Errorf("%w: unknown patient", ErrInvalid)
			}
			return err
		}
		return audit.Record(ctx, tx, audit.Event{Action: audit.ActionBreakGlass, Resource: "patient", SubjectID: patientID,
			Reason: strings.TrimSpace(reason), Meta: map[string]any{"expires_at": exp}})
	})
	return exp, err
}

type Grant struct {
	ID, PatientName, MRN, StaffName, Role, Reason string
	GrantedAt, ExpiresAt                          time.Time
	ViewsDuringGrant                              int
	Outcome, Note                                 string
}

// Pending lists unreviewed break-the-glass events for the privacy officer.
func (s *Service) Pending(ctx context.Context) ([]Grant, error) {
	var out []Grant
	err := s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `select g.id, pt.given_name || ' ' || pt.family_name, pt.mrn, st.full_name, st.role, g.reason,
			g.granted_at, g.expires_at,
			(select count(*) from audit_events a where a.subject_id = g.patient_id and a.staff_id = g.staff_id
			   and a.at between g.granted_at and g.expires_at)
			from access_grants g join patients pt on pt.id = g.patient_id join staff st on st.id = g.staff_id
			where g.reviewed_at is null order by g.granted_at limit 200`)
		if err != nil {
			return err
		}
		out, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (Grant, error) {
			var g Grant
			err := r.Scan(&g.ID, &g.PatientName, &g.MRN, &g.StaffName, &g.Role, &g.Reason, &g.GrantedAt, &g.ExpiresAt, &g.ViewsDuringGrant)
			return g, err
		})
		return err
	})
	return out, err
}

// Review records the privacy officer's decision. Reviewing your own grant is not allowed.
func (s *Service) Review(ctx context.Context, grantID, outcome, note string) error {
	p, err := tenant.From(ctx)
	if err != nil {
		return err
	}
	if outcome != "appropriate" && outcome != "inappropriate" {
		return fmt.Errorf("%w: outcome must be appropriate or inappropriate", ErrInvalid)
	}
	if outcome == "inappropriate" && strings.TrimSpace(note) == "" {
		return fmt.Errorf("%w: explain the finding", ErrInvalid)
	}
	return s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		var staff, patient string
		if err := tx.QueryRow(ctx, `select staff_id, patient_id from access_grants where id = $1 and reviewed_at is null for update`,
			grantID).Scan(&staff, &patient); err != nil {
			if errors.Is(err, pgx.ErrNoRows) {
				return fmt.Errorf("%w: not found or already reviewed", ErrInvalid)
			}
			return err
		}
		if staff == string(p.StaffID) {
			return fmt.Errorf("%w: you cannot review your own emergency access", ErrInvalid)
		}
		if _, err := tx.Exec(ctx, `update access_grants set reviewed_by = $2, reviewed_at = now(), review_outcome = $3,
			review_note = nullif($4, '') where id = $1`, grantID, p.StaffID, outcome, strings.TrimSpace(note)); err != nil {
			return err
		}
		return audit.Record(ctx, tx, audit.Event{Action: audit.ActionUpdate, Resource: "break_glass.review", SubjectID: patient,
			Meta: map[string]any{"grant_id": grantID, "outcome": outcome}})
	})
}

// AccessEntry is one line of a patient's "who looked at my record" report.
type AccessEntry struct {
	At                        time.Time
	Who, Role, What, Facility string
	Emergency                 bool
}

// AccessLog lists staff access to a patient's record (right of access).
// Patient-portal views of their own record are excluded.
func AccessLog(ctx context.Context, tx pgx.Tx, patientID string, limit int) ([]AccessEntry, error) {
	rows, err := tx.Query(ctx, `select a.at, coalesce(st.full_name, 'System'), coalesce(st.role, ''), a.resource, a.action, f.name
		from audit_events a left join staff st on st.id = a.staff_id join facilities f on f.id = a.facility_id
		where a.subject_id = $1 and a.staff_id is not null order by a.at desc limit $2`, patientID, limit)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(r pgx.CollectableRow) (AccessEntry, error) {
		var e AccessEntry
		var resource, action string
		err := r.Scan(&e.At, &e.Who, &e.Role, &resource, &action, &e.Facility)
		e.What, e.Emergency = Describe(resource, action), action == string(audit.ActionBreakGlass)
		return e, err
	})
}

// Describe turns audit codes into words a patient understands.
func Describe(resource, action string) string {
	switch {
	case action == string(audit.ActionBreakGlass):
		return "Emergency access to your record"
	case resource == "break_glass.review":
		return "Privacy officer reviewed an emergency access"
	case resource == "consent":
		return "Recorded your consent choice"
	case strings.HasPrefix(resource, "fhir"):
		return "Shared your record with another health system"
	case strings.HasPrefix(resource, "encounter") && action == "read":
		return "Viewed your visit record"
	case strings.HasPrefix(resource, "encounter"):
		return "Updated your visit record"
	case strings.HasPrefix(resource, "lab"):
		return "Worked on your lab test"
	case strings.HasPrefix(resource, "pharmacy"):
		return "Dispensed your medicine"
	case strings.HasPrefix(resource, "ipd"):
		return "Ward care (admission, medicines, discharge)"
	case resource == "patient" && action == "create":
		return "Registered you"
	case strings.HasPrefix(resource, "patient"):
		return "Viewed your details"
	case strings.HasPrefix(resource, "payment") || strings.HasPrefix(resource, "bill"):
		return "Handled your bill"
	}
	return "Accessed your record"
}

// DeniedPatient extracts the patient id from a need-to-know refusal.
func DeniedPatient(err error) (string, bool) {
	var d *DeniedError
	if errors.As(err, &d) {
		return d.PatientID, true
	}
	return "", false
}
