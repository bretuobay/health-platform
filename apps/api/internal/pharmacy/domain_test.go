package pharmacy

import (
	"errors"
	"slices"
	"testing"
	"time"
)

var today = time.Date(2026, 10, 23, 0, 0, 0, 0, time.UTC)

func d(days int) time.Time { return today.AddDate(0, 0, days) }

func TestAllocateFEFO(t *testing.T) {
	batches := []Batch{
		{ID: "late", BatchNo: "L", Expires: d(400), Qty: 500},
		{ID: "expired", BatchNo: "X", Expires: d(-10), Qty: 48},
		{ID: "soon", BatchNo: "S", Expires: d(20), Qty: 30},
	}
	got, err := AllocateFEFO(batches, 24, today)
	if err != nil || len(got) != 1 || got[0].BatchID != "soon" {
		t.Fatalf("24 from soon batch: %+v %v", got, err)
	}
	got, err = AllocateFEFO(batches, 40, today)
	if err != nil || len(got) != 2 || got[0] != (Allocation{"soon", "S", 30}) || got[1] != (Allocation{"late", "L", 10}) {
		t.Fatalf("split across batches: %+v %v", got, err)
	}
	if _, err := AllocateFEFO(batches, 531, today); !errors.Is(err, ErrInsufficient) {
		t.Fatal("expired stock must not count: 530 usable")
	}
	if _, err := AllocateFEFO(batches, 0, today); !errors.Is(err, ErrInvalid) {
		t.Fatal("zero quantity")
	}
}

func TestStatus(t *testing.T) {
	s := Status([]Batch{{Expires: d(20), Qty: 30}, {Expires: d(400), Qty: 100}, {Expires: d(-1), Qty: 5}}, 200, today)
	if s.Usable != 130 || s.Expiring != 30 || s.Expired != 5 {
		t.Fatalf("%+v", s)
	}
	for _, a := range []AlertKind{AlertLow, AlertExpiring, AlertExpired} {
		if !slices.Contains(s.Alerts, a) {
			t.Errorf("missing alert %s in %v", a, s.Alerts)
		}
	}
	if ok := Status([]Batch{{Expires: d(400), Qty: 900}}, 200, today); len(ok.Alerts) != 0 {
		t.Errorf("healthy stock alerted: %v", ok.Alerts)
	}
}
