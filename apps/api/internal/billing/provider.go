package billing

import (
	"bytes"
	"context"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha512"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net/http"
	"time"
)

// Provider is the payments port. Paystack is primary; Hubtel implements the
// same interface later (provider-factory pattern, as in @eco/billing).
type Provider interface {
	Name() string
	// Initiate starts a MoMo/card charge. The result is usually pending: the
	// patient approves on their phone and the webhook settles it.
	Initiate(ctx context.Context, r ChargeRequest) (ChargeResult, error)
}

type ChargeRequest struct {
	Reference string
	Amount    Pesewas
	Method    Method
	Phone     string // E.164, for MoMo
	Network   string // "mtn" | "telecel" | "airteltigo"
	Email     string // Paystack requires one; patients often have none
}

type ChargeResult struct {
	Status  PaymentStatus
	Message string // e.g. "Approve the prompt on your phone"
}

func NewReference() string {
	b := make([]byte, 8)
	_, _ = rand.Read(b)
	return "NKW-" + hex.EncodeToString(b)
}

// ── Paystack ──────────────────────────────────────────────────────────────
// Docs: https://paystack.com/docs/payments/payment-channels/#mobile-money
// NOTE: written against the documented API; not yet exercised with live test keys.

type Paystack struct {
	SecretKey string
	BaseURL   string // https://api.paystack.co
	HTTP      *http.Client
}

func (p *Paystack) Name() string { return "paystack" }

// Paystack's Ghana mobile-money provider codes.
var paystackNetworks = map[string]string{"mtn": "mtn", "telecel": "vod", "airteltigo": "atl"}

func (p *Paystack) Initiate(ctx context.Context, r ChargeRequest) (ChargeResult, error) {
	if r.Method != MethodMoMo {
		return ChargeResult{}, fmt.Errorf("%w: paystack adapter supports momo only for now", ErrInvalid)
	}
	code, ok := paystackNetworks[r.Network]
	if !ok {
		return ChargeResult{}, fmt.Errorf("%w: unknown MoMo network %q", ErrInvalid, r.Network)
	}
	phone := r.Phone
	if len(phone) == 13 && phone[:4] == "+233" {
		phone = "0" + phone[4:] // Paystack expects the local format
	}
	body, _ := json.Marshal(map[string]any{
		"email": r.Email, "amount": int64(r.Amount), "currency": "GHS", "reference": r.Reference,
		"mobile_money": map[string]string{"phone": phone, "provider": code},
	})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, p.BaseURL+"/charge", bytes.NewReader(body))
	if err != nil {
		return ChargeResult{}, err
	}
	req.Header.Set("Authorization", "Bearer "+p.SecretKey)
	req.Header.Set("Content-Type", "application/json")
	client := p.HTTP
	if client == nil {
		client = &http.Client{Timeout: 20 * time.Second}
	}
	res, err := client.Do(req)
	if err != nil {
		return ChargeResult{}, fmt.Errorf("paystack: %w", err)
	}
	defer res.Body.Close()
	var out struct {
		Status  bool   `json:"status"`
		Message string `json:"message"`
		Data    struct {
			Status      string `json:"status"`
			DisplayText string `json:"display_text"`
		} `json:"data"`
	}
	if err := json.NewDecoder(res.Body).Decode(&out); err != nil {
		return ChargeResult{}, fmt.Errorf("paystack: decode: %w", err)
	}
	if !out.Status {
		return ChargeResult{Status: PaymentFailed, Message: out.Message}, nil
	}
	switch out.Data.Status {
	case "success":
		return ChargeResult{Status: PaymentSucceeded}, nil
	case "failed":
		return ChargeResult{Status: PaymentFailed, Message: out.Message}, nil
	default: // pay_offline / send_otp / pending: settles via webhook
		msg := out.Data.DisplayText
		if msg == "" {
			msg = "Approve the payment prompt on your phone"
		}
		return ChargeResult{Status: PaymentPending, Message: msg}, nil
	}
}

// VerifyPaystackSignature checks x-paystack-signature (HMAC-SHA512 of the raw body).
func VerifyPaystackSignature(secret string, body []byte, signature string) bool {
	mac := hmac.New(sha512.New, []byte(secret))
	mac.Write(body)
	return hmac.Equal([]byte(hex.EncodeToString(mac.Sum(nil))), []byte(signature))
}

// ── Sandbox ───────────────────────────────────────────────────────────────

// Sandbox approves every charge instantly. Wired when no provider keys are set.
type Sandbox struct{}

func (Sandbox) Name() string { return "sandbox" }

func (Sandbox) Initiate(_ context.Context, r ChargeRequest) (ChargeResult, error) {
	if r.Method == MethodMoMo && r.Phone == "" {
		return ChargeResult{}, fmt.Errorf("%w: phone required for MoMo", ErrInvalid)
	}
	return ChargeResult{Status: PaymentSucceeded, Message: "Sandbox: approved"}, nil
}
