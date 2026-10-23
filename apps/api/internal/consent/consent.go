// Package consent records and answers "may we do X with this patient's data".
// Defaults (no record yet): SMS on, record sharing on. These are Ghanaian
// care-delivery defaults; a stricter market config would flip sharing to off.
package consent

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"
)

type Purpose string

const (
	SMS           Purpose = "sms"            // queue, results and receipt messages
	RecordSharing Purpose = "record_sharing" // FHIR exchange with other health systems
)

var defaults = map[Purpose]bool{SMS: true, RecordSharing: true}

var ErrInvalid = errors.New("invalid")

func Parse(s string) (Purpose, error) {
	p := Purpose(s)
	if _, ok := defaults[p]; !ok {
		return "", fmt.Errorf("%w: unknown consent purpose %q", ErrInvalid, s)
	}
	return p, nil
}

// Allowed returns the current decision for one purpose (latest record wins).
func Allowed(ctx context.Context, tx pgx.Tx, patientID string, p Purpose) (bool, error) {
	var g bool
	err := tx.QueryRow(ctx, `select granted from consents where patient_id = $1 and purpose = $2
		order by recorded_at desc limit 1`, patientID, p).Scan(&g)
	if errors.Is(err, pgx.ErrNoRows) {
		return defaults[p], nil
	}
	return g, err
}

type State struct {
	Purpose    Purpose
	Granted    bool
	Channel    string
	RecordedAt *time.Time // nil = default, never recorded
}

func Current(ctx context.Context, tx pgx.Tx, patientID string) ([]State, error) {
	var out []State
	for _, p := range []Purpose{SMS, RecordSharing} {
		st := State{Purpose: p, Granted: defaults[p], Channel: "default"}
		var at time.Time
		err := tx.QueryRow(ctx, `select granted, channel, recorded_at from consents where patient_id = $1 and purpose = $2
			order by recorded_at desc limit 1`, patientID, p).Scan(&st.Granted, &st.Channel, &at)
		if err == nil {
			st.RecordedAt = &at
		} else if !errors.Is(err, pgx.ErrNoRows) {
			return nil, err
		}
		out = append(out, st)
	}
	return out, nil
}

// Record appends a decision (history is kept; withdrawal is a new row).
func Record(ctx context.Context, tx pgx.Tx, tenantID, patientID string, p Purpose, granted bool, staffID, channel string) error {
	_, err := tx.Exec(ctx, `insert into consents (tenant_id, patient_id, purpose, granted, recorded_by, channel)
		values ($1, $2, $3, $4, nullif($5, '')::uuid, $6)`, tenantID, patientID, p, granted, staffID, channel)
	return err
}
