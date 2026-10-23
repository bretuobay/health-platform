package claims_test

import (
	"errors"
	"fmt"
	"math/rand/v2"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/billing"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/claims"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/encounter"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/lab"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/patient"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/pharmacy"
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

// Phase 2 end to end: interaction block → lab collect/enter/critical/four-eyes
// verify → results on the encounter → FEFO dispense → NHIS claim with issues.
func TestPhase2Flow(t *testing.T) {
	pool := dbtest.Pool(t)
	all := append(dbtest.TenantA.Permissions, tenant.PermEncounterWrite, tenant.PermEncounterRead)
	pr := dbtest.TenantA
	pr.Permissions = all
	doctor := dbtest.AsStaff(t, pool, pr, "doctor-1")
	lab1 := dbtest.AsStaff(t, pool, pr, "lab-1")
	lab2 := dbtest.AsStaff(t, pool, pr, "lab-2")
	pharmacist := dbtest.AsStaff(t, pool, pr, "pharmacist-1")
	now := time.Now

	pats := patient.NewService(patient.PostgresUoW{Pool: pool}, now)
	encs := encounter.NewService(encounter.PostgresUoW{Pool: pool}, now)
	labs := &lab.Service{Pool: pool, Now: now}
	pharm := &pharmacy.Service{Pool: pool, Now: now}
	cs := &claims.Service{Pool: pool}
	relay := &outbox.Relay{Pool: pool, Consumers: []outbox.Consumer{
		outbox.On(encounter.EventOrderPlaced, "billing.charge", billing.HandleOrderPlaced),
		outbox.On(encounter.EventClosed, "queue.token_done", queue.HandleEncounterClosed),
		outbox.On(encounter.EventClosed, "claims.open", claims.HandleEncounterClosed),
	}}

	n := rand.IntN(9_000_000) + 1_000_000
	p, err := pats.Register(doctor, patient.Registration{GivenName: name(), FamilyName: name(), Sex: patient.SexFemale,
		BirthDate: patient.BirthDate{Date: time.Date(1990, 2, 2, 0, 0, 0, 0, time.UTC)},
		Phone:     patient.Phone(fmt.Sprintf("+23324%07d", n)), NHIS: patient.NHISNumber(fmt.Sprintf("7%07d", n))}, false)
	if err != nil {
		t.Fatal(err)
	}
	enc, err := encs.Open(doctor, encounter.OpenCmd{PatientID: string(p.ID)})
	if err != nil {
		t.Fatal(err)
	}
	items, _ := encs.Catalog(doctor, "", "")
	id := func(code string) string {
		i := slices.IndexFunc(items, func(c encounter.CatalogItem) bool { return c.Code == code })
		return items[i].ID
	}
	fbc, err := encs.PlaceOrder(doctor, enc.ID, encounter.OrderCmd{ItemID: id("LAB-FBC")})
	if err != nil {
		t.Fatal(err)
	}
	al, err := encs.PlaceOrder(doctor, enc.ID, encounter.OrderCmd{ItemID: id("DRG-AL"), Quantity: 24, Instructions: "4 tabs bd x 3 days"})
	if err != nil {
		t.Fatal(err)
	}
	// Ciprofloxacin + artemether: interaction must block until acknowledged.
	if _, err := encs.PlaceOrder(doctor, enc.ID, encounter.OrderCmd{ItemID: id("DRG-CIP"), Quantity: 10}); err == nil {
		t.Fatal("cipro with artemether must raise an interaction")
	} else if _, ok := encounter.IsInteraction(err); !ok {
		t.Fatalf("want interaction error, got %v", err)
	}
	if _, err := encs.PlaceOrder(doctor, enc.ID, encounter.OrderCmd{ItemID: id("DRG-CIP"), Quantity: 10,
		InteractionOverride: "UTI needs cover; ECG normal"}); err != nil {
		t.Fatal(err)
	}

	// Lab: enter before collect fails; collect; critical Hb; self-verify blocked.
	if _, err := labs.Enter(lab1, fbc.ID, map[string]string{}); !errors.Is(err, lab.ErrState) {
		t.Fatalf("enter before collection: %v", err)
	}
	acc, err := labs.Collect(lab1, fbc.ID, "blood")
	if err != nil || !strings.HasPrefix(acc, "L") {
		t.Fatalf("collect: %q %v", acc, err)
	}
	rep, err := labs.Report(lab1, fbc.ID)
	if err != nil || len(rep.Lines) != 3 {
		t.Fatalf("report: %+v %v", rep, err)
	}
	vals := map[string]string{}
	for _, l := range rep.Lines {
		vals[l.Analyte.ID] = map[string]string{"Haemoglobin": "5.8", "White cell count": "14.2", "Platelets": "210"}[l.Analyte.Name]
	}
	lines, err := labs.Enter(lab1, fbc.ID, vals)
	if err != nil {
		t.Fatal(err)
	}
	flags := map[string]lab.Flag{}
	for _, l := range lines {
		flags[l.Analyte.Name] = l.Value.Flag
	}
	if flags["Haemoglobin"] != lab.FlagCriticalLow || flags["White cell count"] != lab.FlagHigh || flags["Platelets"] != lab.FlagNormal {
		t.Fatalf("flags %v", flags)
	}
	if err := labs.Verify(lab1, fbc.ID); !errors.Is(err, lab.ErrInvalid) {
		t.Fatalf("self-verification must be blocked: %v", err)
	}
	if err := labs.Verify(lab2, fbc.ID); err != nil {
		t.Fatal(err)
	}
	sum, err := encs.Summary(doctor, enc.ID)
	if err != nil {
		t.Fatal(err)
	}
	var fbcResults []encounter.ResultView
	for _, o := range sum.Orders {
		if o.ID == fbc.ID {
			fbcResults = o.Results
		}
	}
	if len(fbcResults) != 3 || fbcResults[0].Flag != "critical_low" {
		t.Fatalf("verified results on encounter: %+v", fbcResults)
	}

	// Pharmacy: FEFO picks the nearest non-expired batch. Stock is shared across
	// test runs, so assert on the rule, not on fixed batch numbers.
	before, _ := pharm.Stock(pharmacist)
	alloc, err := pharm.Dispense(pharmacist, al.ID)
	if err != nil {
		t.Fatal(err)
	}
	if alloc[0].BatchNo == "AL-2311" {
		t.Fatal("dispensed from the expired batch")
	}
	if _, err := pharm.Dispense(pharmacist, al.ID); !errors.Is(err, pharmacy.ErrState) {
		t.Fatalf("double dispense: %v", err)
	}
	after, _ := pharm.Stock(pharmacist)
	usable := func(ss []pharmacy.StockItem) int {
		for _, s := range ss {
			if s.Code == "DRG-AL" {
				return s.Status.Usable
			}
		}
		return -1
	}
	if usable(before)-usable(after) != 24 {
		t.Fatalf("usable AL went %d → %d, want −24", usable(before), usable(after))
	}

	// Close → claim. Diagnosis present; FBC has no NHIS code → draft with an issue.
	if err := encs.AddDiagnosis(doctor, enc.ID, "D64.9", true); err != nil {
		t.Fatal(err)
	}
	if err := encs.Close(doctor, enc.ID); err != nil {
		t.Fatal(err)
	}
	if err := relay.Drain(doctor); err != nil {
		t.Fatal(err)
	}
	var list []claims.Claim
	i := -1
	if !dbtest.Eventually(t, 10*time.Second, func() bool {
		_ = relay.Drain(doctor)
		list, err = cs.List(doctor, "")
		i = slices.IndexFunc(list, func(c claims.Claim) bool { return c.EncounterID == string(enc.ID) })
		return err == nil && i >= 0
	}) {
		t.Fatalf("no claim for the closed NHIS encounter (err %v)", err)
	}
	c := list[i]
	if c.Status != claims.StatusDraft || !slices.ContainsFunc(c.Issues, func(s string) bool { return strings.Contains(s, "Full blood count") }) {
		t.Fatalf("claim %s issues %v", c.Status, c.Issues)
	}
	// Consultation + FBC + AL + cipro are NHIS lines.
	if len(c.Lines) != 4 {
		t.Fatalf("claim lines %+v", c.Lines)
	}
}
