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

// Consumer is a named subscription. Delivery is tracked per (event, consumer),
// so every consumer sees every event of its type exactly once (at-least-once
// with idempotent handlers), whichever relay instance delivers it.
type Consumer struct {
	Name, Type string
	Handle     Handler
}

// On builds a Consumer: outbox.On("encounter.order_placed", "billing.charge", billing.HandleOrderPlaced).
func On(eventType, name string, h Handler) Consumer {
	return Consumer{Name: name, Type: eventType, Handle: h}
}

const maxAttempts = 10

type Relay struct {
	Pool      *db.Pool
	Consumers []Consumer
	Wake      <-chan struct{} // optional LISTEN wake-up; polling is the fallback
	Interval  time.Duration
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

// processOne claims the oldest (event, consumer) pair this relay can deliver
// and has not delivered yet. SKIP LOCKED lets several instances relay at once.
func (r *Relay) processOne(ctx context.Context) (bool, error) {
	types, names := make([]string, len(r.Consumers)), make([]string, len(r.Consumers))
	byName := map[string]Handler{}
	for i, c := range r.Consumers {
		types[i], names[i] = c.Type, c.Name
		byName[c.Name] = c.Handle
	}
	var e Event
	var consumer string
	var handlerErr error
	err := pgx.BeginFunc(ctx, r.Pool.Pool, func(tx pgx.Tx) error {
		err := tx.QueryRow(ctx, `select e.id, e.tenant_id, e.type, e.payload, c.name
			from outbox_events e
			join unnest($1::text[], $2::text[]) as c(type, name) on c.type = e.type
			left join outbox_deliveries d on d.event_id = e.id and d.consumer = c.name
			where e.processed_at is null and (d.event_id is null or (d.processed_at is null and d.attempts < $3))
			order by e.id limit 1 for update of e skip locked`, types, names, maxAttempts).
			Scan(&e.ID, &e.TenantID, &e.Type, &e.Payload, &consumer)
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
		if handlerErr = byName[consumer](hctx, tx, e); handlerErr != nil {
			return handlerErr
		}
		_, err = tx.Exec(ctx, `insert into outbox_deliveries (event_id, consumer, tenant_id, processed_at, attempts)
			values ($1, $2, $3, now(), 1)
			on conflict (event_id, consumer) do update set processed_at = now(), attempts = outbox_deliveries.attempts + 1`,
			e.ID, consumer, e.TenantID)
		return err
	})
	switch {
	case errors.Is(err, pgx.ErrNoRows):
		return false, nil
	case handlerErr != nil:
		// The claim rolled back; record the failed attempt so a poison event
		// stops after maxAttempts for this consumer only.
		_, uerr := r.Pool.Exec(ctx, `insert into outbox_deliveries (event_id, consumer, tenant_id, attempts, last_error)
			values ($1, $2, $3, 1, $4)
			on conflict (event_id, consumer) do update set attempts = outbox_deliveries.attempts + 1, last_error = excluded.last_error`,
			e.ID, consumer, e.TenantID, handlerErr.Error())
		return true, errors.Join(fmt.Errorf("event %d (%s → %s): %w", e.ID, e.Type, consumer, handlerErr), uerr)
	case err != nil:
		return false, err
	}
	return true, nil
}

// Drain processes pending deliveries until none remain (tests, ops scripts).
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
