package portal_test

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"math/rand/v2"
	"net/http"
	"net/http/httptest"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/go-chi/chi/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/access"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/billing"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/encounter"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/lab"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/patient"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/dbtest"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/outbox"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/portal"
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

func TestPatientPortal(t *testing.T) {
	pool := dbtest.Pool(t)
	pr := dbtest.TenantA
	pr.Permissions = append(pr.Permissions, tenant.PermEncounterWrite, tenant.PermEncounterRead)
	desk := dbtest.AsStaff(t, pool, pr, "front-desk-1")
	doctor := dbtest.AsStaff(t, pool, pr, "doctor-1")
	lab1, lab2 := dbtest.AsStaff(t, pool, pr, "lab-1"), dbtest.AsStaff(t, pool, pr, "lab-2")
	now := time.Now
	pats := patient.NewService(patient.PostgresUoW{Pool: pool}, now)
	encs := encounter.NewService(encounter.PostgresUoW{Pool: pool}, now)
	labs := &lab.Service{Pool: pool, Now: now}
	q := queue.NewService(queue.PostgresUoW{Pool: pool}, now, time.UTC)
	bills := &billing.Service{Pool: pool, Provider: billing.Sandbox{}}
	relay := &outbox.Relay{Pool: pool, Consumers: []outbox.Consumer{
		outbox.On(encounter.EventOrderPlaced, "billing.charge", billing.HandleOrderPlaced)}}

	// A mother and child share one phone: two profiles for one login.
	phone := fmt.Sprintf("+23324%07d", rand.IntN(1e7))
	reg := func(given string, dob time.Time) patient.Patient {
		p, err := pats.Register(desk, patient.Registration{GivenName: given, FamilyName: name(), Sex: patient.SexFemale,
			BirthDate: patient.BirthDate{Date: dob}, Phone: patient.Phone(phone)}, true)
		if err != nil {
			t.Fatal(err)
		}
		return p
	}
	mother, child := reg(name(), time.Date(1990, 1, 1, 0, 0, 0, 0, time.UTC)), reg(name(), time.Date(2022, 5, 5, 0, 0, 0, 0, time.UTC))

	tok, _ := q.Issue(desk, queue.IssueCmd{PatientID: string(child.ID), PatientName: "C.", ServicePoint: "PAEDS"})
	enc, _ := encs.Open(doctor, encounter.OpenCmd{PatientID: string(child.ID), TokenID: string(tok.ID)})
	items, _ := encs.Catalog(doctor, "lab", "")
	rdt := items[slices.IndexFunc(items, func(c encounter.CatalogItem) bool { return c.Code == "LAB-MRDT" })]
	o, _ := encs.PlaceOrder(doctor, enc.ID, encounter.OrderCmd{ItemID: rdt.ID})
	if err := relay.Drain(doctor); err != nil {
		t.Fatal(err)
	}
	_, _ = labs.Collect(lab1, o.ID, "blood")
	rep, _ := labs.Report(lab1, o.ID)
	if _, err := labs.Enter(lab1, o.ID, map[string]string{rep.Lines[0].Analyte.ID: "positive"}); err != nil {
		t.Fatal(err)
	}

	r := chi.NewRouter()
	r.Route("/portal/v1", func(r chi.Router) {
		r.Use(portal.Middleware(staff.DevVerifier{}, pool))
		r.Route("/", portal.Routes(&portal.Service{Pool: pool, Billing: bills, Queue: q, Access: &access.Service{Pool: pool, Now: time.Now}}))
	})
	srv := httptest.NewServer(r)
	defer srv.Close()
	call := func(as, method, path, body string) (int, map[string]any) {
		req, _ := http.NewRequestWithContext(context.Background(), method, srv.URL+"/portal/v1"+path, strings.NewReader(body))
		req.Header.Set("Authorization", "Bearer dev:patient:"+as)
		req.Header.Set("X-Nkwa-Tenant", string(dbtest.TenantA.TenantID))
		req.Header.Set("Content-Type", "application/json")
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer res.Body.Close()
		b, _ := io.ReadAll(res.Body)
		var m map[string]any
		_ = json.Unmarshal(b, &m)
		return res.StatusCode, m
	}

	code, body := call(phone, "GET", "/profiles", "")
	if code != 200 || len(body["profiles"].([]any)) != 2 {
		t.Fatalf("family profiles: %d %v", code, body)
	}
	stranger := fmt.Sprintf("+23320%07d", rand.IntN(1e7))
	if code, _ := call(stranger, "GET", "/profiles/"+string(child.ID)+"/visits", ""); code != 403 {
		t.Fatalf("another phone must not read the child's record: %d", code)
	}
	if _, b := call(phone, "GET", "/profiles/"+string(child.ID)+"/results", ""); len(b["results"].([]any)) != 0 {
		t.Fatal("unverified results must not be shown to patients")
	}
	if err := labs.Verify(lab2, o.ID); err != nil {
		t.Fatal(err)
	}
	if _, b := call(phone, "GET", "/profiles/"+string(child.ID)+"/results", ""); len(b["results"].([]any)) != 1 {
		t.Fatalf("verified result should appear: %v", b)
	}
	_, qb := call(phone, "GET", "/profiles/"+string(child.ID)+"/queue", "")
	if qb["active"] != true || qb["number"] != tok.Number {
		t.Fatalf("queue: %v", qb)
	}
	_, bb := call(phone, "GET", "/profiles/"+string(child.ID)+"/bills", "")
	bl := bb["bills"].([]any)[0].(map[string]any)
	bal := int(bl["balancePesewas"].(float64))
	if bal <= 0 {
		t.Fatalf("cash child visit should owe something: %v", bl)
	}
	code, pay := call(phone, "POST", fmt.Sprintf("/profiles/%s/bills/%s/pay", child.ID, enc.ID),
		fmt.Sprintf(`{"amountPesewas":%d,"phone":"%s","network":"mtn"}`, bal, phone))
	if code != 200 || pay["status"] != "succeeded" {
		t.Fatalf("pay: %d %v", code, pay)
	}
	if code, _ := call(phone, "POST", fmt.Sprintf("/profiles/%s/bills/%s/pay", mother.ID, enc.ID), `{"amountPesewas":100}`); code != 403 {
		t.Fatalf("paying another profile's encounter via the wrong profile must be refused: %d", code)
	}
	var actor string
	if err := pool.QueryRow(context.Background(), `select actor from audit_events where subject_id = $1 and resource = 'portal.results'
		order by id desc limit 1`, child.ID).Scan(&actor); err != nil || actor != "patient:"+phone {
		t.Fatalf("patient access must be audited with the patient as actor: %q %v", actor, err)
	}
}
