package access

import (
	"errors"
	"testing"
)

func TestRules(t *testing.T) {
	if (Relationship{}).Any() {
		t.Error("no relationship")
	}
	for _, r := range []Relationship{{QueuedToday: true}, {OpenEncounter: true}, {Admitted: true}, {TreatedRecently: true}, {Grant: true}} {
		if !r.Any() {
			t.Errorf("%+v should allow", r)
		}
	}
	if !errors.Is(ValidReason("emergency"), ErrInvalid) || ValidReason("Unconscious in ER, no relative present") != nil {
		t.Error("reason rule")
	}
	if Describe("patient", "break_glass") != "Emergency access to your record" || Describe("fhir.Observation", "export") == "" ||
		Describe("encounter", "read") != "Viewed your visit record" ||
		Describe("consent", "update") != "Recorded your consent choice" ||
		Describe("break_glass.review", "update") != "Privacy officer reviewed an emergency access" {
		t.Error("describe")
	}
}
