// Package db provides tenant-scoped transactions. Every query runs inside
// InTx, which sets app.tenant_id so Postgres RLS enforces isolation even if a
// repository forgets a WHERE clause.
package db

import (
	"context"
	"errors"
	"fmt"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

type Pool struct{ *pgxpool.Pool }

func Open(ctx context.Context, url string) (*Pool, error) {
	p, err := pgxpool.New(ctx, url)
	if err != nil {
		return nil, fmt.Errorf("db: open: %w", err)
	}
	return &Pool{p}, nil
}

// InTx runs fn in a transaction scoped to the principal's tenant.
func (p *Pool) InTx(ctx context.Context, fn func(pgx.Tx) error) error {
	pr, err := tenant.From(ctx)
	if err != nil {
		return err
	}
	return pgx.BeginFunc(ctx, p.Pool, func(tx pgx.Tx) error {
		// Drop to the RLS-bound role for this transaction only, then scope it to the tenant.
		if _, err := tx.Exec(ctx, "set local role nkwa_app"); err != nil {
			return fmt.Errorf("db: set role: %w", err)
		}
		if _, err := tx.Exec(ctx, "select set_config('app.tenant_id', $1, true)", string(pr.TenantID)); err != nil {
			return fmt.Errorf("db: set tenant: %w", err)
		}
		return fn(tx)
	})
}

// Postgres error codes the domain layers translate.
const (
	CodeForeignKeyViolation = "23503"
	CodeUniqueViolation     = "23505"
)

// IsCode reports whether err is a Postgres error with the given SQLSTATE.
func IsCode(err error, code string) bool {
	var pgErr *pgconn.PgError
	return errors.As(err, &pgErr) && pgErr.Code == code
}
