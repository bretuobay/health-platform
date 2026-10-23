package auth_test

import (
	"context"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/auth"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/staff"
)

type dir struct{}

func (dir) Resolve(context.Context, string) (tenant.Principal, error) {
	return tenant.Principal{TenantID: "t", StaffID: "s"}, nil
}

func call(t *testing.T, h http.Handler, token string) int {
	t.Helper()
	req := httptest.NewRequest("GET", "/", nil)
	req.Header.Set("Authorization", "Bearer "+token)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec.Code
}

func TestMFAEnforcement(t *testing.T) {
	ok := http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(204) })
	auth.RequireMFA = true
	defer func() { auth.RequireMFA = false }()
	mw := auth.Middleware(staff.DevVerifier{}, dir{})
	if c := call(t, mw(ok), "dev:doctor-1#nomfa"); c != 401 {
		t.Errorf("password-only staff session must be rejected: %d", c)
	}
	if c := call(t, mw(ok), "dev:doctor-1"); c != 204 {
		t.Errorf("two-factor session accepted: %d", c)
	}
	stepUp := mw(auth.RequireRecentMFA(15 * time.Minute)(ok))
	if c := call(t, stepUp, "dev:admin-1#stale"); c != 401 {
		t.Errorf("export with a 2 h old sign-in must require step-up: %d", c)
	}
	if c := call(t, stepUp, "dev:admin-1"); c != 204 {
		t.Errorf("fresh two-factor sign-in allowed: %d", c)
	}
}
