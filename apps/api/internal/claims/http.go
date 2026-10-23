package claims

import (
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"strconv"
	"time"

	"github.com/go-chi/chi/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/auth"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/httpx"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

type lineDTO struct {
	Description string `json:"description"`
	NHISCode    string `json:"nhisCode,omitempty"`
	Quantity    int    `json:"quantity"`
	Pesewas     int64  `json:"amountPesewas"`
}

type claimDTO struct {
	ID            string    `json:"id"`
	EncounterID   string    `json:"encounterId"`
	PatientName   string    `json:"patientName"`
	NHISNumber    string    `json:"nhisNumber"`
	Status        Status    `json:"status"`
	AttendedOn    string    `json:"attendedOn"`
	Diagnoses     []string  `json:"diagnoses"`
	Lines         []lineDTO `json:"lines"`
	Issues        []string  `json:"issues"`
	TotalPesewas  int64     `json:"totalPesewas"`
	RejectionCode string    `json:"rejectionCode,omitempty"`
	RejectionNote string    `json:"rejectionNote,omitempty"`
}

func toDTO(c Claim) claimDTO {
	ls := make([]lineDTO, len(c.Lines))
	for i, l := range c.Lines {
		ls[i] = lineDTO{l.Description, l.NHISCode, l.Quantity, l.Pesewas}
	}
	issues, dx := c.Issues, c.Diagnoses
	if issues == nil {
		issues = []string{}
	}
	if dx == nil {
		dx = []string{}
	}
	return claimDTO{c.ID, c.EncounterID, c.PatientName, c.NHISNumber, c.Status, c.AttendedOn.Format(time.DateOnly),
		dx, ls, issues, c.Total(), c.RejectionCode, c.RejectionNote}
}

func Routes(svc *Service) func(chi.Router) {
	return func(r chi.Router) {
		r.Use(auth.Require(tenant.PermClaims))
		r.Get("/", func(w http.ResponseWriter, req *http.Request) {
			cs, err := svc.List(req.Context(), Status(req.URL.Query().Get("status")))
			if err != nil {
				writeErr(w, err)
				return
			}
			out := make([]claimDTO, len(cs))
			for i, c := range cs {
				out[i] = toDTO(c)
			}
			httpx.JSON(w, http.StatusOK, map[string]any{"claims": out, "rejectionReasons": RejectionReasons})
		})
		r.Post("/{id}/revalidate", func(w http.ResponseWriter, req *http.Request) {
			c, err := svc.Revalidate(req.Context(), chi.URLParam(req, "id"))
			if err != nil {
				writeErr(w, err)
				return
			}
			httpx.JSON(w, http.StatusOK, toDTO(c))
		})
		r.Post("/{id}/outcome", func(w http.ResponseWriter, req *http.Request) {
			var body struct {
				Outcome Status `json:"outcome"`
				Code    string `json:"code"`
				Note    string `json:"note"`
			}
			if !httpx.Decode(w, req, &body) {
				return
			}
			if err := svc.RecordOutcome(req.Context(), chi.URLParam(req, "id"), body.Outcome, body.Code, body.Note); err != nil {
				writeErr(w, err)
				return
			}
			w.WriteHeader(http.StatusNoContent)
		})
		// POST because exporting changes state (claims become submitted).
		r.With(auth.RequireRecentMFA(15*time.Minute)).Post("/batches/{period}/export", func(w http.ResponseWriter, req *http.Request) {
			period := chi.URLParam(req, "period")
			file, n, err := svc.Export(req.Context(), period)
			if err != nil {
				writeErr(w, err)
				return
			}
			w.Header().Set("Content-Type", "text/csv")
			w.Header().Set("Content-Disposition", fmt.Sprintf(`attachment; filename="nhis-claims-%s.csv"`, period))
			w.Header().Set("X-Claim-Count", strconv.Itoa(n))
			_, _ = w.Write(file)
		})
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
