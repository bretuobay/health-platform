package claims

import (
	"errors"
	"strings"
	"testing"
	"time"
)

func good() Claim {
	return Claim{ID: "c1", NHISNumber: "12345678", PatientName: "Ama Mensah", HasPrimary: true,
		AttendedOn: time.Date(2026, 10, 23, 0, 0, 0, 0, time.UTC), Diagnoses: []string{"B54"},
		Lines: []Line{{Description: "GP consultation", NHISCode: "OPDC01A", Quantity: 1, Pesewas: 4500},
			{Description: "Artemether/Lumefantrine", NHISCode: "ARTLUM1", Quantity: 24, Pesewas: 1920}}}
}

func TestValidate(t *testing.T) {
	if issues := Validate(good()); len(issues) != 0 {
		t.Fatalf("good claim has issues: %v", issues)
	}
	c := good()
	c.NHISNumber, c.Diagnoses = "12", nil
	c.Lines = append(c.Lines, Line{Description: "Malaria RDT", Quantity: 1, Pesewas: 1200})
	issues := Validate(c)
	if len(issues) != 3 || !strings.Contains(strings.Join(issues, "|"), `"Malaria RDT" has no G-DRG`) {
		t.Fatalf("issues = %v", issues)
	}
	if good().Total() != 6420 {
		t.Fatal("total")
	}
}

func TestStatusTransitions(t *testing.T) {
	if s, _ := StatusAfterValidation(StatusDraft, nil); s != StatusReady {
		t.Error("clean draft → ready")
	}
	if s, _ := StatusAfterValidation(StatusRejected, []string{"x"}); s != StatusDraft {
		t.Error("rejected with issues → draft for fixing")
	}
	if _, err := StatusAfterValidation(StatusSubmitted, nil); !errors.Is(err, ErrState) {
		t.Error("submitted claims are frozen")
	}
	if ApplyOutcome(StatusSubmitted, StatusRejected) != nil || ApplyOutcome(StatusAccepted, StatusPaid) != nil {
		t.Error("valid outcomes")
	}
	if !errors.Is(ApplyOutcome(StatusReady, StatusPaid), ErrState) {
		t.Error("cannot pay an unsubmitted claim")
	}
}

func TestExportCSV(t *testing.T) {
	b, err := ExportCSV("FAC-001", "2026-10", []Claim{good()})
	if err != nil {
		t.Fatal(err)
	}
	lines := strings.Split(strings.TrimSpace(string(b)), "\n")
	if len(lines) != 3 || lines[1] != "FAC-001,2026-10,c1,12345678,Ama Mensah,2026-10-23,B54,OPDC01A,GP consultation,1,45.00" {
		t.Fatalf("csv:\n%s", b)
	}
}
