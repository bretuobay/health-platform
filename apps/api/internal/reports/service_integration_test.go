package reports_test

import (
	"testing"
	"time"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/dbtest"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/reports"
)

// Runs against whatever earlier integration tests left in the test branch:
// asserts the queries execute and the invariants hold, not exact counts.
func TestDashboardAndMorbidity(t *testing.T) {
	pool := dbtest.Pool(t)
	ctx := dbtest.AsStaff(t, pool, dbtest.TenantA, "admin-1")
	svc := &reports.Service{Pool: pool, Now: time.Now}

	d, err := svc.Dashboard(ctx, 30)
	if err != nil {
		t.Fatal(err)
	}
	keys := map[string]reports.Target{}
	for _, tg := range d.Targets {
		keys[tg.Key] = tg
	}
	for _, k := range []string{"opd_wait", "discharge_time", "claim_denial", "leakage", "active_staff", "lab_tat", "alos"} {
		if _, ok := keys[k]; !ok {
			t.Errorf("missing target %s", k)
		}
	}
	// Billing via the outbox means no order goes uncharged.
	if l := keys["leakage"].Value; l != nil && *l > 1 {
		t.Errorf("leakage %.1f%% > 1%%: some orders have no charge", *l)
	}
	if d.Occupancy.InService == 0 || d.Occupancy.Occupied > d.Occupancy.InService {
		t.Errorf("occupancy %+v", d.Occupancy)
	}
	if len(d.Days) != 30 {
		t.Errorf("want 30 trend days, got %d", len(d.Days))
	}

	rows, _, err := svc.Morbidity(ctx, time.Now().Format("2006-01"))
	if err != nil {
		t.Fatal(err)
	}
	if len(rows) == 0 {
		t.Error("earlier tests recorded OPD diagnoses this month; morbidity is empty")
	}
	csv := reports.MorbidityCSV("FAC", "2026-10", rows)
	if len(csv) != 1+len(uniqueCodes(rows)) {
		t.Errorf("csv rows %d for %d diagnoses", len(csv)-1, len(uniqueCodes(rows)))
	}
}

func uniqueCodes(rs []reports.MorbidityRow) map[string]bool {
	m := map[string]bool{}
	for _, r := range rs {
		m[r.Code] = true
	}
	return m
}
