package billing

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"time"
)

// Hubtel Receive Money (MoMo). Second provider behind the same port.
// Docs: https://developers.hubtel.com/docs/business/api_documentation/payment_apis/receive_money
// NOTE: written against the documented API; not yet exercised with live credentials.
type Hubtel struct {
	APIID, APIKey string // basic auth
	POSSalesID    string // merchant account number
	CallbackURL   string // public URL of POST /webhooks/hubtel
	BaseURL       string // https://rmp.hubtel.com
	HTTP          *http.Client
}

func (h *Hubtel) Name() string { return "hubtel" }

var hubtelChannels = map[string]string{"mtn": "mtn-gh", "telecel": "vodafone-gh", "airteltigo": "tigo-gh"}

func (h *Hubtel) Initiate(ctx context.Context, r ChargeRequest) (ChargeResult, error) {
	if r.Method != MethodMoMo {
		return ChargeResult{}, fmt.Errorf("%w: hubtel adapter supports momo only", ErrInvalid)
	}
	ch, ok := hubtelChannels[r.Network]
	if !ok {
		return ChargeResult{}, fmt.Errorf("%w: unknown MoMo network %q", ErrInvalid, r.Network)
	}
	msisdn := r.Phone
	if len(msisdn) > 0 && msisdn[0] == '+' {
		msisdn = msisdn[1:] // Hubtel expects 233XXXXXXXXX
	}
	body, _ := json.Marshal(map[string]any{
		"CustomerMsisdn": msisdn, "Channel": ch, "Amount": float64(r.Amount) / 100, // Hubtel takes GHS decimals
		"PrimaryCallbackUrl": h.CallbackURL, "Description": "Hospital bill", "ClientReference": r.Reference,
	})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost,
		fmt.Sprintf("%s/merchantaccount/merchants/%s/receive/mobilemoney", h.BaseURL, h.POSSalesID), bytes.NewReader(body))
	if err != nil {
		return ChargeResult{}, err
	}
	req.SetBasicAuth(h.APIID, h.APIKey)
	req.Header.Set("Content-Type", "application/json")
	client := h.HTTP
	if client == nil {
		client = &http.Client{Timeout: 20 * time.Second}
	}
	res, err := client.Do(req)
	if err != nil {
		return ChargeResult{}, fmt.Errorf("hubtel: %w", err)
	}
	defer res.Body.Close()
	var out struct {
		ResponseCode string `json:"ResponseCode"`
		Message      string `json:"Message"`
	}
	if err := json.NewDecoder(res.Body).Decode(&out); err != nil {
		return ChargeResult{}, fmt.Errorf("hubtel: decode: %w", err)
	}
	switch out.ResponseCode {
	case "0000":
		return ChargeResult{Status: PaymentSucceeded}, nil
	case "0001": // accepted, awaiting customer approval → callback
		return ChargeResult{Status: PaymentPending, Message: "Approve the payment prompt on your phone"}, nil
	default:
		return ChargeResult{Status: PaymentFailed, Message: out.Message}, nil
	}
}
