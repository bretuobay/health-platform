// Package claims assembles, validates and exports NHIS claims, and tracks
// their outcome. The export format is an adapter: CSV until the NHIA
// claim-it specification is integrated.
package claims

import (
	"bytes"
	"encoding/csv"
	"errors"
	"fmt"
	"regexp"
	"strconv"
	"strings"
	"time"
)

var (
	ErrInvalid  = errors.New("invalid")
	ErrNotFound = errors.New("claim not found")
	ErrState    = errors.New("invalid claim state")
)

type Status string

const (
	StatusDraft     Status = "draft"     // has validation issues
	StatusReady     Status = "ready"     // passes validation, awaiting batch
	StatusSubmitted Status = "submitted" // exported in a batch
	StatusAccepted  Status = "accepted"
	StatusRejected  Status = "rejected"
	StatusPaid      Status = "paid"
)

type Line struct {
	ChargeID, Description, NHISCode string
	Quantity                        int
	Pesewas                         int64
}

type Claim struct {
	ID, EncounterID, PatientID, PatientName, NHISNumber string
	Status                                              Status
	AttendedOn                                          time.Time
	Diagnoses                                           []string // ICD-10, primary first
	HasPrimary                                          bool
	Lines                                               []Line
	Issues                                              []string
	RejectionCode, RejectionNote                        string
}

func (c Claim) Total() int64 {
	var t int64
	for _, l := range c.Lines {
		t += l.Pesewas
	}
	return t
}

var nhisRe = regexp.MustCompile(`^\d{8,10}$`)

// Validate returns the reasons NHIA would reject this claim. Catching them
// here is how the PRD's denial-rate target (12% → 5%) is met.
func Validate(c Claim) []string {
	var issues []string
	if !nhisRe.MatchString(c.NHISNumber) {
		issues = append(issues, "NHIS membership number missing or malformed")
	}
	if len(c.Diagnoses) == 0 {
		issues = append(issues, "No diagnosis recorded")
	} else if !c.HasPrimary {
		issues = append(issues, "No primary diagnosis marked")
	}
	if len(c.Lines) == 0 {
		issues = append(issues, "No NHIS-covered services on this visit")
	}
	for _, l := range c.Lines {
		if strings.TrimSpace(l.NHISCode) == "" {
			issues = append(issues, fmt.Sprintf("%q has no G-DRG / NHIS medicine code in the tariff", l.Description))
		}
	}
	return issues
}

// StatusAfterValidation moves draft ↔ ready; later states are not reopened
// except a rejected claim, which returns to draft/ready for resubmission.
func StatusAfterValidation(current Status, issues []string) (Status, error) {
	switch current {
	case StatusDraft, StatusReady, StatusRejected:
		if len(issues) > 0 {
			return StatusDraft, nil
		}
		return StatusReady, nil
	}
	return current, fmt.Errorf("%w: a %s claim cannot be changed", ErrState, current)
}

// Outcome transitions recorded from NHIA's response.
func ApplyOutcome(current Status, outcome Status) error {
	allowed := map[Status][]Status{
		StatusSubmitted: {StatusAccepted, StatusRejected},
		StatusAccepted:  {StatusPaid},
	}
	for _, s := range allowed[current] {
		if s == outcome {
			return nil
		}
	}
	return fmt.Errorf("%w: %s → %s", ErrState, current, outcome)
}

// Local rejection reasons until the NHIA code list is loaded.
var RejectionReasons = map[string]string{
	"R01": "Membership expired or not found",
	"R02": "Diagnosis not covered / inconsistent with services",
	"R03": "Missing or wrong tariff code",
	"R04": "Duplicate claim",
	"R05": "Missing supporting documents",
	"R99": "Other (see note)",
}

// ExportCSV renders a batch, one row per claim line.
func ExportCSV(facilityCode, period string, cs []Claim) ([]byte, error) {
	var buf bytes.Buffer
	w := csv.NewWriter(&buf)
	_ = w.Write([]string{"facility_code", "period", "claim_id", "nhis_number", "patient_name", "attendance_date",
		"diagnoses", "line_code", "description", "quantity", "amount_ghs"})
	for _, c := range cs {
		for _, l := range c.Lines {
			_ = w.Write([]string{facilityCode, period, c.ID, c.NHISNumber, c.PatientName, c.AttendedOn.Format(time.DateOnly),
				strings.Join(c.Diagnoses, ";"), l.NHISCode, l.Description, strconv.Itoa(l.Quantity),
				fmt.Sprintf("%d.%02d", l.Pesewas/100, l.Pesewas%100)})
		}
	}
	w.Flush()
	return buf.Bytes(), w.Error()
}
