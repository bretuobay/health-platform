package access_test

import (
	"context"
	"errors"
	"fmt"
	"math/rand/v2"
	"net/http"
	"net/http/httptest"
	"slices"
	"testing"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/jackc/pgx/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/access"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/consent"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/encounter"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/fhir"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/patient"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/auth"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/dbtest"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/queue"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/staff"
)

func name() string {
	b := make([]byte, 9)
	for i := range b {
		b[i] = byte('a' + rand.IntN(26))
	}
	return string(b)
}

func TestNeedToKnowAndBreakGlass(t *testing.T) {
	pool := dbtest.Pool(t)
	gate := &access.Service{Pool: pool, Now: time.Now}
	pr := dbtest.TenantA
	pr.Permissions = append(pr.Permissions, tenant.PermEncounterRead, tenant.PermEncounterWrite)
	desk := dbtest.AsStaff(t, pool, pr, "front-desk-1")
	doctor := dbtest.AsStaff(t, pool, pr, "doctor-1")
	nurse := dbtest.AsStaff(t, pool, pr, "nurse-1")
	admin := dbtest.AsStaff(t, pool, pr, "admin-1")

	pats := patient.NewService(patient.PostgresUoW{Pool: pool}, time.Now)
	encs := encounter.NewService(encounter.PostgresUoW{Pool: pool}, time.Now)
	encs.Gate = gate.Check
	p, err := pats.Register(desk, patient.Registration{GivenName: name(), FamilyName: name(), Sex: patient.SexMale,
		BirthDate: patient.BirthDate{Date: time.Date(1960, 1, 1, 0, 0, 0, 0, time.UTC)},
		Phone:     patient.Phone(fmt.Sprintf("+23357%07d", rand.IntN(1e7)))}, false)
	if err != nil {
		t.Fatal(err)
	}

	// No token, no encounter, never treated: the record is closed to the nurse.
	if _, err := encs.History(nurse, string(p.ID)); !errors.Is(err, access.ErrNeedsBreakGlass) {
		t.Fatalf("no care relationship must require break-the-glass: %v", err)
	}
	if _, err := gate.BreakGlass(nurse, string(p.ID), "need it"); !errors.Is(err, access.ErrInvalid) {
		t.Fatal("a vague reason must be refused")
	}
	if _, err := gate.BreakGlass(nurse, string(p.ID), "Collapsed at the gate, unconscious, no relative present"); err != nil {
		t.Fatal(err)
	}
	if _, err := encs.History(nurse, string(p.ID)); err != nil {
		t.Fatalf("access after break-the-glass: %v", err)
	}

	// A queue token today is a care relationship: the doctor needs no override.
	q := queue.NewService(queue.PostgresUoW{Pool: pool}, time.Now, time.UTC)
	if _, err := q.Issue(desk, queue.IssueCmd{PatientID: string(p.ID), PatientName: "X", ServicePoint: "OPD-GEN"}); err != nil {
		t.Fatal(err)
	}
	if _, err := encs.History(doctor, string(p.ID)); err != nil {
		t.Fatalf("queued patient is in the doctor's care: %v", err)
	}

	// Privacy officer reviews the emergency access.
	pending, err := gate.Pending(admin)
	if err != nil {
		t.Fatal(err)
	}
	i := slices.IndexFunc(pending, func(g access.Grant) bool { return g.MRN == p.MRN })
	if i < 0 {
		t.Fatal("break-the-glass must appear in the review queue")
	}
	if pending[i].ViewsDuringGrant < 1 {
		t.Errorf("review should show what was accessed during the grant: %d views", pending[i].ViewsDuringGrant)
	}
	if err := gate.Review(admin, pending[i].ID, "inappropriate", ""); !errors.Is(err, access.ErrInvalid) {
		t.Fatal("an 'inappropriate' finding needs a note")
	}
	if err := gate.Review(admin, pending[i].ID, "appropriate", "Emergency confirmed by ER log"); err != nil {
		t.Fatal(err)
	}
	if _, err := gate.BreakGlass(admin, string(p.ID), "Testing self review is blocked here"); err != nil {
		t.Fatal(err)
	}
	pending, _ = gate.Pending(admin)
	own := pending[slices.IndexFunc(pending, func(g access.Grant) bool { return g.MRN == p.MRN })]
	if err := gate.Review(admin, own.ID, "appropriate", ""); !errors.Is(err, access.ErrInvalid) {
		t.Fatal("reviewing your own emergency access must be refused")
	}

	// Consent: withdrawn record sharing blocks FHIR export of this patient.
	if err := pool.InTx(admin, func(tx pgx.Tx) error {
		return consent.Record(context.Background(), tx, string(pr.TenantID), string(p.ID), consent.RecordSharing, false, "", "front_desk")
	}); err != nil {
		t.Fatal(err)
	}
	r := chi.NewRouter()
	r.Use(auth.Middleware(staff.DevVerifier{}, staff.Directory{Pool: pool}))
	r.Route("/", (&fhir.Server{Pool: pool, BaseURL: "http://x/fhir"}).Routes())
	srv := httptest.NewServer(r)
	defer srv.Close()
	req, _ := http.NewRequest("GET", srv.URL+"/Patient/"+string(p.ID), nil)
	req.Header.Set("Authorization", "Bearer dev:admin-1")
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	res.Body.Close()
	if res.StatusCode != 403 {
		t.Fatalf("FHIR export after consent withdrawal: %d, want 403", res.StatusCode)
	}

	// Right of access: the patient's access log shows the emergency access in plain words.
	var log []access.AccessEntry
	_ = pool.InTx(admin, func(tx pgx.Tx) error {
		log, err = access.AccessLog(context.Background(), tx, string(p.ID), 50)
		return err
	})
	if !slices.ContainsFunc(log, func(e access.AccessEntry) bool { return e.Emergency && e.What == "Emergency access to your record" }) {
		t.Fatalf("access log %+v", log)
	}
}
