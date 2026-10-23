package fhir

import (
	"encoding/json"
	"strings"
	"testing"
	"time"
)

func i(v int) *int         { return &v }
func f(v float64) *float64 { return &v }

var at = time.Date(2026, 10, 23, 9, 30, 0, 0, time.UTC)

func js(t *testing.T, v any) string {
	t.Helper()
	b, err := json.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

func TestPatient(t *testing.T) {
	p := Patient(PatientRow{ID: "p1", MRN: "NKW-2026-000001", Given: "Ama", Other: "Serwaa", Family: "Mensah", Sex: "female",
		Phone: "+233244123456", GhanaCard: "GHA-123456789-0", NHIS: "12345678", BirthDate: time.Date(1950, 1, 1, 0, 0, 0, 0, time.UTC), Estimated: true})
	s := js(t, p)
	for _, want := range []string{`"resourceType":"Patient"`, `"gender":"female"`, `"given":["Ama","Serwaa"]`,
		SystemGhanaCard, SystemNHIS, `"birthDate":"1950-01-01"`, "birthdate-estimated"} {
		if !strings.Contains(s, want) {
			t.Errorf("patient JSON missing %s:\n%s", want, s)
		}
	}
}

func TestVitalsAndLab(t *testing.T) {
	obs := Vitals(VitalsRow{ID: "v1", PatientID: "p1", EncounterID: "e1", At: at, Systolic: i(185), Diastolic: i(110), TempC: f(38.6), SpO2: i(96)})
	if len(obs) != 3 {
		t.Fatalf("BP panel + temp + spo2 = 3, got %d", len(obs))
	}
	s := js(t, obs)
	for _, want := range []string{"85354-9", "8480-6", "8462-4", "8310-5", `"code":"Cel"`, "59408-5", "vital-signs"} {
		if !strings.Contains(s, want) {
			t.Errorf("vitals missing %s", want)
		}
	}
	lab := js(t, Lab(LabRow{ID: "r1", PatientID: "p1", EncounterID: "e1", LOINC: "718-7", Name: "Haemoglobin", Unit: "g/dL",
		Value: "5.8", Flag: "critical_low", Numeric: true, At: at, RefLow: f(12), RefHigh: f(17.5)}))
	for _, want := range []string{`"valueQuantity":{"unit":"g/dL","value":5.8}`, `"code":"LL"`, "referenceRange", "laboratory"} {
		if !strings.Contains(lab, want) {
			t.Errorf("lab missing %s:\n%s", want, lab)
		}
	}
	rdt := js(t, Lab(LabRow{ID: "r2", LOINC: "70569-9", Name: "Malaria RDT", Value: "positive", Flag: "abnormal", At: at}))
	if !strings.Contains(rdt, `"valueString":"positive"`) || !strings.Contains(rdt, `"code":"A"`) {
		t.Errorf("choice result: %s", rdt)
	}
}

func TestEncounterConditionMedication(t *testing.T) {
	end := at.Add(time.Hour)
	e := js(t, Encounter(EncounterRow{ID: "e1", PatientID: "p1", Kind: "ipd", Status: "closed", Start: at, End: &end}))
	if !strings.Contains(e, `"code":"IMP"`) || !strings.Contains(e, `"status":"finished"`) {
		t.Errorf("encounter %s", e)
	}
	c := js(t, Condition(ConditionRow{ID: "d1", PatientID: "p1", EncounterID: "e1", Code: "B50.9", Title: "P. falciparum malaria", Primary: true, Recorded: at}))
	if !strings.Contains(c, SystemICD10) || !strings.Contains(c, "encounter-diagnosis") {
		t.Errorf("condition %s", c)
	}
	m := js(t, MedicationRequest(MedicationRow{ID: "o1", PatientID: "p1", EncounterID: "e1", Drug: "Artemether/Lumefantrine",
		Status: "ordered", Instructions: "4 tabs", Frequency: "tds", Quantity: 24, DurationDays: 3, Authored: at}))
	for _, want := range []string{`"status":"active"`, `"code":"TID"`, `"boundsDuration"`, `"intent":"order"`} {
		if !strings.Contains(m, want) {
			t.Errorf("medication missing %s:\n%s", want, m)
		}
	}
	b := Bundle("https://api.example/fhir", []R{Encounter(EncounterRow{ID: "e1", PatientID: "p1", Kind: "opd", Status: "open", Start: at})})
	if b["total"] != 1 || !strings.Contains(js(t, b), "https://api.example/fhir/Encounter/e1") {
		t.Errorf("bundle %v", b)
	}
}
