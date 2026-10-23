package pharmacy

import (
	"errors"
	"log/slog"
	"net/http"
	"time"

	"github.com/go-chi/chi/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/auth"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/httpx"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

func Routes(svc *Service) func(chi.Router) {
	dispense, stock := auth.Require(tenant.PermDispense), auth.Require(tenant.PermStock)
	return func(r chi.Router) {
		r.With(dispense).Get("/queue", func(w http.ResponseWriter, req *http.Request) {
			rxs, err := svc.Queue(req.Context())
			if err != nil {
				writeErr(w, err)
				return
			}
			type dto struct {
				OrderID        string `json:"orderId"`
				EncounterID    string `json:"encounterId"`
				PatientName    string `json:"patientName"`
				MRN            string `json:"mrn"`
				Drug           string `json:"drug"`
				Unit           string `json:"unit,omitempty"`
				Instructions   string `json:"instructions,omitempty"`
				Quantity       int    `json:"quantity"`
				Payer          string `json:"payer"`
				BalancePesewas int64  `json:"balancePesewas"`
				Available      int    `json:"available"`
				OrderedAt      string `json:"orderedAt"`
			}
			out := make([]dto, len(rxs))
			for i, x := range rxs {
				out[i] = dto{x.OrderID, x.EncounterID, x.PatientName, x.MRN, x.Drug, x.Unit, x.Instructions, x.Quantity,
					x.Payer, x.BalancePesewas, x.Available, x.OrderedAt.Format(time.RFC3339)}
			}
			httpx.JSON(w, http.StatusOK, map[string]any{"prescriptions": out})
		})
		r.With(dispense).Post("/orders/{id}/dispense", func(w http.ResponseWriter, req *http.Request) {
			as, err := svc.Dispense(req.Context(), chi.URLParam(req, "id"))
			if err != nil {
				writeErr(w, err)
				return
			}
			type dto struct {
				BatchNo string `json:"batchNo"`
				Qty     int    `json:"quantity"`
			}
			out := make([]dto, len(as))
			for i, a := range as {
				out[i] = dto{a.BatchNo, a.Qty}
			}
			httpx.JSON(w, http.StatusOK, map[string]any{"batches": out})
		})
		r.With(stock).Get("/stock", func(w http.ResponseWriter, req *http.Request) {
			items, err := svc.Stock(req.Context())
			if err != nil {
				writeErr(w, err)
				return
			}
			type batchDTO struct {
				BatchNo   string `json:"batchNo"`
				ExpiresOn string `json:"expiresOn"`
				Qty       int    `json:"quantity"`
			}
			type dto struct {
				ItemID   string      `json:"itemId"`
				Code     string      `json:"code"`
				Name     string      `json:"name"`
				Unit     string      `json:"unit,omitempty"`
				Usable   int         `json:"usable"`
				Expiring int         `json:"expiringSoon"`
				Expired  int         `json:"expired"`
				Reorder  int         `json:"reorderLevel"`
				Alerts   []AlertKind `json:"alerts"`
				Batches  []batchDTO  `json:"batches"`
			}
			out := make([]dto, len(items))
			for i, it := range items {
				bs := []batchDTO{}
				for _, b := range it.Batches {
					if b.Qty > 0 {
						bs = append(bs, batchDTO{b.BatchNo, b.Expires.Format(time.DateOnly), b.Qty})
					}
				}
				alerts := it.Status.Alerts
				if alerts == nil {
					alerts = []AlertKind{}
				}
				out[i] = dto{it.ItemID, it.Code, it.Name, it.Unit, it.Status.Usable, it.Status.Expiring, it.Status.Expired,
					it.Status.Reorder, alerts, bs}
			}
			httpx.JSON(w, http.StatusOK, map[string]any{"items": out})
		})
		r.With(stock).Post("/stock/receive", func(w http.ResponseWriter, req *http.Request) {
			var body struct {
				ItemID    string `json:"itemId"`
				BatchNo   string `json:"batchNo"`
				ExpiresOn string `json:"expiresOn"`
				Quantity  int    `json:"quantity"`
			}
			if !httpx.Decode(w, req, &body) {
				return
			}
			exp, err := time.Parse(time.DateOnly, body.ExpiresOn)
			if err != nil {
				httpx.Error(w, http.StatusUnprocessableEntity, "expiresOn must be YYYY-MM-DD")
				return
			}
			if err := svc.Receive(req.Context(), Receipt{body.ItemID, body.BatchNo, exp, body.Quantity}); err != nil {
				writeErr(w, err)
				return
			}
			w.WriteHeader(http.StatusNoContent)
		})
	}
}

func writeErr(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, ErrInvalid):
		httpx.Error(w, http.StatusUnprocessableEntity, err.Error())
	case errors.Is(err, ErrNotFound):
		httpx.Error(w, http.StatusNotFound, err.Error())
	case errors.Is(err, ErrState), errors.Is(err, ErrInsufficient):
		httpx.Error(w, http.StatusConflict, err.Error())
	default:
		slog.Error("unhandled error", "err", err)
		httpx.Error(w, http.StatusInternalServerError, "internal error")
	}
}
