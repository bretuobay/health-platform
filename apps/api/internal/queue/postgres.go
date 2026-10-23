package queue

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/db"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/outbox"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

var ErrNotFound = errors.New("token not found")

type PostgresUoW struct{ Pool *db.Pool }

func (u PostgresUoW) InTx(ctx context.Context, fn func(Store) error) error {
	return u.Pool.InTx(ctx, func(tx pgx.Tx) error { return fn(pgStore{tx}) })
}

type pgStore struct{ tx pgx.Tx }

const cols = `id, number, patient_id, patient_display_name, service_point, priority, status, issued_at, called_at, coalesce(room, '')`

func scan(row pgx.Row) (Token, error) {
	var t Token
	err := row.Scan(&t.ID, &t.Number, &t.PatientID, &t.PatientName, &t.ServicePoint, &t.Priority,
		&t.Status, &t.IssuedAt, &t.CalledAt, &t.Room)
	return t, err
}

func (s pgStore) NextSeq(ctx context.Context, sp ServicePoint, day time.Time) (int, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return 0, err
	}
	var n int
	err = s.tx.QueryRow(ctx, `insert into queue_counters (tenant_id, facility_id, service_point, day, last)
		values ($1, $2, $3, $4, 1)
		on conflict (tenant_id, facility_id, service_point, day) do update set last = queue_counters.last + 1
		returning last`, p.TenantID, p.FacilityID, sp, day).Scan(&n)
	return n, err
}

func (s pgStore) Insert(ctx context.Context, t Token) (Token, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return Token{}, err
	}
	return scan(s.tx.QueryRow(ctx, `insert into queue_tokens
		(tenant_id, facility_id, number, patient_id, patient_display_name, service_point, priority, status, issued_at)
		values ($1,$2,$3,$4,$5,$6,$7,$8,$9) returning `+cols,
		p.TenantID, p.FacilityID, t.Number, t.PatientID, t.PatientName, t.ServicePoint, t.Priority, t.Status, t.IssuedAt))
}

func (s pgStore) Get(ctx context.Context, id TokenID) (Token, error) {
	t, err := scan(s.tx.QueryRow(ctx, `select `+cols+` from queue_tokens where id = $1 for update`, id))
	if errors.Is(err, pgx.ErrNoRows) {
		return Token{}, ErrNotFound
	}
	return t, err
}

func (s pgStore) Update(ctx context.Context, t Token) error {
	_, err := s.tx.Exec(ctx, `update queue_tokens set status = $2, called_at = $3, room = nullif($4, ''),
		consult_started_at = case when $2 = 'in_consult' then now() else consult_started_at end,
		finished_at = case when $2 in ('done', 'no_show') then now() else finished_at end
		where id = $1`, t.ID, t.Status, t.CalledAt, t.Room)
	return err
}

func (s pgStore) Today(ctx context.Context, sp ServicePoint, day time.Time) ([]Token, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return nil, err
	}
	rows, err := s.tx.Query(ctx, `select `+cols+` from queue_tokens
		where facility_id = $1 and service_point = $2 and issued_at >= $3 and issued_at < $3 + interval '1 day'
		  and status in ('waiting', 'called', 'in_consult')`, p.FacilityID, sp, day)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(r pgx.CollectableRow) (Token, error) { return scan(r) })
}

func (s pgStore) ConsultStats(ctx context.Context, sp ServicePoint, day time.Time) (time.Duration, int, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return 0, 0, err
	}
	var secs float64
	var clinicians int
	err = s.tx.QueryRow(ctx, `select
		coalesce(extract(epoch from percentile_cont(0.5) within group (order by finished_at - consult_started_at)
			filter (where status = 'done')), 0),
		count(distinct room) filter (where status = 'in_consult')
		from queue_tokens where facility_id = $1 and service_point = $2 and issued_at >= $3`,
		p.FacilityID, sp, day).Scan(&secs, &clinicians)
	return time.Duration(secs) * time.Second, clinicians, err
}

func (s pgStore) Notify(ctx context.Context, sp ServicePoint) error {
	p, err := tenant.From(ctx)
	if err != nil {
		return err
	}
	_, err = s.tx.Exec(ctx, `select pg_notify('queue_board', $1)`, fmt.Sprintf("%s/%s/%s", p.TenantID, p.FacilityID, sp))
	return err
}

func (s pgStore) Emit(ctx context.Context, typ string, payload any) error {
	return outbox.Write(ctx, s.tx, typ, payload)
}
