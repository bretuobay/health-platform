package encounter

import (
	"errors"
	"testing"
)

func ip(v int) *int         { return &v }
func fp(v float64) *float64 { return &v }

func TestVitalsValidate(t *testing.T) {
	if err := (Vitals{Systolic: ip(1200), Diastolic: ip(80)}).Validate(); !errors.Is(err, ErrInvalid) {
		t.Error("systolic 1200 is a typo and must be rejected")
	}
	if err := (Vitals{Systolic: ip(120)}).Validate(); !errors.Is(err, ErrInvalid) {
		t.Error("half a blood pressure must be rejected")
	}
	if err := (Vitals{Systolic: ip(80), Diastolic: ip(120)}).Validate(); !errors.Is(err, ErrInvalid) {
		t.Error("diastolic above systolic must be rejected")
	}
	if err := (Vitals{Systolic: ip(190), Diastolic: ip(125), TempC: fp(39.8)}).Validate(); err != nil {
		t.Errorf("abnormal-but-possible values are valid: %v", err)
	}
}

func TestVitalsFlags(t *testing.T) {
	flags := Vitals{Systolic: ip(185), Diastolic: ip(110), TempC: fp(38.4), SpO2: ip(91), Pulse: ip(72)}.Flags()
	want := map[string]FlagLevel{"bp": FlagCritical, "temp": FlagWarning, "spo2": FlagWarning}
	if len(flags) != len(want) {
		t.Fatalf("flags = %+v", flags)
	}
	for _, f := range flags {
		if want[f.Field] != f.Level {
			t.Errorf("%s = %s, want %s", f.Field, f.Level, want[f.Field])
		}
	}
	if fs := (Vitals{Systolic: ip(118), Diastolic: ip(76), TempC: fp(36.8)}).Flags(); len(fs) != 0 {
		t.Errorf("normal vitals flagged: %+v", fs)
	}
}

func TestCheckAllergy(t *testing.T) {
	amox := CatalogItem{Kind: KindDrug, Name: "Amoxicillin 500mg", Ingredient: "amoxicillin"}
	var a *AllergyError
	if err := CheckAllergy(amox, []string{"Amoxicillin"}, ""); !errors.As(err, &a) {
		t.Fatal("allergy must block")
	}
	if err := CheckAllergy(amox, []string{"amoxicillin"}, "Tolerated before; mild rash only"); err != nil {
		t.Fatal("documented override must pass")
	}
	if err := CheckAllergy(amox, []string{"sulfa"}, ""); err != nil {
		t.Fatal("unrelated allergy must pass")
	}
	lab := CatalogItem{Kind: KindLab, Name: "FBC"}
	if err := CheckAllergy(lab, []string{"amoxicillin"}, ""); err != nil {
		t.Fatal("labs never conflict")
	}
}

func TestCanClose(t *testing.T) {
	open := Encounter{Status: StatusOpen}
	if err := CanClose(open, 0); !errors.Is(err, ErrInvalid) {
		t.Error("closing without a diagnosis must fail (NHIS rejects undiagnosed claims)")
	}
	if err := CanClose(open, 1); err != nil {
		t.Errorf("open + diagnosis should close: %v", err)
	}
	if err := CanClose(Encounter{Status: StatusClosed}, 1); !errors.Is(err, ErrClosed) {
		t.Error("closing twice must fail")
	}
}

func TestCheckInteractions(t *testing.T) {
	cipro := CatalogItem{Kind: KindDrug, Name: "Ciprofloxacin", Ingredient: "ciprofloxacin"}
	found := []Interaction{{With: "Ibuprofen 400mg", Severity: "moderate", Note: "seizure risk"}}
	var ie *InteractionError
	if err := CheckInteractions(cipro, found, ""); !errors.As(err, &ie) || len(ie.Interactions) != 1 {
		t.Fatalf("interaction must block: %v", err)
	}
	if err := CheckInteractions(cipro, found, "Short course, monitored"); err != nil {
		t.Fatal("acknowledged interaction must pass")
	}
	if err := CheckInteractions(cipro, nil, ""); err != nil {
		t.Fatal("no interactions")
	}
}
