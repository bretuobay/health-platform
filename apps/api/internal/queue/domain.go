// Package queue issues OPD tokens and computes the live board.
package queue

import (
	"errors"
	"fmt"
	"slices"
	"time"
)

type (
	TokenID      string
	ServicePoint string // e.g. "OPD-GEN", "ANC", "PAEDS"
)

type Status string

const (
	StatusWaiting   Status = "waiting"
	StatusCalled    Status = "called"
	StatusInConsult Status = "in_consult"
	StatusDone      Status = "done"
	StatusNoShow    Status = "no_show"
)

// Priority follows common Ghanaian OPD triage practice: emergencies first,
// then the elderly (70+), pregnant women and children under 5, then everyone else.
type Priority int

const (
	PriorityNormal Priority = iota
	PriorityVulnerable
	PriorityEmergency
)

type Token struct {
	ID           TokenID
	Number       string // human-readable, e.g. "A-023"
	PatientID    string
	PatientName  string // first name + initial only: safe for public screens
	ServicePoint ServicePoint
	Priority     Priority
	Status       Status
	IssuedAt     time.Time
	CalledAt     *time.Time
	Room         string
}

var ErrTransition = errors.New("invalid token transition")

var transitions = map[Status][]Status{
	StatusWaiting:   {StatusCalled, StatusNoShow},
	StatusCalled:    {StatusInConsult, StatusWaiting, StatusNoShow}, // back to waiting = recall later
	StatusInConsult: {StatusDone},
}

func (t Token) To(next Status, at time.Time) (Token, error) {
	if !slices.Contains(transitions[t.Status], next) {
		return t, fmt.Errorf("%w: %s → %s", ErrTransition, t.Status, next)
	}
	t.Status = next
	if next == StatusCalled {
		t.CalledAt = &at
	}
	return t, nil
}

// FormatNumber renders a daily sequence as "A-023". Letters roll over every 999.
func FormatNumber(seq int) string {
	return fmt.Sprintf("%c-%03d", 'A'+rune((seq-1)/999%26), (seq-1)%999+1)
}

// Order sorts waiting tokens: priority desc, then first come first served.
func Order(ts []Token) []Token {
	out := slices.Clone(ts)
	slices.SortStableFunc(out, func(a, b Token) int {
		if a.Priority != b.Priority {
			return int(b.Priority - a.Priority)
		}
		return a.IssuedAt.Compare(b.IssuedAt)
	})
	return out
}

// Board is the public queue display + per-patient estimates.
type Board struct {
	ServicePoint ServicePoint
	NowServing   []Token
	Waiting      []BoardEntry
}

type BoardEntry struct {
	Token    Token
	Position int
	ETA      time.Duration
}

// BuildBoard estimates waits from the rolling median consult time and the
// number of clinicians currently consulting at that service point.
func BuildBoard(sp ServicePoint, tokens []Token, medianConsult time.Duration, clinicians int) Board {
	b := Board{ServicePoint: sp}
	clinicians = max(clinicians, 1)
	var waiting []Token
	for _, t := range tokens {
		switch t.Status {
		case StatusCalled, StatusInConsult:
			b.NowServing = append(b.NowServing, t)
		case StatusWaiting:
			waiting = append(waiting, t)
		}
	}
	for i, t := range Order(waiting) {
		eta := time.Duration((i/clinicians)+1) * medianConsult
		b.Waiting = append(b.Waiting, BoardEntry{Token: t, Position: i + 1, ETA: eta})
	}
	return b
}
