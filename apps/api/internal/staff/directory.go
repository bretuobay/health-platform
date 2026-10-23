// Package staff resolves authenticated identities to hospital staff and their permissions.
package staff

import (
	"context"
	"errors"
	"strings"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/auth"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/db"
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
type DevVerifier struct{}

func (DevVerifier) Verify(_ context.Context, token string) (auth.Identity, error) {
	sub, ok := strings.CutPrefix(token, "dev:")
	if !ok || sub == "" {
		return auth.Identity{}, errors.New("dev token must be dev:<subject>")
	}
	return auth.Identity{Subject: sub}, nil
}
