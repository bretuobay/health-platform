// Package dbtest connects integration tests to a real Postgres (a Neon
// branch in CI, local Postgres otherwise). Tests skip when TEST_DATABASE_URL
// is unset so `go test ./...` stays hermetic.
package dbtest

import (
	"context"
	"os"
	"testing"
	"time"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/db"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

// Seeded tenants (db/seed.sql).
var (
	TenantA = tenant.Principal{TenantID: "00000000-0000-0000-0000-0000000000a1", FacilityID: "00000000-0000-0000-0000-0000000000a2",
		StaffID: "", Permissions: []tenant.Permission{tenant.PermPatientRead, tenant.PermPatientWrite, tenant.PermQueueManage}}
	TenantB = tenant.Principal{TenantID: "00000000-0000-0000-0000-0000000000b1", FacilityID: "00000000-0000-0000-0000-0000000000b2",
		StaffID: "", Permissions: []tenant.Permission{tenant.PermPatientRead, tenant.PermPatientWrite, tenant.PermQueueManage}}
)

// Pool opens the test database or skips the test.
func Pool(t *testing.T) *db.Pool {
	t.Helper()
	url := os.Getenv("TEST_DATABASE_URL")
	if url == "" {
		t.Skip("TEST_DATABASE_URL not set")
	}
	p, err := db.Open(context.Background(), url)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(p.Close)
	return p
}

// As returns a context acting as principal p, with StaffID resolved from the seed.
func As(t *testing.T, pool *db.Pool, p tenant.Principal) context.Context {
	t.Helper()
	ctx := context.Background()
	if err := pool.QueryRow(ctx, `select id from staff where tenant_id = $1 limit 1`, p.TenantID).Scan(&p.StaffID); err != nil {
		t.Fatalf("resolve seeded staff: %v", err)
	}
	return tenant.With(ctx, p)
}

// AsStaff acts as a specific seeded staff member (by idp_subject), e.g. to
// test four-eyes rules that need two different people.
func AsStaff(t *testing.T, pool *db.Pool, p tenant.Principal, subject string) context.Context {
	t.Helper()
	if err := pool.QueryRow(context.Background(), `select id from staff where idp_subject = $1`, subject).Scan(&p.StaffID); err != nil {
		t.Fatalf("resolve staff %s: %v", subject, err)
	}
	return tenant.With(context.Background(), p)
}

// Eventually polls cond until it holds or timeout passes. Outbox delivery is
// eventually consistent: a relay in a parallel test package may hold the
// event lock (SKIP LOCKED), so assertions on event outcomes must wait, not peek.
func Eventually(t *testing.T, timeout time.Duration, cond func() bool) bool {
	t.Helper()
	deadline := time.Now().Add(timeout)
	for {
		if cond() {
			return true
		}
		if time.Now().After(deadline) {
			return false
		}
		time.Sleep(100 * time.Millisecond)
	}
}
