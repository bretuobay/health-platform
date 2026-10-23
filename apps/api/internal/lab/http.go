package lab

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

type lineDTO struct {
	AnalyteID string   `json:"analyteId"`
	Code      string   `json:"code"`
	Name      string   `json:"name"`
	Unit      string   `json:"unit,omitempty"`
	Type      string   `json:"type"`
	Choices   []string `json:"choices,omitempty"`
	RefRange  string   `json:"refRange,omitempty"`
	Value     string   `json:"value,omitempty"`
	Flag      Flag     `json:"flag,omitempty"`
}

func linesToDTO(ls []ResultLine) []lineDTO {
	out := make([]lineDTO, len(ls))
	for i, l := range ls {
		d := lineDTO{AnalyteID: l.Analyte.ID, Code: l.Analyte.Code, Name: l.Analyte.Name, Unit: l.Analyte.Unit,
			Type: string(l.Analyte.Type), Choices: l.Analyte.Choices, RefRange: l.Analyte.RefRange()}
		if l.Value != nil {
			d.Value, d.Flag = l.Value.String(), l.Value.Flag
		}
		out[i] = d
	}
	return out
}

func Routes(svc *Service) func(chi.Router) {
	work, verify := auth.Require(tenant.PermLabWork), auth.Require(tenant.PermLabVerify)
	return func(r chi.Router) {
		r.With(work).Get("/worklist", func(w http.ResponseWriter, req *http.Request) {
			items, err := svc.Worklist(req.Context())
			if err != nil {
				writeErr(w, err)
				return
			}
			type dto struct {
				OrderID     string `json:"orderId"`
				Test        string `json:"test"`
				Status      string `json:"status"`
				PatientID   string `json:"patientId"`
				PatientName string `json:"patientName"`
				MRN         string `json:"mrn"`
				Accession   string `json:"accession,omitempty"`
				OrderedAt   string `json:"orderedAt"`
				Analytes    int    `json:"analytes"`
				Resulted    int    `json:"resulted"`
				Critical    bool   `json:"critical"`
			}
			out := make([]dto, len(items))
			for i, it := range items {
				out[i] = dto{it.OrderID, it.Test, it.Status, it.PatientID, it.PatientName, it.MRN, it.Accession,
					it.OrderedAt.Format(time.RFC3339), it.Analytes, it.Resulted, it.Critical}
			}
			httpx.JSON(w, http.StatusOK, map[string]any{"items": out})
		})
		r.With(auth.Require(tenant.PermLabRead)).Get("/orders/{id}", reportHandler(svc))
		r.With(work).Post("/orders/{id}/collect", func(w http.ResponseWriter, req *http.Request) {
			var body struct {
				Specimen string `json:"specimen"`
			}
			if !httpx.Decode(w, req, &body) {
				return
			}
			acc, err := svc.Collect(req.Context(), chi.URLParam(req, "id"), body.Specimen)
			if err != nil {
				writeErr(w, err)
				return
			}
			httpx.JSON(w, http.StatusOK, map[string]string{"accession": acc})
		})
		r.With(work).Post("/orders/{id}/results", func(w http.ResponseWriter, req *http.Request) {
			var body struct {
				Values map[string]string `json:"values"` // analyteId → raw value
			}
			if !httpx.Decode(w, req, &body) {
				return
			}
			ls, err := svc.Enter(req.Context(), chi.URLParam(req, "id"), body.Values)
			if err != nil {
				writeErr(w, err)
				return
			}
			httpx.JSON(w, http.StatusOK, map[string]any{"lines": linesToDTO(ls)})
		})
		r.With(verify).Post("/orders/{id}/verify", func(w http.ResponseWriter, req *http.Request) {
			if err := svc.Verify(req.Context(), chi.URLParam(req, "id")); err != nil {
				writeErr(w, err)
				return
			}
			w.WriteHeader(http.StatusNoContent)
		})
	}
}

func reportHandler(svc *Service) http.HandlerFunc {
	return func(w http.ResponseWriter, req *http.Request) {
		rep, err := svc.Report(req.Context(), chi.URLParam(req, "id"))
		if err != nil {
			writeErr(w, err)
			return
		}
		var verified string
		if rep.VerifiedAt != nil {
			verified = rep.VerifiedAt.Format(time.RFC3339)
		}
		httpx.JSON(w, http.StatusOK, map[string]any{"orderId": rep.OrderID, "test": rep.Test, "status": rep.Status,
			"accession": rep.Accession, "patientId": rep.PatientID, "verifiedAt": verified, "lines": linesToDTO(rep.Lines)})
	}
}

func writeErr(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, ErrInvalid):
		httpx.Error(w, http.StatusUnprocessableEntity, err.Error())
	case errors.Is(err, ErrNotFound):
		httpx.Error(w, http.StatusNotFound, err.Error())
	case errors.Is(err, ErrState):
		httpx.Error(w, http.StatusConflict, err.Error())
	default:
		slog.Error("unhandled error", "err", err)
		httpx.Error(w, http.StatusInternalServerError, "internal error")
	}
}
