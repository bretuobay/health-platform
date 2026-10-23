package billing

import (
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"net/http"
	"time"

	"github.com/go-chi/chi/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/auth"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/httpx"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

type chargeDTO struct {
	ID          string  `json:"id"`
	Description string  `json:"description"`
	Quantity    int     `json:"quantity"`
	Unit        Pesewas `json:"unitPesewas"`
	Amount      Pesewas `json:"amountPesewas"`
	Payer       Payer   `json:"payer"`
}

type paymentDTO struct {
	ID          string        `json:"id"`
	Amount      Pesewas       `json:"amountPesewas"`
	Method      Method        `json:"method"`
	Provider    string        `json:"provider,omitempty"`
	ProviderRef string        `json:"providerRef,omitempty"`
	Status      PaymentStatus `json:"status"`
}

func billToDTO(b Bill) map[string]any {
	cs := make([]chargeDTO, len(b.Charges))
	for i, c := range b.Charges {
		cs[i] = chargeDTO{c.ID, c.Description, c.Quantity, c.Unit, c.Amount, c.Payer}
	}
	ps := make([]paymentDTO, len(b.Payments))
	for i, p := range b.Payments {
		ps[i] = paymentDTO{p.ID, p.Amount, p.Method, p.Provider, p.ProviderRef, p.Status}
	}
	return map[string]any{
		"encounterId": b.EncounterID, "charges": cs, "payments": ps, "currency": "GHS",
		"patientTotalPesewas": b.PatientTotal(), "nhisTotalPesewas": b.NHISTotal(),
		"paidPesewas": b.Paid(), "balancePesewas": b.Balance(),
	}
}

func Routes(svc *Service) func(chi.Router) {
	return func(r chi.Router) {
		r.Use(auth.Require(tenant.PermBillingManage))
		r.Get("/encounters", func(w http.ResponseWriter, req *http.Request) {
			n := time.Now().In(accra)
			bs, err := svc.Today(req.Context(), time.Date(n.Year(), n.Month(), n.Day(), 0, 0, 0, 0, accra))
			if err != nil {
				writeErr(w, err)
				return
			}
			type row struct {
				EncounterID string  `json:"encounterId"`
				PatientID   string  `json:"patientId"`
				PatientName string  `json:"patientName"`
				MRN         string  `json:"mrn"`
				Payer       Payer   `json:"payer"`
				Total       Pesewas `json:"patientTotalPesewas"`
				Paid        Pesewas `json:"paidPesewas"`
				Balance     Pesewas `json:"balancePesewas"`
				OpenedAt    string  `json:"openedAt"`
			}
			out := make([]row, len(bs))
			for i, b := range bs {
				out[i] = row{b.EncounterID, b.PatientID, b.PatientName, b.MRN, b.Payer, b.Total, b.Paid, b.Balance(),
					b.OpenedAt.Format(time.RFC3339)}
			}
			httpx.JSON(w, http.StatusOK, map[string]any{"bills": out})
		})
		r.Get("/encounters/{id}", func(w http.ResponseWriter, req *http.Request) {
			b, err := svc.Bill(req.Context(), chi.URLParam(req, "id"))
			if err != nil {
				writeErr(w, err)
				return
			}
			httpx.JSON(w, http.StatusOK, billToDTO(b))
		})
		r.Post("/encounters/{id}/payments", func(w http.ResponseWriter, req *http.Request) {
			var body struct {
				Amount  Pesewas `json:"amountPesewas"`
				Method  Method  `json:"method"`
				Phone   string  `json:"phone"`
				Network string  `json:"network"`
			}
			if !httpx.Decode(w, req, &body) {
				return
			}
			p, msg, err := svc.Pay(req.Context(), PayCmd{chi.URLParam(req, "id"), body.Amount, body.Method, body.Phone, body.Network})
			if err != nil {
				writeErr(w, err)
				return
			}
			httpx.JSON(w, http.StatusCreated, map[string]any{
				"payment": paymentDTO{p.ID, p.Amount, p.Method, p.Provider, p.ProviderRef, p.Status}, "message": msg})
		})
	}
}

// PaystackWebhook settles pending payments. Mounted outside auth; trust comes
// from the HMAC signature only.
func PaystackWebhook(svc *Service, secret string) http.HandlerFunc {
	return func(w http.ResponseWriter, req *http.Request) {
		body, err := io.ReadAll(http.MaxBytesReader(w, req.Body, 1<<20))
		if err != nil || !VerifyPaystackSignature(secret, body, req.Header.Get("x-paystack-signature")) {
			httpx.Error(w, http.StatusUnauthorized, "bad signature")
			return
		}
		var ev struct {
			Event string `json:"event"`
			Data  struct {
				Reference string `json:"reference"`
			} `json:"data"`
		}
		if json.Unmarshal(body, &ev) != nil {
			httpx.Error(w, http.StatusBadRequest, "bad payload")
			return
		}
		switch ev.Event {
		case "charge.success", "charge.failed":
			if err := svc.Settle(req.Context(), ev.Data.Reference, ev.Event == "charge.success"); err != nil && !IsNotFound(err) {
				slog.Error("paystack settle", "ref", ev.Data.Reference, "err", err)
				httpx.Error(w, http.StatusInternalServerError, "retry")
				return
			}
		}
		w.WriteHeader(http.StatusOK) // ack everything else so Paystack stops retrying
	}
}

// Ghana is UTC+0 year-round; facilities carry their own timezone column for later markets.
var accra = time.FixedZone("Africa/Accra", 0)

// HubtelWebhook settles from Hubtel's callback. Hubtel callbacks are not
// signed: protect the route with Hubtel's IP allowlist at the load balancer,
// and (TODO) confirm via the transaction-status API before settling.
func HubtelWebhook(svc *Service) http.HandlerFunc {
	return func(w http.ResponseWriter, req *http.Request) {
		var ev struct {
			ResponseCode string `json:"ResponseCode"`
			Data         struct {
				ClientReference string `json:"ClientReference"`
			} `json:"Data"`
		}
		if err := json.NewDecoder(http.MaxBytesReader(w, req.Body, 1<<20)).Decode(&ev); err != nil || ev.Data.ClientReference == "" {
			httpx.Error(w, http.StatusBadRequest, "bad payload")
			return
		}
		if err := svc.Settle(req.Context(), ev.Data.ClientReference, ev.ResponseCode == "0000"); err != nil && !IsNotFound(err) {
			slog.Error("hubtel settle", "ref", ev.Data.ClientReference, "err", err)
			httpx.Error(w, http.StatusInternalServerError, "retry")
			return
		}
		w.WriteHeader(http.StatusOK)
	}
}

func writeErr(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, ErrInvalid):
		httpx.Error(w, http.StatusUnprocessableEntity, err.Error())
	case errors.Is(err, ErrNotFound):
		httpx.Error(w, http.StatusNotFound, err.Error())
	default:
		slog.Error("unhandled error", "err", err)
		httpx.Error(w, http.StatusInternalServerError, "internal error")
	}
}
