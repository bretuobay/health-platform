package patient_test

import (
	"context"
	"errors"
	"fmt"
	"math/rand/v2"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/patient"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/dbtest"
)

func uniqueReg() patient.Registration {
	n := rand.IntN(900_000_000) + 100_000_000
	return patient.Registration{
		GivenName: randomName(), FamilyName: randomName(), Sex: patient.SexFemale,
		BirthDate: patient.BirthDate{Date: time.Date(1990, 1, 2, 0, 0, 0, 0, time.UTC)},
		Phone:     patient.Phone(fmt.Sprintf("+23324%07d", n%10_000_000)),
		GhanaCard: patient.GhanaCardPIN(fmt.Sprintf("GHA-%09d-1", n)),
	}
}

// randomName avoids accidental fuzzy-name matches between test runs
// (dedupe compares letters only, so "Patient1" and "Patient2" would collide).
func randomName() string {
	b := make([]byte, 10)
	for i := range b {
		b[i] = byte('a' + rand.IntN(26))
	}
	return string(b)
}

// The release-blocking test: tenant B must never see tenant A's patients,
// by search, by id, or by a raw query that "forgets" the tenant filter.
func TestTenantIsolation(t *testing.T) {
	pool := dbtest.Pool(t)
	svc := patient.NewService(patient.PostgresUoW{Pool: pool}, time.Now)
	ctxA, ctxB := dbtest.As(t, pool, dbtest.TenantA), dbtest.As(t, pool, dbtest.TenantB)

	p, err := svc.Register(ctxA, uniqueReg(), false)
	if err != nil {
		t.Fatal(err)
	}
	if got, err := svc.Search(ctxB, string(p.Phone)); err != nil || len(got) != 0 {
		t.Fatalf("tenant B search leaked %d rows (err %v)", len(got), err)
	}
	if _, err := svc.Get(ctxB, p.ID); !errors.Is(err, patient.ErrNotFound) {
		t.Fatalf("tenant B get: want ErrNotFound, got %v", err)
	}
	var n int
	if err := pool.InTx(ctxB, func(tx pgx.Tx) error {
		return tx.QueryRow(context.Background(), `select count(*) from patients where id = $1`, p.ID).Scan(&n)
	}); err != nil || n != 0 {
		t.Fatalf("unfiltered query as tenant B saw %d rows (err %v)", n, err)
	}
	if got, err := svc.Search(ctxA, string(p.Phone)); err != nil || len(got) != 1 {
		t.Fatalf("tenant A should find its patient: %d rows, %v", len(got), err)
	}
}

func TestDuplicateAndAudit(t *testing.T) {
	pool := dbtest.Pool(t)
	svc := patient.NewService(patient.PostgresUoW{Pool: pool}, time.Now)
	ctx := dbtest.As(t, pool, dbtest.TenantA)

	reg := uniqueReg()
	p, err := svc.Register(ctx, reg, false)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := svc.Register(ctx, reg, true); !errors.Is(err, patient.ErrDuplicate) {
		t.Fatalf("same Ghana Card must block: %v", err)
	}
	if _, err := svc.Get(ctx, p.ID); err != nil {
		t.Fatal(err)
	}
	var actions []string
	err = pool.InTx(ctx, func(tx pgx.Tx) error {
		rows, err := tx.Query(context.Background(),
			`select action from audit_events where subject_id = $1 order by id`, p.ID)
		if err != nil {
			return err
		}
		actions, err = pgx.CollectRows(rows, pgx.RowTo[string])
		return err
	})
	if err != nil || fmt.Sprint(actions) != "[create read]" {
		t.Fatalf("audit trail = %v (err %v), want [create read]", actions, err)
	}
	// Append-only: the app role cannot rewrite history.
	err = pool.InTx(ctx, func(tx pgx.Tx) error {
		_, err := tx.Exec(context.Background(), `delete from audit_events where subject_id = $1`, p.ID)
		return err
	})
	if err == nil {
		t.Fatal("nkwa_app must not be able to delete audit events")
	}
}
