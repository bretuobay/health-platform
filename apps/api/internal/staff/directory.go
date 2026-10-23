// Package staff resolves authenticated identities to hospital staff and their permissions.
package staff

import (
	"context"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/auth"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/db"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/httpx"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

// Directory resolves through the SECURITY DEFINER function resolve_staff(),
// the only query allowed to run before a tenant is known.
type Directory struct{ Pool *db.Pool }

func (d Directory) Resolve(ctx context.Context, subject string) (tenant.Principal, error) {
	var p tenant.Principal
	var perms []string
	err := d.Pool.QueryRow(ctx, `select tenant_id, facility_id, staff_id, permissions from resolve_staff($1)`, subject).
		Scan(&p.TenantID, &p.FacilityID, &p.StaffID, &perms)
	if err != nil {
		return p, err
	}
	for _, s := range perms {
		p.Permissions = append(p.Permissions, tenant.Permission(s))
	}
	return p, nil
}

// DevVerifier accepts "dev:<subject>" tokens. Only wired when AUTH_MODE=dev.
// Suffixes simulate assurance levels for testing: "#nomfa" (password only)
// and "#stale" (two-factor, but signed in 2 h ago).
type DevVerifier struct{}

func (DevVerifier) Verify(_ context.Context, token string) (auth.Identity, error) {
	sub, ok := strings.CutPrefix(token, "dev:")
	if !ok || sub == "" {
		return auth.Identity{}, errors.New("dev token must be dev:<subject>")
	}
	id := auth.Identity{Subject: sub, MFA: true, AuthTime: time.Now()}
	if s, ok := strings.CutSuffix(sub, "#nomfa"); ok {
		id.Subject, id.MFA = s, false
	} else if s, ok := strings.CutSuffix(sub, "#stale"); ok {
		id.Subject, id.AuthTime = s, time.Now().Add(-2*time.Hour)
	}
	return id, nil
}

// Me serves the signed-in staff member's profile so clients can show only
// the modules their role allows (the API still enforces every permission).
func Me(d Directory) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		p, err := tenant.From(r.Context())
		if err != nil {
			httpx.Error(w, http.StatusUnauthorized, "not signed in")
			return
		}
		var name, role, facility string
		if err := d.Pool.QueryRow(r.Context(), `select s.full_name, s.role, f.name from staff s
			join facilities f on f.id = s.facility_id where s.id = $1`, p.StaffID).Scan(&name, &role, &facility); err != nil {
			httpx.Error(w, http.StatusInternalServerError, "profile lookup failed")
			return
		}
		perms := make([]string, len(p.Permissions))
		for i, x := range p.Permissions {
			perms[i] = string(x)
		}
		httpx.JSON(w, http.StatusOK, map[string]any{"staffId": p.StaffID, "name": name, "role": role,
			"facility": facility, "permissions": perms})
	}
}
