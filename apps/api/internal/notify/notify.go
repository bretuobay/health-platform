// Package notify sends patient SMS in response to domain events (token
// issued/called, payment received). It owns no business rules beyond wording
// and consent; it only listens.
package notify

import (
	"context"
	"encoding/json"
	"fmt"
	"log/slog"
	"net/http"
	"net/url"
	"time"
	"unicode/utf8"

	"github.com/jackc/pgx/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/outbox"
)

// ── Wording (pure, tested) ────────────────────────────────────────────────

var servicePointNames = map[string]string{
	"OPD-GEN": "General OPD", "ANC": "Antenatal", "PAEDS": "Child welfare", "DENTAL": "Dental",
}

func spName(code string) string {
	if n, ok := servicePointNames[code]; ok {
		return n
	}
	return code
}

// One SMS segment is 160 GSM-7 chars; "₵" forces UCS-2 (70), so receipts use "GHS".
const maxSMS = 160

func clip(s string) string {
	if utf8.RuneCountInString(s) <= maxSMS {
		return s
	}
	return string([]rune(s)[:maxSMS-1]) + "…"
}

func TokenIssuedText(hospital, number, servicePoint string, position, etaMin int) string {
	wait := ""
	if position > 1 {
		wait = fmt.Sprintf(" %d ahead of you, about %d min.", position-1, etaMin)
	}
	return clip(fmt.Sprintf("%s: Your number is %s for %s.%s We will text you when it is your turn.",
		hospital, number, spName(servicePoint), wait))
}

func TokenCalledText(hospital, number, room string) string {
	if room == "" {
		room = "the consulting room"
	}
	return clip(fmt.Sprintf("%s: %s, it is your turn. Please go to %s now.", hospital, number, room))
}

func ReceiptText(hospital string, pesewas int64, method, ref string) string {
	m := map[string]string{"cash": "cash", "momo": "MoMo", "card": "card"}[method]
	r := ""
	if ref != "" {
		r = ", ref " + ref
	}
	return clip(fmt.Sprintf("%s: Payment of GHS %d.%02d received (%s%s). Thank you, get well soon.",
		hospital, pesewas/100, pesewas%100, m, r))
}

// ── Port + adapters ───────────────────────────────────────────────────────

type Sender interface {
	Name() string
	Send(ctx context.Context, to, body string) (ref string, err error)
}

// LogSender writes messages to the log. Default when no SMS provider is configured.
type LogSender struct{}

func (LogSender) Name() string { return "log" }

func (LogSender) Send(_ context.Context, to, body string) (string, error) {
	slog.Info("sms (log only)", "to", to, "body", body)
	return "", nil
}

// HubtelSMS uses Hubtel's Quick Send API.
// NOTE: written against the documented API; not yet exercised with live credentials.
type HubtelSMS struct {
	ClientID, ClientSecret, SenderID string // SenderID: ≤ 11 chars, registered with Hubtel
	HTTP                             *http.Client
}

func (h *HubtelSMS) Name() string { return "hubtel" }

func (h *HubtelSMS) Send(ctx context.Context, to, body string) (string, error) {
	q := url.Values{"clientid": {h.ClientID}, "clientsecret": {h.ClientSecret}, "from": {h.SenderID},
		"to": {to}, "content": {body}}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, "https://smsc.hubtel.com/v1/messages/send?"+q.Encode(), nil)
	if err != nil {
		return "", err
	}
	client := h.HTTP
	if client == nil {
		client = &http.Client{Timeout: 15 * time.Second}
	}
	res, err := client.Do(req)
	if err != nil {
		return "", fmt.Errorf("hubtel sms: %w", err)
	}
	defer res.Body.Close()
	var out struct {
		MessageID string `json:"messageId"`
		Status    int    `json:"status"`
	}
	_ = json.NewDecoder(res.Body).Decode(&out)
	if res.StatusCode >= 300 {
		return "", fmt.Errorf("hubtel sms: http %d", res.StatusCode)
	}
	return out.MessageID, nil
}

