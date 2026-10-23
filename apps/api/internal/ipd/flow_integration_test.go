package ipd_test

import (
	"context"
	"errors"
	"fmt"
	"math/rand/v2"
	"slices"
	"testing"
	"time"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/billing"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/claims"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/encounter"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/ipd"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/patient"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/dbtest"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/outbox"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/queue"
)

func name() string {
	b := make([]byte, 9)
	for i := range b {
		b[i] = byte('a' + rand.IntN(26))
	}
	return string(b)
}

// freeBeds returns two available beds in one ward (the test DB is shared across runs).
func freeBeds(t *testing.T, svc *ipd.Service, ctx context.Context) (string, string) {
	ws, err := svc.Board(ctx)
	if err != nil {
		t.Fatal(err)
	}
	for _, w := range ws {
		var free []string
		for _, b := range w.Beds {
			if b.Status == ipd.BedAvailable {
				free = append(free, b.ID)
			}
		}
		if len(free) >= 2 {
			return free[0], free[1]
		}
	}
	t.Skip("no two free beds left in the test branch; reset bed statuses")
	return "", ""
}

func TestInpatientStay(t *testing.T) {
	pool := dbtest.Pool(t)
	pr := dbtest.TenantA
	pr.Permissions = append(pr.Permissions, tenant.PermEncounterWrite, tenant.PermEncounterRead)
	doctor := dbtest.AsStaff(t, pool, pr, "doctor-1")
	nurse := dbtest.AsStaff(t, pool, pr, "nurse-1")
	cashier := dbtest.AsStaff(t, pool, pr, "billing-1")
	now := time.Now
	svc := &ipd.Service{Pool: pool, Now: now, Loc: time.UTC}
	pats := patient.NewService(patient.PostgresUoW{Pool: pool}, now)
	encs := encounter.NewService(encounter.PostgresUoW{Pool: pool}, now)
	bills := &billing.Service{Pool: pool, Provider: billing.Sandbox{}}
	relay := &outbox.Relay{Pool: pool, Consumers: []outbox.Consumer{
		outbox.On(encounter.EventOrderPlaced, "billing.charge", billing.HandleOrderPlaced),
		outbox.On(encounter.EventOrderPlaced, "ipd.mar", svc.HandleOrderPlaced),
		outbox.On(ipd.EventBedNight, "billing.bed_night", billing.HandleBedNight),
		outbox.On(encounter.EventClosed, "queue.token_done", queue.HandleEncounterClosed),
		outbox.On(encounter.EventClosed, "claims.open", claims.HandleEncounterClosed),
	}}

	p, err := pats.Register(doctor, patient.Registration{GivenName: name(), FamilyName: name(), Sex: patient.SexMale,
		BirthDate: patient.BirthDate{Date: time.Date(1970, 6, 1, 0, 0, 0, 0, time.UTC)},
		Phone:     patient.Phone(fmt.Sprintf("+23355%07d", rand.IntN(1e7)))}, false) // cash patient
	if err != nil {
		t.Fatal(err)
	}
	bedA, bedB := freeBeds(t, svc, doctor)

	admissionID, encID, err := svc.Admit(doctor, ipd.AdmitCmd{PatientID: string(p.ID), BedID: bedA, Reason: "Severe malaria"})
	if err != nil {
		t.Fatal(err)
	}
	if _, _, err := svc.Admit(doctor, ipd.AdmitCmd{PatientID: string(p.ID), BedID: bedB, Reason: "dup"}); !errors.Is(err, ipd.ErrState) {
		t.Fatalf("second active admission must fail: %v", err)
	}
	if err := svc.SetBedStatus(nurse, bedA, ipd.BedAvailable); !errors.Is(err, ipd.ErrState) {
		t.Fatalf("an occupied bed cannot be marked available: %v", err)
	}

	// Inpatient prescription needs a frequency; tds x 2 days → 6 MAR doses.
	items, _ := encs.Catalog(doctor, "drug", "")
	al := items[slices.IndexFunc(items, func(c encounter.CatalogItem) bool { return c.Code == "DRG-AL" })].ID
	if _, err := encs.PlaceOrder(doctor, encounter.ID(encID), encounter.OrderCmd{ItemID: al, Quantity: 24}); !errors.Is(err, encounter.ErrInvalid) {
		t.Fatalf("IPD drug without frequency must fail: %v", err)
	}
	if _, err := encs.PlaceOrder(doctor, encounter.ID(encID), encounter.OrderCmd{ItemID: al, Quantity: 24,
		Frequency: "tds", DurationDays: 2, Instructions: "4 tabs"}); err != nil {
		t.Fatal(err)
	}
	if err := relay.Drain(doctor); err != nil {
		t.Fatal(err)
	}
	var scheduled int
	if err := pool.QueryRow(context.Background(), `select count(*) from mar_doses where admission_id = $1`, admissionID).
		Scan(&scheduled); err != nil || scheduled != 6 {
		t.Fatalf("tds x 2 days must schedule 6 doses, got %d (%v)", scheduled, err)
	}
	chart, err := svc.Chart(nurse, admissionID) // shows the ±24h window
	if err != nil || len(chart.Doses) == 0 {
		t.Fatalf("chart doses %d %v", len(chart.Doses), err)
	}
	if err := svc.RecordDose(nurse, chart.Doses[0].ID, "held", ""); !errors.Is(err, ipd.ErrInvalid) {
		t.Fatal("holding a dose needs a reason")
	}
	// Doses in the window may be hours ahead: holding is always allowed, giving only near the due time.
	if err := svc.RecordDose(nurse, chart.Doses[0].ID, "held", "Vomiting, review"); err != nil {
		t.Fatal(err)
	}
	if err := svc.RecordDose(nurse, chart.Doses[0].ID, "given", ""); !errors.Is(err, ipd.ErrState) {
		t.Fatal("a dose cannot be recorded twice")
	}
	last := chart.Doses[len(chart.Doses)-1]
	if last.DueAt.After(time.Now().Add(time.Hour)) {
		if err := svc.RecordDose(nurse, last.ID, "given", ""); !errors.Is(err, ipd.ErrState) {
			t.Fatalf("giving a dose hours early must be refused: %v", err)
		}
	}
	round, err := svc.Round(nurse)
	if err != nil {
		t.Fatalf("ward round: %v", err)
	}
	if !slices.ContainsFunc(round, func(r ipd.RoundRow) bool { return r.AdmissionID == admissionID }) {
		t.Fatal("admitted patient missing from the ward round")
	}

	// Transfer: old bed → cleaning.
	if err := svc.Transfer(doctor, admissionID, bedB); err != nil {
		t.Fatal(err)
	}
	ws, _ := svc.Board(nurse)
	status := map[string]ipd.BedStatus{}
	for _, w := range ws {
		for _, b := range w.Beds {
			status[b.ID] = b.Status
		}
	}
	if status[bedA] != ipd.BedCleaning || status[bedB] != ipd.BedOccupied {
		t.Fatalf("after transfer: A=%s B=%s", status[bedA], status[bedB])
	}
	if err := svc.SetBedStatus(nurse, bedA, ipd.BedAvailable); err != nil {
		t.Fatal(err)
	}

	// Two nights: backdate the admission, accrue twice (idempotent).
	if _, err := pool.Exec(context.Background(), `update admissions set admitted_at = now() - interval '2 days' where id = $1`, admissionID); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.AccrueAll(context.Background()); err != nil {
		t.Fatal(err)
	}
	if n, _ := svc.AccrueAll(context.Background()); n != 0 {
		t.Fatalf("second accrual added %d nights", n)
	}
	if err := relay.Drain(doctor); err != nil {
		t.Fatal(err)
	}
	bill, err := bills.Bill(cashier, encID)
	if err != nil {
		t.Fatal(err)
	}
	nights := 0
	for _, c := range bill.Charges {
		if len(c.Description) > 12 && c.Description[len(c.Description)-19:len(c.Description)-11] == "night of" {
			nights++
		}
	}
	if nights != 2 {
		t.Fatalf("want 2 bed-night charges, got %d in %+v", nights, bill.Charges)
	}

	// Discharge: checklist blocks until diagnosis, summary, take-home, bill.
	v, err := svc.StartDischarge(doctor, admissionID)
	if err != nil {
		t.Fatal(err)
	}
	if len(v.Checklist.Missing()) != 4 || v.Summary["reason"] != "Severe malaria" {
		t.Fatalf("checklist %v summary %v", v.Checklist.Missing(), v.Summary)
	}
	var ie *ipd.IncompleteError
	if _, err := svc.Complete(nurse, admissionID); !errors.As(err, &ie) {
		t.Fatalf("incomplete discharge must be blocked: %v", err)
	}
	if err := encs.AddDiagnosis(doctor, encounter.ID(encID), "B50.9", true); err != nil {
		t.Fatal(err)
	}
	if err := svc.SignSummary(doctor, admissionID, map[string]string{"diagnoses": "B50.9 Severe malaria",
		"followUp": "OPD in 1 week", "dischargeMedication": "Complete AL course"}); err != nil {
		t.Fatal(err)
	}
	if err := svc.TakeHomeDone(nurse, admissionID); err != nil {
		t.Fatal(err)
	}
	if _, err := svc.Complete(nurse, admissionID); !errors.As(err, &ie) || len(ie.Missing) != 1 {
		t.Fatalf("unpaid bill must block: %v", err)
	}
	bill, _ = bills.Bill(cashier, encID)
	if _, _, err := bills.Pay(cashier, billing.PayCmd{EncounterID: encID, Amount: bill.Balance(), Method: billing.MethodCash}); err != nil {
		t.Fatal(err)
	}
	mins, err := svc.Complete(nurse, admissionID)
	if err != nil {
		t.Fatal(err)
	}
	if mins < 0 || mins > 5 {
		t.Errorf("discharge took %d min in a test", mins)
	}
	ws, _ = svc.Board(nurse)
	for _, w := range ws {
		for _, b := range w.Beds {
			if b.ID == bedB && b.Status != ipd.BedCleaning {
				t.Errorf("bed after discharge = %s, want cleaning", b.Status)
			}
		}
	}
	sum, _ := encs.Summary(doctor, encounter.ID(encID))
	if sum.Encounter.Status != encounter.StatusClosed {
		t.Error("IPD encounter must be closed at discharge")
	}
	_ = svc.SetBedStatus(nurse, bedB, ipd.BedAvailable) // leave the test branch tidy
}
