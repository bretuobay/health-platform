package billing_test

import (
	"errors"
	"fmt"
	"math/rand/v2"
	"testing"
	"time"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/billing"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/encounter"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/patient"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/dbtest"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/outbox"
)

func name() string {
	b := make([]byte, 9)
	for i := range b {
		b[i] = byte('a' + rand.IntN(26))
	}
	return string(b)
}

// The PRD's revenue-leakage promise, end to end on real Postgres:
// open encounter → consultation auto-charged → orders → charges at the right
// tariff → allergy block → payment → zero balance.
func TestOrderToChargeToPayment(t *testing.T) {
	pool := dbtest.Pool(t)
	ctx := dbtest.As(t, pool, dbtest.TenantA)
	now := time.Now
	pats := patient.NewService(patient.PostgresUoW{Pool: pool}, now)
	encs := encounter.NewService(encounter.PostgresUoW{Pool: pool}, now)
	bills := &billing.Service{Pool: pool, Provider: billing.Sandbox{}}
	relay := &outbox.Relay{Pool: pool, Consumers: []outbox.Consumer{
		outbox.On(encounter.EventOrderPlaced, "billing.charge", billing.HandleOrderPlaced)}}

	n := rand.IntN(9_000_000) + 1_000_000
	p, err := pats.Register(ctx, patient.Registration{GivenName: name(), FamilyName: name(), Sex: patient.SexMale,
		BirthDate: patient.BirthDate{Date: time.Date(1980, 5, 5, 0, 0, 0, 0, time.UTC)},
		Phone:     patient.Phone(fmt.Sprintf("+23355%07d", n)), NHIS: patient.NHISNumber(fmt.Sprintf("9%07d", n))}, false)
	if err != nil {
		t.Fatal(err)
	}
	if err := pats.AddAllergy(ctx, p.ID, patient.Allergy{Substance: "Amoxicillin"}); err != nil {
		t.Fatal(err)
	}
	enc, err := encs.Open(ctx, encounter.OpenCmd{PatientID: string(p.ID)})
	if err != nil {
		t.Fatal(err)
	}
	if enc.Payer != encounter.PayerNHIS {
		t.Fatalf("patient with NHIS number should be an NHIS encounter, got %s", enc.Payer)
	}

	items, err := encs.Catalog(ctx, "", "")
	if err != nil {
		t.Fatal(err)
	}
	byCode := map[string]string{}
	for _, it := range items {
		byCode[it.Code] = it.ID
	}
	if _, err := encs.PlaceOrder(ctx, enc.ID, encounter.OrderCmd{ItemID: byCode["LAB-WIDAL"]}); err != nil {
		t.Fatal(err)
	}
	if _, err := encs.PlaceOrder(ctx, enc.ID, encounter.OrderCmd{ItemID: byCode["DRG-PCM"], Quantity: 18,
		Instructions: "2 tabs tds x 3 days"}); err != nil {
		t.Fatal(err)
	}
	if _, err := encs.PlaceOrder(ctx, enc.ID, encounter.OrderCmd{ItemID: byCode["DRG-AMX"], Quantity: 15}); err == nil {
		t.Fatal("amoxicillin must be blocked by the recorded allergy")
	} else if _, ok := encounter.IsAllergy(err); !ok {
		t.Fatalf("want allergy error, got %v", err)
	}

	if err := relay.Drain(ctx); err != nil {
		t.Fatal(err)
	}
	if err := relay.Drain(ctx); err != nil { // redelivery must be a no-op
		t.Fatal(err)
	}
	bill, err := bills.Bill(ctx, string(enc.ID))
	if err != nil {
		t.Fatal(err)
	}
	if len(bill.Charges) != 3 {
		t.Fatalf("want 3 charges (consult, widal, paracetamol), got %+v", bill.Charges)
	}
	// Consult GH₵45 NHIS + paracetamol 18×10p NHIS; Widal is not NHIS-covered → GH₵40 cash.
	if bill.NHISTotal() != 4500+180 || bill.PatientTotal() != 4000 {
		t.Fatalf("nhis %s patient %s", bill.NHISTotal(), bill.PatientTotal())
	}

	if _, _, err := bills.Pay(ctx, billing.PayCmd{EncounterID: string(enc.ID), Amount: 5000, Method: billing.MethodCash}); !errors.Is(err, billing.ErrInvalid) {
		t.Fatalf("overpayment must fail, got %v", err)
	}
	pm, _, err := bills.Pay(ctx, billing.PayCmd{EncounterID: string(enc.ID), Amount: 4000, Method: billing.MethodMoMo,
		Phone: string(p.Phone), Network: "mtn"})
	if err != nil || pm.Status != billing.PaymentSucceeded {
		t.Fatalf("sandbox momo: %+v %v", pm, err)
	}
	bill, _ = bills.Bill(ctx, string(enc.ID))
	if bill.Balance() != 0 {
		t.Fatalf("balance %s, want 0", bill.Balance())
	}

	// Tenant B cannot see the bill.
	if _, err := bills.Bill(dbtest.As(t, pool, dbtest.TenantB), string(enc.ID)); !errors.Is(err, billing.ErrNotFound) {
		t.Fatalf("tenant B bill read: %v", err)
	}
}
