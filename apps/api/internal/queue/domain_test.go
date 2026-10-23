package queue

import (
	"errors"
	"testing"
	"time"
)

func TestFormatNumber(t *testing.T) {
	for seq, want := range map[int]string{1: "A-001", 23: "A-023", 999: "A-999", 1000: "B-001"} {
		if got := FormatNumber(seq); got != want {
			t.Errorf("FormatNumber(%d) = %s, want %s", seq, got, want)
		}
	}
}

func TestTransitions(t *testing.T) {
	now := time.Now()
	tok := Token{Status: StatusWaiting}
	tok, err := tok.To(StatusCalled, now)
	if err != nil || tok.CalledAt == nil {
		t.Fatalf("waiting→called: %v", err)
	}
	if _, err := tok.To(StatusDone, now); !errors.Is(err, ErrTransition) {
		t.Fatal("called→done must go through in_consult")
	}
}

func TestBuildBoardPriorityAndETA(t *testing.T) {
	t0 := time.Date(2026, 10, 23, 8, 0, 0, 0, time.UTC)
	tokens := []Token{
		{Number: "A-001", Status: StatusInConsult, IssuedAt: t0},
		{Number: "A-002", Status: StatusWaiting, IssuedAt: t0.Add(1 * time.Minute)},
		{Number: "A-003", Status: StatusWaiting, IssuedAt: t0.Add(2 * time.Minute)},
		{Number: "A-004", Status: StatusWaiting, IssuedAt: t0.Add(3 * time.Minute), Priority: PriorityVulnerable},
		{Number: "A-005", Status: StatusWaiting, IssuedAt: t0.Add(4 * time.Minute), Priority: PriorityEmergency},
	}
	b := BuildBoard("OPD-GEN", tokens, 12*time.Minute, 2)
	order := []string{"A-005", "A-004", "A-002", "A-003"}
	etas := []time.Duration{12, 12, 24, 24}
	for i, e := range b.Waiting {
		if e.Token.Number != order[i] || e.ETA != etas[i]*time.Minute {
			t.Errorf("pos %d = %s eta %v, want %s eta %v", i+1, e.Token.Number, e.ETA, order[i], etas[i]*time.Minute)
		}
	}
	if len(b.NowServing) != 1 {
		t.Errorf("now serving = %d, want 1", len(b.NowServing))
	}
}
