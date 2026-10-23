// Package outbox implements the transactional outbox: producers write an event
// row in the same transaction as their state change; the Relay delivers it to
// consumers at least once. Consumers must be idempotent.
//
// Today delivery is in-process. Moving to Pub/Sub later changes only the
// Relay, so contexts never call each other directly.
package outbox

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/db"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

type Event struct {
	ID       int64
	TenantID tenant.TenantID
	Type     string
	Payload  json.RawMessage
}

// Write records an event in the caller's transaction and wakes the relay.
func Write(ctx context.Context, tx pgx.Tx, typ string, payload any) error {
	p, err := tenant.From(ctx)
	if err != nil {
		return err
	}
	b, err := json.Marshal(payload)
	if err != nil {
		return err
	}
	if _, err := tx.Exec(ctx, `insert into outbox_events (tenant_id, type, payload) values ($1, $2, $3)`,
		p.TenantID, typ, b); err != nil {
		return fmt.Errorf("outbox: write %s: %w", typ, err)
	}
	_, err = tx.Exec(ctx, `select pg_notify('nkwa_outbox', '')`) // delivered on commit
	return err
}

// Handler consumes one event inside the relay's tenant-scoped transaction.
type Handler func(ctx context.Context, tx pgx.Tx, e Event) error

const maxAttempts = 10

type Relay struct {
	Pool     *db.Pool
	Handlers map[string]Handler
	Wake     <-chan struct{} // optional LISTEN wake-up; polling is the fallback
	Interval time.Duration
}

func (r *Relay) Run(ctx context.Context) {
	tick := time.NewTicker(r.Interval)
	defer tick.Stop()
	for ctx.Err() == nil {
		for {
			ok, err := r.processOne(ctx)
			if err != nil {
				slog.Error("outbox relay", "err", err)
			}
			if !ok {
				break
			}
		}
		select {
		case <-ctx.Done():
		case <-tick.C:
		case <-r.Wake:
		}
	}
}

// processOne claims the oldest pending event (SKIP LOCKED, so several API
// instances can relay concurrently), runs its handler as nkwa_app in the
// event's tenant, and marks it processed, all in one transaction.
func (r *Relay) processOne(ctx context.Context) (bool, error) {
	var e Event
	var handlerErr error
	err := pgx.BeginFunc(ctx, r.Pool.Pool, func(tx pgx.Tx) error {
		// Claim only types this relay can handle. An instance that doesn't know a
		// type (older build mid-deploy) must leave it for one that does, never
		// mark it processed.
		err := tx.QueryRow(ctx, `select id, tenant_id, type, payload from outbox_events
			where processed_at is null and attempts < $1 and type = any($2)
			order by id limit 1 for update skip locked`, maxAttempts, r.types()).
			Scan(&e.ID, &e.TenantID, &e.Type, &e.Payload)
		if err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, "set local role nkwa_app"); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx, "select set_config('app.tenant_id', $1, true)", string(e.TenantID)); err != nil {
			return err
		}
		hctx := tenant.With(ctx, tenant.Principal{TenantID: e.TenantID})
		if handlerErr = r.Handlers[e.Type](hctx, tx, e); handlerErr != nil {
			return handlerErr
		}
		_, err = tx.Exec(ctx, `update outbox_events set processed_at = now(), attempts = attempts + 1 where id = $1`, e.ID)
		return err
	})
	switch {
	case errors.Is(err, pgx.ErrNoRows):
		return false, nil
	case handlerErr != nil:
		// Handler failed: the claim rolled back. Record the attempt separately so
		// a poison event stops after maxAttempts instead of blocking forever.
		_, uerr := r.Pool.Exec(ctx, `update outbox_events set attempts = attempts + 1, last_error = $2 where id = $1`,
			e.ID, handlerErr.Error())
		return true, errors.Join(fmt.Errorf("event %d (%s): %w", e.ID, e.Type, handlerErr), uerr)
	case err != nil:
		return false, err
	}
	return true, nil
}

func (r *Relay) types() []string {
	ts := make([]string, 0, len(r.Handlers))
	for t := range r.Handlers {
		ts = append(ts, t)
	}
	return ts
}

// Drain processes pending events until none remain (tests, ops scripts).
func (r *Relay) Drain(ctx context.Context) error {
	for {
		ok, err := r.processOne(ctx)
		if err != nil {
			return err
		}
		if !ok {
			return nil
		}
	}
}

// Fanout runs several consumers of one event type in the same transaction,
// in order. Each must be idempotent on its own.
func Fanout(hs ...Handler) Handler {
	return func(ctx context.Context, tx pgx.Tx, e Event) error {
		for _, h := range hs {
			if err := h(ctx, tx, e); err != nil {
				return err
			}
		}
		return nil
	}
}
