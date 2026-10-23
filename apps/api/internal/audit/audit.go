// Package audit writes the immutable access log required for patient data.
// Events are written in the caller's transaction: if the audit row fails, the
// read or write it describes fails too.
package audit

import (
	"context"
	"encoding/json"

	"github.com/jackc/pgx/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

type Action string

const (
	ActionRead       Action = "read"
	ActionCreate     Action = "create"
	ActionUpdate     Action = "update"
	ActionSearch     Action = "search"
	ActionPrint      Action = "print"
	ActionExport     Action = "export"
	ActionBreakGlass Action = "break_glass"
)

type Event struct {
	Action    Action
	Resource  string // e.g. "patient"
	SubjectID string // patient id the event concerns, if any
	Reason    string // mandatory for break_glass
	Meta      map[string]any
}

func Record(ctx context.Context, tx pgx.Tx, e Event) error {
	p, err := tenant.From(ctx)
	if err != nil {
		return err
	}
	meta, err := json.Marshal(e.Meta)
	if err != nil {
		return err
	}
	_, err = tx.Exec(ctx, `
		insert into audit_events (tenant_id, facility_id, staff_id, action, resource, subject_id, reason, meta)
		values ($1, $2, $3, $4, $5, nullif($6, '')::uuid, nullif($7, ''), $8)`,
		p.TenantID, p.FacilityID, p.StaffID, e.Action, e.Resource, e.SubjectID, e.Reason, meta)
	return err
}
