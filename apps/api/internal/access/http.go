package access

import (
	"errors"
	"log/slog"
	"net/http"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/jackc/pgx/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/audit"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/consent"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/auth"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/httpx"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

// StepUp is the max age of the second factor for break-the-glass and exports.
const StepUp = 15 * time.Minute

func Routes(s *Service) func(chi.Router) {
	review := auth.Require(tenant.PermSecurityReview)
	return func(r chi.Router) {
		r.With(auth.Require(tenant.PermPatientRead), auth.RequireRecentMFA(StepUp)).Post("/break-glass", func(w http.ResponseWriter, req *http.Request) {
			var body struct {
				PatientID string `json:"patientId"`
				Reason    string `json:"reason"`
			}
			if !httpx.Decode(w, req, &body) {
				return
			}
			exp, err := s.BreakGlass(req.Context(), body.PatientID, body.Reason)
			if err != nil {
				writeErr(w, err)
				return
			}
			httpx.JSON(w, http.StatusCreated, map[string]string{"expiresAt": exp.Format(time.RFC3339)})
		})
		r.With(review).Get("/reviews", func(w http.ResponseWriter, req *http.Request) {
			gs, err := s.Pending(req.Context())
			if err != nil {
				writeErr(w, err)
				return
			}
			type dto struct {
				ID          string `json:"id"`
				PatientName string `json:"patientName"`
				MRN         string `json:"mrn"`
				StaffName   string `json:"staffName"`
				Role        string `json:"role"`
				Reason      string `json:"reason"`
				GrantedAt   string `json:"grantedAt"`
				ExpiresAt   string `json:"expiresAt"`
				Views       int    `json:"viewsDuringGrant"`
			}
			out := make([]dto, len(gs))
			for i, g := range gs {
				out[i] = dto{g.ID, g.PatientName, g.MRN, g.StaffName, g.Role, g.Reason, g.GrantedAt.Format(time.RFC3339),
					g.ExpiresAt.Format(time.RFC3339), g.ViewsDuringGrant}
			}
			httpx.JSON(w, http.StatusOK, map[string]any{"grants": out})
		})
		r.With(review).Post("/reviews/{id}", func(w http.ResponseWriter, req *http.Request) {
			var body struct {
				Outcome string `json:"outcome"`
				Note    string `json:"note"`
			}
			if !httpx.Decode(w, req, &body) {
				return
			}
			if err := s.Review(req.Context(), chi.URLParam(req, "id"), body.Outcome, body.Note); err != nil {
				writeErr(w, err)
				return
			}
			w.WriteHeader(http.StatusNoContent)
		})
	}
}

// PatientRoutes adds /{id}/consents (front desk) and /{id}/access-log
// (privacy officer) to the /v1/patients router.
func PatientRoutes(s *Service) func(chi.Router) {
	return func(r chi.Router) {
		r.With(auth.Require(tenant.PermPatientRead)).Get("/{id}/consents", func(w http.ResponseWriter, req *http.Request) {
			ConsentGet(s, w, req, chi.URLParam(req, "id"))
		})
		r.With(auth.Require(tenant.PermConsent)).Post("/{id}/consents", func(w http.ResponseWriter, req *http.Request) {
			ConsentSet(s, w, req, chi.URLParam(req, "id"), "front_desk")
		})
		r.With(auth.Require(tenant.PermSecurityReview)).Get("/{id}/access-log", func(w http.ResponseWriter, req *http.Request) {
			AccessLogHandler(s, w, req, chi.URLParam(req, "id"))
		})
	}
}

// ConsentGet / ConsentSet / AccessLogHandler are shared with the patient portal.
func ConsentGet(s *Service, w http.ResponseWriter, req *http.Request, pid string) {
	var states []consent.State
	err := s.Pool.InTx(req.Context(), func(tx pgx.Tx) error {
		var err error
		states, err = consent.Current(req.Context(), tx, pid)
		return err
	})
	if err != nil {
		writeErr(w, err)
		return
	}
	type dto struct {
		Purpose    consent.Purpose `json:"purpose"`
		Granted    bool            `json:"granted"`
		Channel    string          `json:"channel"`
		RecordedAt string          `json:"recordedAt,omitempty"`
	}
	out := make([]dto, len(states))
	for i, st := range states {
		out[i] = dto{st.Purpose, st.Granted, st.Channel, ""}
		if st.RecordedAt != nil {
			out[i].RecordedAt = st.RecordedAt.Format(time.RFC3339)
		}
	}
	httpx.JSON(w, http.StatusOK, map[string]any{"consents": out})
}

func ConsentSet(s *Service, w http.ResponseWriter, req *http.Request, pid, channel string) {
	var body struct {
		Purpose string `json:"purpose"`
		Granted bool   `json:"granted"`
	}
	if !httpx.Decode(w, req, &body) {
		return
	}
	purpose, err := consent.Parse(body.Purpose)
	if err != nil {
		httpx.Error(w, http.StatusUnprocessableEntity, err.Error())
		return
	}
	p, _ := tenant.From(req.Context())
	err = s.Pool.InTx(req.Context(), func(tx pgx.Tx) error {
		if err := consent.Record(req.Context(), tx, string(p.TenantID), pid, purpose, body.Granted, string(p.StaffID), channel); err != nil {
			return err
		}
		return audit.Record(req.Context(), tx, audit.Event{Action: audit.ActionUpdate, Resource: "consent", SubjectID: pid,
			Meta: map[string]any{"purpose": purpose, "granted": body.Granted, "channel": channel}})
	})
	if err != nil {
		writeErr(w, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func AccessLogHandler(s *Service, w http.ResponseWriter, req *http.Request, pid string) {
	var es []AccessEntry
	err := s.Pool.InTx(req.Context(), func(tx pgx.Tx) error {
		var err error
		es, err = AccessLog(req.Context(), tx, pid, 200)
		return err
	})
	if err != nil {
		writeErr(w, err)
		return
	}
	type dto struct {
		At        string `json:"at"`
		Who       string `json:"who"`
		Role      string `json:"role"`
		What      string `json:"what"`
		Facility  string `json:"facility"`
		Emergency bool   `json:"emergency"`
	}
	out := make([]dto, len(es))
	for i, e := range es {
		out[i] = dto{e.At.Format(time.RFC3339), e.Who, e.Role, e.What, e.Facility, e.Emergency}
	}
	httpx.JSON(w, http.StatusOK, map[string]any{"entries": out})
}

func writeErr(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, ErrInvalid):
		httpx.Error(w, http.StatusUnprocessableEntity, err.Error())
	default:
		slog.Error("access", "err", err)
		httpx.Error(w, http.StatusInternalServerError, "internal error")
	}
}
