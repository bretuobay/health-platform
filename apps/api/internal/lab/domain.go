// Package lab is the laboratory information system: sample collection,
// result entry against reference ranges, critical-value alerts and sign-off.
package lab

import (
	"errors"
	"fmt"
	"slices"
	"strconv"
	"strings"
	"time"
)

var (
	ErrInvalid  = errors.New("invalid")
	ErrNotFound = errors.New("lab order not found")
	ErrState    = errors.New("invalid lab order state")
)

type ValueType string

const (
	Numeric ValueType = "numeric"
	Choice  ValueType = "choice"
)

type Analyte struct {
	ID, Code, Name, Unit string
	Type                 ValueType
	Choices, Abnormal    []string
	RefLow, RefHigh      *float64
	CritLow, CritHigh    *float64
}

// RefRange renders the reference interval for reports, e.g. "12.0–17.5".
func (a Analyte) RefRange() string {
	switch {
	case a.Type == Choice:
		return "normal: " + strings.Join(slices.DeleteFunc(slices.Clone(a.Choices), func(c string) bool {
			return slices.Contains(a.Abnormal, c)
		}), ", ")
	case a.RefLow != nil && a.RefHigh != nil:
		return fmt.Sprintf("%g–%g", *a.RefLow, *a.RefHigh)
	}
	return ""
}

type Flag string

const (
	FlagNormal       Flag = "normal"
	FlagLow          Flag = "low"
	FlagHigh         Flag = "high"
	FlagCriticalLow  Flag = "critical_low"
	FlagCriticalHigh Flag = "critical_high"
	FlagAbnormal     Flag = "abnormal"
)

func (f Flag) Critical() bool { return f == FlagCriticalLow || f == FlagCriticalHigh }

type Value struct {
	Num  *float64
	Text string
	Flag Flag
}

func (v Value) String() string {
	if v.Num != nil {
		return strconv.FormatFloat(*v.Num, 'f', -1, 64)
	}
	return v.Text
}

// Interpret validates a raw entry and flags it. Critical limits take
// precedence over reference limits.
func Interpret(a Analyte, raw string) (Value, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return Value{}, fmt.Errorf("%w: %s has no value", ErrInvalid, a.Name)
	}
	if a.Type == Choice {
		if !slices.Contains(a.Choices, raw) {
			return Value{}, fmt.Errorf("%w: %s must be one of %s", ErrInvalid, a.Name, strings.Join(a.Choices, ", "))
		}
		f := FlagNormal
		if slices.Contains(a.Abnormal, raw) {
			f = FlagAbnormal
		}
		return Value{Text: raw, Flag: f}, nil
	}
	n, err := strconv.ParseFloat(strings.ReplaceAll(raw, ",", "."), 64)
	if err != nil || n < 0 {
		return Value{}, fmt.Errorf("%w: %s must be a non-negative number", ErrInvalid, a.Name)
	}
	lt := func(lim *float64) bool { return lim != nil && n < *lim }
	gt := func(lim *float64) bool { return lim != nil && n > *lim }
	f := FlagNormal
	switch {
	case lt(a.CritLow):
		f = FlagCriticalLow
	case gt(a.CritHigh):
		f = FlagCriticalHigh
	case lt(a.RefLow):
		f = FlagLow
	case gt(a.RefHigh):
		f = FlagHigh
	}
	return Value{Num: &n, Flag: f}, nil
}

// Accession is the barcode printed on the specimen: L + yymmdd + daily sequence.
func Accession(day time.Time, seq int) string {
	return fmt.Sprintf("L%s-%04d", day.Format("060102"), seq)
}

// Order statuses (shared with encounter.orders): ordered → in_progress (sample
// collected) → completed (verified).
const (
	StatusOrdered    = "ordered"
	StatusInProgress = "in_progress"
	StatusCompleted  = "completed"
)

// CanVerify enforces sign-off: every analyte resulted, and the verifier is not
// the person who entered the results (four-eyes principle).
func CanVerify(status string, analytes, resulted int, enteredBy []string, verifier string) error {
	switch {
	case status != StatusInProgress:
		return fmt.Errorf("%w: only collected samples with results can be verified", ErrState)
	case resulted < analytes:
		return fmt.Errorf("%w: %d of %d results entered", ErrInvalid, resulted, analytes)
	case slices.Contains(enteredBy, verifier):
		return fmt.Errorf("%w: results must be verified by a different person than who entered them", ErrInvalid)
	}
	return nil
}

// Events.
const (
	EventCritical = "lab.critical_result"
	EventVerified = "lab.results_verified"
)

type CriticalResult struct {
	OrderID   string `json:"orderId"`
	PatientID string `json:"patientId"`
	OrderedBy string `json:"orderedBy"`
	Test      string `json:"test"`
	Analyte   string `json:"analyte"`
	Value     string `json:"value"`
	Unit      string `json:"unit,omitempty"`
	Flag      Flag   `json:"flag"`
}

type ResultsVerified struct {
	OrderID   string `json:"orderId"`
	PatientID string `json:"patientId"`
	Test      string `json:"test"`
}
