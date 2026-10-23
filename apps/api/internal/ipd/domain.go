// Package ipd is inpatient care: the bed board, admission/transfer/discharge
// (ADT), nightly accommodation charges and the medication administration
// record (MAR).
package ipd

import (
	"errors"
	"fmt"
	"slices"
	"time"
)

var (
	ErrInvalid  = errors.New("invalid")
	ErrNotFound = errors.New("not found")
	ErrState    = errors.New("invalid state")
)

// ── Beds ─────────────────────────────────────────────────────────────────

type BedStatus string

const (
	BedAvailable   BedStatus = "available"
	BedOccupied    BedStatus = "occupied"
	BedCleaning    BedStatus = "cleaning"
	BedMaintenance BedStatus = "maintenance"
)

var bedTransitions = map[BedStatus][]BedStatus{
	BedAvailable:   {BedOccupied, BedMaintenance},
	BedOccupied:    {BedCleaning}, // patient leaves → always cleaned first
	BedCleaning:    {BedAvailable, BedMaintenance},
	BedMaintenance: {BedAvailable},
}

func CanMoveBed(from, to BedStatus) error {
	if slices.Contains(bedTransitions[from], to) {
		return nil
	}
	return fmt.Errorf("%w: bed cannot go from %s to %s", ErrState, from, to)
}

// ── Dose schedule ────────────────────────────────────────────────────────

type Frequency string

const (
	Stat Frequency = "stat"
	OD   Frequency = "od"
	BD   Frequency = "bd"
	TDS  Frequency = "tds"
	QDS  Frequency = "qds"
	PRN  Frequency = "prn"
)

// Fixed ward-round hours, so the nurse's drug round is predictable.
var roundHours = map[Frequency][]int{OD: {8}, BD: {8, 20}, TDS: {6, 14, 22}, QDS: {0, 6, 12, 18}}

func ParseFrequency(s string) (Frequency, error) {
	f := Frequency(s)
	switch f {
	case Stat, OD, BD, TDS, QDS, PRN:
		return f, nil
	}
	return "", fmt.Errorf("%w: frequency must be stat, od, bd, tds, qds or prn", ErrInvalid)
}

// DoseTimes schedules a course starting at the first round at or after start.
// stat = one dose now; prn = none scheduled (given on demand and recorded ad hoc).
func DoseTimes(f Frequency, days int, start time.Time, loc *time.Location) []time.Time {
	switch f {
	case Stat:
		return []time.Time{start}
	case PRN:
		return nil
	}
	hours := roundHours[f]
	total := len(hours) * max(days, 1)
	local := start.In(loc)
	day := time.Date(local.Year(), local.Month(), local.Day(), 0, 0, 0, 0, loc)
	var out []time.Time
	for d := 0; len(out) < total; d++ {
		for _, h := range hours {
			t := day.AddDate(0, 0, d).Add(time.Duration(h) * time.Hour)
			if !t.Before(local.Truncate(time.Minute)) && len(out) < total {
				out = append(out, t)
			}
		}
	}
	return out
}

// GraceForDose: a dose not recorded this long after it was due is overdue.
const GraceForDose = time.Hour

// EarliestGive: a dose may be given up to this long before it is due (round
// prep), never earlier. Prevents charting tonight's dose this afternoon.
const EarliestGive = time.Hour

func CanGive(due, now time.Time, loc *time.Location) error {
	if due.After(now.Add(EarliestGive)) {
		return fmt.Errorf("%w: this dose is not due until %s", ErrState, due.In(loc).Format("Mon 15:04"))
	}
	return nil
}

func Overdue(due time.Time, status string, now time.Time) bool {
	return status == "due" && now.After(due.Add(GraceForDose))
}

// ── Bed nights ───────────────────────────────────────────────────────────

// Nights returns the census dates to charge: one per midnight the patient was
// admitted over, and at least one (a same-day admission is still a bed-day).
// Dates are the evening of the night (admitted 23 Oct, left 25 Oct → 23, 24).
func Nights(admitted, until time.Time, loc *time.Location) []time.Time {
	day := func(t time.Time) time.Time {
		t = t.In(loc)
		return time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, loc)
	}
	first, last := day(admitted), day(until)
	var out []time.Time
	for d := first; d.Before(last); d = d.AddDate(0, 0, 1) {
		out = append(out, d)
	}
	if len(out) == 0 {
		out = []time.Time{first}
	}
	return out
}

// ── Discharge ────────────────────────────────────────────────────────────

type Checklist struct {
	Diagnosed     bool // NHIS claims (and closing the record) need a diagnosis
	SummarySigned bool
	BillSettled   bool // cash balance 0 (NHIS portions go to the claim)
	TakeHomeDone  bool // take-home medicines dispensed or none needed
	PendingDoses  int  // scheduled doses still "due" (will be cancelled)
}

// Missing lists what blocks discharge, in the order staff should do it.
func (c Checklist) Missing() []string {
	var m []string
	if !c.Diagnosed {
		m = append(m, "Diagnosis on the admission record")
	}
	if !c.SummarySigned {
		m = append(m, "Discharge summary signed by the doctor")
	}
	if !c.TakeHomeDone {
		m = append(m, "Take-home medicines handed over")
	}
	if !c.BillSettled {
		m = append(m, "Final bill settled at billing")
	}
	return m
}

// DischargeMinutes is the PRD metric (target ≤ 90).
func DischargeMinutes(started, done time.Time) int { return int(done.Sub(started).Minutes()) }
