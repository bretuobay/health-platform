package reports

import (
	"testing"
	"time"
)

func d(y int, m time.Month, day int) time.Time { return time.Date(y, m, day, 0, 0, 0, 0, time.UTC) }

func TestRatio(t *testing.T) {
	if Ratio(1, 0) != nil || *Ratio(1, 3) != 33.3 {
		t.Error("ratio")
	}
}

func TestTargetMet(t *testing.T) {
	v := 22.0
	if !*(Target{Value: &v, Goal: 25, LowerIsBetter: true}).Met() {
		t.Error("22 min wait meets ≤ 25")
	}
	if *(Target{Value: &v, Goal: 90}).Met() {
		t.Error("22% active staff misses ≥ 90")
	}
	if (Target{Goal: 5}).Met() != nil {
		t.Error("no data → unknown")
	}
}

func TestAgeBand(t *testing.T) {
	visit := d(2026, 10, 23)
	cases := map[time.Time]string{
		d(2026, 10, 10): "0-28d", d(2026, 6, 1): "1-11m", d(2024, 1, 1): "1-4", d(2016, 10, 24): "9",
		d(2008, 1, 1): "18-19", d(1988, 3, 14): "35-49", d(1950, 1, 1): "70+",
	}
	cases[d(2016, 10, 24)] = "5-9" // turns 10 tomorrow
	for dob, want := range cases {
		if got := AgeBand(dob, visit); got != want {
			t.Errorf("dob %v → %s, want %s", dob.Format(time.DateOnly), got, want)
		}
	}
}

func TestMorbidityCSV(t *testing.T) {
	rows := MorbidityCSV("FAC", "2026-10", []MorbidityRow{
		{"B54", "Malaria", "20-34", "female", 3}, {"B54", "Malaria", "1-4", "male", 2}, {"A01.0", "Typhoid", "35-49", "male", 1},
	})
	if len(rows) != 3 || rows[1][2] != "A01.0" || rows[2][len(rows[2])-1] != "5" {
		t.Fatalf("rows %v", rows)
	}
	if len(rows[0]) != 4+2*len(AgeBands)+1 {
		t.Fatalf("header width %d", len(rows[0]))
	}
}