// ── Handlers (outbox consumers) ──────────────────────────────────────────

type Notifier struct{ Sender Sender }

type recipient struct {
	patientID, phone, hospital string
	optOut                     bool
}

func lookup(ctx context.Context, tx pgx.Tx, patientID string) (recipient, error) {
	r := recipient{patientID: patientID}
	err := tx.QueryRow(ctx, `select p.phone, p.sms_opt_out, t.name from patients p join tenants t on t.id = p.tenant_id
		where p.id = $1`, patientID).Scan(&r.phone, &r.optOut, &r.hospital)
	return r, err
}

// send is idempotent per (event, kind) and honours SMS opt-out. A provider
// failure is recorded, not retried: a late "it is your turn" SMS is worse than none.
func (n *Notifier) send(ctx context.Context, tx pgx.Tx, e outbox.Event, kind string, r recipient, body string) error {
	var exists bool
	if err := tx.QueryRow(ctx, `select exists(select 1 from sms_messages where source_event = $1 and kind = $2)`,
		e.ID, kind).Scan(&exists); err != nil || exists {
		return err
	}
	status, ref, errMsg := "sent", "", ""
	if r.optOut {
		status = "skipped"
	} else if sref, err := n.Sender.Send(ctx, r.phone, body); err != nil {
		status, errMsg = "failed", err.Error()
		slog.Warn("sms failed", "kind", kind, "err", err)
	} else {
		ref = sref
	}
	_, err := tx.Exec(ctx, `insert into sms_messages (tenant_id, patient_id, to_phone, kind, body, source_event, provider,
		provider_ref, status, error) values ($1,$2,$3,$4,$5,$6,$7,nullif($8,''),$9,nullif($10,''))`,
		e.TenantID, r.patientID, r.phone, kind, body, e.ID, n.Sender.Name(), ref, status, errMsg)
	return err
}

type tokenEvent struct {
	PatientID    string `json:"patientId"`
	Number       string `json:"number"`
	ServicePoint string `json:"servicePoint"`
	Room         string `json:"room"`
	Position     int    `json:"position"`
	ETAMinutes   int    `json:"etaMinutes"`
}

func (n *Notifier) TokenIssued(ctx context.Context, tx pgx.Tx, e outbox.Event) error {
	var ev tokenEvent
	if err := json.Unmarshal(e.Payload, &ev); err != nil {
		return err
	}
	r, err := lookup(ctx, tx, ev.PatientID)
	if err != nil {
		return err
	}
	return n.send(ctx, tx, e, "token_issued", r, TokenIssuedText(r.hospital, ev.Number, ev.ServicePoint, ev.Position, ev.ETAMinutes))
}

func (n *Notifier) TokenCalled(ctx context.Context, tx pgx.Tx, e outbox.Event) error {
	var ev tokenEvent
	if err := json.Unmarshal(e.Payload, &ev); err != nil {
		return err
	}
	r, err := lookup(ctx, tx, ev.PatientID)
	if err != nil {
		return err
	}
	return n.send(ctx, tx, e, "token_called", r, TokenCalledText(r.hospital, ev.Number, ev.Room))
}

func (n *Notifier) PaymentSucceeded(ctx context.Context, tx pgx.Tx, e outbox.Event) error {
	var ev struct {
		EncounterID string `json:"encounterId"`
		Amount      int64  `json:"amountPesewas"`
		Method      string `json:"method"`
		Reference   string `json:"reference"`
	}
	if err := json.Unmarshal(e.Payload, &ev); err != nil {
		return err
	}
	var patientID string
	if err := tx.QueryRow(ctx, `select patient_id from encounters where id = $1`, ev.EncounterID).Scan(&patientID); err != nil {
		return err
	}
	r, err := lookup(ctx, tx, patientID)
	if err != nil {
		return err
	}
	return n.send(ctx, tx, e, "payment_receipt", r, ReceiptText(r.hospital, ev.Amount, ev.Method, ev.Reference))
}
