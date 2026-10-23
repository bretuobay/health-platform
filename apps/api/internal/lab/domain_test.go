package lab

import (
	"errors"
	"testing"
	"time"
)

func f(v float64) *float64 { return &v }

var hb = Analyte{Name: "Haemoglobin", Unit: "g/dL", Type: Numeric, RefLow: f(12), RefHigh: f(17.5), CritLow: f(7), CritHigh: f(20)}
var rdt = Analyte{Name: "Malaria RDT", Type: Choice, Choices: []string{"negative", "positive"}, Abnormal: []string{"positive"}}

func TestInterpret(t *testing.T) {
	cases := []struct {
		a    Analyte
		raw  string
		want Flag
	}{
		{hb, "13.4", FlagNormal}, {hb, "10,9", FlagLow}, {hb, "6.2", FlagCriticalLow},
		{hb, "18", FlagHigh}, {hb, "21", FlagCriticalHigh},
		{rdt, "negative", FlagNormal}, {rdt, "positive", FlagAbnormal},
	}
	for _, c := range cases {
		v, err := Interpret(c.a, c.raw)
		if err != nil || v.Flag != c.want {
			t.Errorf("%s %q = %v %v, want %v", c.a.Name, c.raw, v.Flag, err, c.want)
		}
	}
	for _, bad := range []struct {
		a   Analyte
		raw string
	}{{hb, ""}, {hb, "abc"}, {hb, "-1"}, {rdt, "maybe"}} {
		if _, err := Interpret(bad.a, bad.raw); !errors.Is(err, ErrInvalid) {
			t.Errorf("%s %q should be invalid", bad.a.Name, bad.raw)
		}
	}
	if !FlagCriticalLow.Critical() || FlagLow.Critical() {
		t.Error("Critical()")
	}
}

func TestRefRangeAndAccession(t *testing.T) {
	if hb.RefRange() != "12–17.5" || rdt.RefRange() != "normal: negative" {
		t.Errorf("ranges %q %q", hb.RefRange(), rdt.RefRange())
	}
	if got := Accession(time.Date(2026, 10, 23, 0, 0, 0, 0, time.UTC), 7); got != "L261023-0007" {
		t.Errorf("accession %s", got)
	}
}

func TestCanVerify(t *testing.T) {
	if err := CanVerify(StatusInProgress, 3, 2, []string{"a"}, "b"); !errors.Is(err, ErrInvalid) {
		t.Error("incomplete results must block verification")
	}
	if err := CanVerify(StatusInProgress, 3, 3, []string{"a"}, "a"); !errors.Is(err, ErrInvalid) {
		t.Error("self-verification must be blocked")
	}
	if err := CanVerify(StatusOrdered, 3, 3, []string{"a"}, "b"); !errors.Is(err, ErrState) {
		t.Error("uncollected sample cannot be verified")
	}
	if err := CanVerify(StatusInProgress, 3, 3, []string{"a"}, "b"); err != nil {
		t.Errorf("valid verification: %v", err)
	}
}
