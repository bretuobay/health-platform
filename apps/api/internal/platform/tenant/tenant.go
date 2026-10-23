// Package tenant carries the authenticated principal through a request.
package tenant

import (
	"context"
	"errors"
	"slices"
)

type (
	TenantID   string
	FacilityID string
	StaffID    string
)

// Permission strings are stable API; roles map to them per hospital.
type Permission string

const (
	PermPatientRead    Permission = "patient:read"
	PermPatientWrite   Permission = "patient:write"
	PermQueueManage    Permission = "queue:manage"
	PermBreakTheGlass  Permission = "patient:break_glass"
	PermEncounterRead  Permission = "encounter:read"
	PermEncounterWrite Permission = "encounter:write"
	PermBillingManage  Permission = "billing:manage"
	PermLabRead        Permission = "lab:read"
	PermLabWork        Permission = "lab:work"
	PermLabVerify      Permission = "lab:verify"
	PermDispense       Permission = "pharmacy:dispense"
	PermStock          Permission = "pharmacy:stock"
	PermClaims         Permission = "claims:manage"
	PermIPDAdmit       Permission = "ipd:admit"
	PermIPDDischarge   Permission = "ipd:discharge"
	PermIPDWard        Permission = "ipd:ward"
	PermIPDMAR         Permission = "ipd:mar"
	PermIPDBeds        Permission = "ipd:beds"
)

type Principal struct {
	TenantID    TenantID
	FacilityID  FacilityID
	StaffID     StaffID
	Permissions []Permission
}

func (p Principal) Can(perm Permission) bool { return slices.Contains(p.Permissions, perm) }

var ErrNoPrincipal = errors.New("tenant: no principal in context")

type ctxKey struct{}

func With(ctx context.Context, p Principal) context.Context {
	return context.WithValue(ctx, ctxKey{}, p)
}

func From(ctx context.Context) (Principal, error) {
	p, ok := ctx.Value(ctxKey{}).(Principal)
	if !ok {
		return Principal{}, ErrNoPrincipal
	}
	return p, nil
}
