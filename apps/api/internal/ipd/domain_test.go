package ipd

import (
	"errors"
	"testing"
	"time"
)

var accra = time.UTC // Africa/Accra is UTC+0

func at(day, h, m int) time.Time { return time.Date(2026, 10, day, h, m, 0, 0, accra) }

func TestBedTransitions(t *testing.T) {
	if CanMoveBed(BedAvailable, BedOccupied) != nil || CanMoveBed(BedOccupied, BedCleaning) != nil || CanMoveBed(BedCleaning, BedAvailable) != nil {
		t.Error("normal cycle must be allowed")
	}
	if !errors.Is(CanMoveBed(BedOccupied, BedAvailable), ErrState) {
		t.Error("an occupied bed must be cleaned before reuse")
	}
	if !errors.Is(CanMoveBed(BedCleaning, BedOccupied), ErrState) {
		t.Error("cannot admit into a bed being cleaned")
	}
}

func TestDoseTimes(t *testing.T) {
	// tds for 2 days, prescribed at 10:30 → first dose at the 14:00 round.
	got := DoseTimes(TDS, 2, at(23, 10, 30), accra)
	want := []time.Time{at(23, 14, 0), at(23, 22, 0), at(24, 6, 0), at(24, 14, 0), at(24, 22, 0), at(25, 6, 0)}
	if len(got) != len(want) {
		t.Fatalf("got %v", got)
	}
	for i := range want {
		if !got[i].Equal(want[i]) {
			t.Fatalf("dose %d = %v, want %v", i, got[i], want[i])
		}
	}
	if d := DoseTimes(OD, 1, at(23, 8, 0), accra); len(d) != 1 || !d[0].Equal(at(23, 8, 0)) {
		t.Errorf("od exactly at round time is due now: %v", d)
	}
	if d := DoseTimes(QDS, 1, at(23, 23, 0), accra); !d[0].Equal(at(24, 0, 0)) || len(d) != 4 {
		t.Errorf("qds late evening starts at midnight: %v", d)
	}
	if len(DoseTimes(PRN, 5, at(23, 9, 0), accra)) != 0 || len(DoseTimes(Stat, 5, at(23, 9, 0), accra)) != 1 {
		t.Error("prn none, stat one")
	}
}

func TestNights(t *testing.T) {
	cases := []struct {
		in, out time.Time
		n       int
	}{
		{at(23, 15, 0), at(23, 19, 0), 1}, // same-day stay = 1 bed-day
		{at(23, 15, 0), at(24, 10, 0), 1}, // one midnight
		{at(23, 15, 0), at(25, 10, 0), 2}, // two midnights
		{at(23, 1, 0), at(26, 0, 30), 3},
	}
	for _, c := range cases {
		if got := Nights(c.in, c.out, accra); len(got) != c.n {
			t.Errorf("%v → %v: %d nights %v, want %d", c.in, c.out, len(got), got, c.n)
		}
	}
	if got := Nights(at(23, 15, 0), at(25, 10, 0), accra); !got[0].Equal(at(23, 0, 0)) || !got[1].Equal(at(24, 0, 0)) {
		t.Errorf("night dates %v", got)
	}
}

func TestChecklistAndOverdue(t *testing.T) {
	c := Checklist{Diagnosed: true, SummarySigned: true}
	if m := c.Missing(); len(m) != 2 || m[0] != "Take-home medicines handed over" {
		t.Errorf("missing %v", m)
	}
	if len((Checklist{Diagnosed: true, SummarySigned: true, BillSettled: true, TakeHomeDone: true}).Missing()) != 0 {
		t.Error("complete checklist")
	}
	if !Overdue(at(23, 6, 0), "due", at(23, 7, 1)) || Overdue(at(23, 6, 0), "due", at(23, 6, 59)) || Overdue(at(23, 6, 0), "given", at(23, 9, 0)) {
		t.Error("overdue rule")
	}
	if DischargeMinutes(at(23, 10, 0), at(23, 11, 25)) != 85 {
		t.Error("discharge minutes")
	}
}

func TestCanGive(t *testing.T) {
	if CanGive(at(23, 20, 0), at(23, 19, 15), accra) != nil {
		t.Error("45 min early is fine (round prep)")
	}
	if !errors.Is(CanGive(at(23, 20, 0), at(23, 16, 0), accra), ErrState) {
		t.Error("4 h early must be refused")
	}
}
