package patient

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/audit"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/db"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

type PostgresUoW struct{ Pool *db.Pool }

func (u PostgresUoW) InTx(ctx context.Context, fn func(Store) error) error {
	return u.Pool.InTx(ctx, func(tx pgx.Tx) error { return fn(pgStore{tx}) })
}

type pgStore struct{ tx pgx.Tx }

const cols = `id, mrn, given_name, other_names, family_name, sex, birth_date, birth_date_estimated,
	phone, coalesce(ghana_card, ''), coalesce(nhis_number, ''), coalesce(emergency_name, ''),
	coalesce(emergency_phone, ''), created_at`

func scan(row pgx.Row) (Patient, error) {
	var p Patient
	err := row.Scan(&p.ID, &p.MRN, &p.GivenName, &p.OtherNames, &p.FamilyName, &p.Sex,
		&p.BirthDate.Date, &p.BirthDate.Estimated, &p.Phone, &p.GhanaCard, &p.NHIS,
		&p.EmergencyName, &p.EmergencyPhone, &p.CreatedAt)
	return p, err
}

func collect(rows pgx.Rows, err error) ([]Patient, error) {
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(r pgx.CollectableRow) (Patient, error) { return scan(r) })
}

// Candidates uses indexed exact identifiers plus pg_trgm name similarity
// (pre-filter only; the real scoring is the pure ScoreMatch).
func (s pgStore) Candidates(ctx context.Context, r Registration) ([]Patient, error) {
	return collect(s.tx.Query(ctx, `select `+cols+` from patients
		where (ghana_card = nullif($1, '') or nhis_number = nullif($2, '') or phone = $3
		   or (search_name % $4 and abs(extract(year from birth_date) - $5) <= 2))
		limit 25`,
		r.GhanaCard, r.NHIS, r.Phone, canonicalName(r.GivenName+" "+r.OtherNames+" "+r.FamilyName),
		r.BirthDate.Date.Year()))
}

func (s pgStore) Search(ctx context.Context, q string, limit int) ([]Patient, error) {
	return collect(s.tx.Query(ctx, `select `+cols+` from patients
		where mrn = upper($1) or ghana_card = upper($1) or nhis_number = $1 or phone = $1
		   or search_name % $2
		order by (mrn = upper($1) or ghana_card = upper($1) or phone = $1) desc,
		         similarity(search_name, $2) desc
		limit $3`, q, canonicalName(q), limit))
}

func (s pgStore) Get(ctx context.Context, id ID) (Patient, error) {
	p, err := scan(s.tx.QueryRow(ctx, `select `+cols+` from patients where id = $1`, id))
	if errors.Is(err, pgx.ErrNoRows) {
		return Patient{}, ErrNotFound
	}
	return p, err
}

func (s pgStore) Insert(ctx context.Context, r Registration, now time.Time) (Patient, error) {
	pr, err := tenant.From(ctx)
	if err != nil {
		return Patient{}, err
	}
	var seq int64
	if err := s.tx.QueryRow(ctx, `insert into mrn_counters (tenant_id, year, last) values ($1, $2, 1)
		on conflict (tenant_id, year) do update set last = mrn_counters.last + 1 returning last`,
		pr.TenantID, now.Year()).Scan(&seq); err != nil {
		return Patient{}, fmt.Errorf("allocate mrn: %w", err)
	}
	mrn := fmt.Sprintf("NKW-%d-%06d", now.Year(), seq)
	return scan(s.tx.QueryRow(ctx, `insert into patients (id, tenant_id, registered_at_facility, mrn,
		given_name, other_names, family_name, search_name, sex, birth_date, birth_date_estimated, phone,
		ghana_card, nhis_number, emergency_name, emergency_phone, created_at)
		values (coalesce(nullif($17,'')::uuid, gen_random_uuid()),
		        $1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,nullif($12,''),nullif($13,''),nullif($14,''),nullif($15,''),$16)
		returning `+cols,
		pr.TenantID, pr.FacilityID, mrn, r.GivenName, r.OtherNames, r.FamilyName,
		canonicalName(r.GivenName+" "+r.OtherNames+" "+r.FamilyName), r.Sex, r.BirthDate.Date,
		r.BirthDate.Estimated, r.Phone, r.GhanaCard, r.NHIS, r.EmergencyName, r.EmergencyPhone, now, r.ClientID))
}

func (s pgStore) Allergies(ctx context.Context, id ID) ([]Allergy, error) {
	rows, err := s.tx.Query(ctx, `select substance, coalesce(reaction, '') from patient_allergies
		where patient_id = $1 order by substance`, id)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(r pgx.CollectableRow) (Allergy, error) {
		var a Allergy
		err := r.Scan(&a.Substance, &a.Reaction)
		return a, err
	})
}

func (s pgStore) AddAllergy(ctx context.Context, id ID, a Allergy) error {
	p, err := tenant.From(ctx)
	if err != nil {
		return err
	}
	_, err = s.tx.Exec(ctx, `insert into patient_allergies (tenant_id, patient_id, substance, reaction, recorded_by)
		values ($1, $2, $3, nullif($4, ''), $5) on conflict (tenant_id, patient_id, substance) do nothing`,
		p.TenantID, id, a.Substance, a.Reaction, p.StaffID)
	if db.IsCode(err, db.CodeForeignKeyViolation) {
		return ErrNotFound
	}
	return err
}

func (s pgStore) Audit(ctx context.Context, e audit.Event) error { return audit.Record(ctx, s.tx, e) }
