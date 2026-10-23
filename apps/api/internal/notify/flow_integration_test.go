package notify_test

import (
	"context"
	"errors"
	"fmt"
	"math/rand/v2"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/billing"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/encounter"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/notify"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/patient"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/dbtest"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/outbox"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/queue"
)

type recorder struct {
	mu   sync.Mutex
	sent map[string][]string // phone → bodies
}

func (r *recorder) Name() string { return "test" }
func (r *recorder) Send(_ context.Context, to, body string) (string, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.sent[to] = append(r.sent[to], body)
	return "ref", nil
}

func name() string {
	b := make([]byte, 9)
	for i := range b {
		b[i] = byte('a' + rand.IntN(26))
	}
	return string(b)
}

func TestVisitLifecycleEvents(t *testing.T) {
	pool := dbtest.Pool(t)
	ctx := dbtest.As(t, pool, dbtest.TenantA)
	rec := &recorder{sent: map[string][]string{}}
	n := &notify.Notifier{Sender: rec}
	// Test-only consumer names for SMS: the recorder must not race the
	// production-named consumers other test packages run in parallel.
	relay := &outbox.Relay{Pool: pool, Consumers: []outbox.Consumer{
		outbox.On(encounter.EventOrderPlaced, "billing.charge", billing.HandleOrderPlaced),
		outbox.On(encounter.EventClosed, "queue.token_done", queue.HandleEncounterClosed),
		outbox.On(queue.EventTokenIssued, "test.notify.token_issued", n.TokenIssued),
		outbox.On(queue.EventTokenCalled, "test.notify.token_called", n.TokenCalled),
		outbox.On(billing.EventPaymentSucceeded, "test.notify.receipt", n.PaymentSucceeded),
	}}
	pats := patient.NewService(patient.PostgresUoW{Pool: pool}, time.Now)
	q := queue.NewService(queue.PostgresUoW{Pool: pool}, time.Now, time.UTC)
	encs := encounter.NewService(encounter.PostgresUoW{Pool: pool}, time.Now)
	bills := &billing.Service{Pool: pool, Provider: billing.Sandbox{}}

	// Offline replay: the same client ID twice yields one patient.
	clientID := patient.ID(fmt.Sprintf("0192f000-0000-7000-8000-%012d", rand.IntN(1e12)))
	phone := patient.Phone(fmt.Sprintf("+23320%07d", rand.IntN(1e7)))
	reg := patient.Registration{ClientID: clientID, GivenName: name(), FamilyName: name(), Sex: patient.SexFemale,
		BirthDate: patient.BirthDate{Date: time.Date(1995, 1, 1, 0, 0, 0, 0, time.UTC)}, Phone: phone}
	p, err := pats.Register(ctx, reg, false)
	if err != nil {
		t.Fatal(err)
	}
	if p2, err := pats.Register(ctx, reg, false); err != nil || p2.ID != p.ID || p.ID != clientID {
		t.Fatalf("replay: %v %v (ids %s %s, client %s)", p2.ID, err, p.ID, p2.ID, clientID)
	}

	tok, err := q.Issue(ctx, queue.IssueCmd{PatientID: string(p.ID), PatientName: "Test", ServicePoint: "OPD-GEN"})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := q.Transition(ctx, tok.ID, queue.StatusCalled, "Room 7"); err != nil {
		t.Fatal(err)
	}
	if _, err := q.Transition(ctx, tok.ID, queue.StatusInConsult, ""); err != nil {
		t.Fatal(err)
	}
	enc, err := encs.Open(ctx, encounter.OpenCmd{PatientID: string(p.ID), TokenID: string(tok.ID)})
	if err != nil {
		t.Fatal(err)
	}
	if err := encs.Close(ctx, enc.ID); !errors.Is(err, encounter.ErrInvalid) {
		t.Fatalf("close without diagnosis must fail: %v", err)
	}
	if err := encs.AddDiagnosis(ctx, enc.ID, "B54", true); err != nil {
		t.Fatal(err)
	}
	if err := encs.Close(ctx, enc.ID); err != nil {
		t.Fatal(err)
	}
	if err := relay.Drain(ctx); err != nil {
		t.Fatal(err)
	}

	var status string
	dbtest.Eventually(t, 10*time.Second, func() bool {
		_ = relay.Drain(ctx)
		_ = pool.InTx(ctx, func(tx pgx.Tx) error {
			return tx.QueryRow(context.Background(), `select status from queue_tokens where id = $1`, tok.ID).Scan(&status)
		})
		return status == "done"
	})
	if status != "done" {
		t.Fatalf("token status after close = %q (%v), want done", status, err)
	}

	if _, _, err := bills.Pay(ctx, billing.PayCmd{EncounterID: string(enc.ID), Amount: 8000, Method: billing.MethodCash}); err != nil {
		t.Fatal(err)
	}
	if err := relay.Drain(ctx); err != nil {
		t.Fatal(err)
	}
	if err := relay.Drain(ctx); err != nil { // idempotent
		t.Fatal(err)
	}

	dbtest.Eventually(t, 10*time.Second, func() bool {
		_ = relay.Drain(ctx)
		rec.mu.Lock()
		defer rec.mu.Unlock()
		return len(rec.sent[string(phone)]) >= 3
	})
	got := rec.sent[string(phone)]
	if len(got) != 3 {
		t.Fatalf("want 3 SMS (issued, called, receipt), got %d: %q", len(got), got)
	}
	for i, want := range []string{"Your number is " + tok.Number, "Please go to Room 7", "Payment of GHS 80.00 received (cash)"} {
		if !contains(got[i], want) {
			t.Errorf("sms %d = %q, want it to contain %q", i, got[i], want)
		}
	}
}

func contains(s, sub string) bool { return strings.Contains(s, sub) }
