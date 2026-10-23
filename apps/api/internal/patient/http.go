package patient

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

type patientDTO struct {
	ID                 string `json:"id"`
	MRN                string `json:"mrn"`
	FullName           string `json:"fullName"`
	GivenName          string `json:"givenName"`
	OtherNames         string `json:"otherNames,omitempty"`
	FamilyName         string `json:"familyName"`
	Sex                Sex    `json:"sex"`
	BirthDate          string `json:"birthDate"`
	BirthDateEstimated bool   `json:"birthDateEstimated"`
	Phone              string `json:"phone"`
	GhanaCard          string `json:"ghanaCard,omitempty"`
	NHIS               string `json:"nhisNumber,omitempty"`
}

func toDTO(p Patient) patientDTO {
	return patientDTO{string(p.ID), p.MRN, p.FullName(), p.GivenName, p.OtherNames, p.FamilyName, p.Sex,
		p.BirthDate.Date.Format(time.DateOnly), p.BirthDate.Estimated, string(p.Phone),
		string(p.GhanaCard), string(p.NHIS)}
}

type registerReq struct {
	ID                 string `json:"id"` // optional client-generated UUID (offline sync)
	GivenName          string `json:"givenName"`
	OtherNames         string `json:"otherNames"`
	FamilyName         string `json:"familyName"`
	Sex                Sex    `json:"sex"`
	BirthDate          string `json:"birthDate"`
	BirthDateEstimated bool   `json:"birthDateEstimated"`
	Phone              string `json:"phone"`
	GhanaCard          string `json:"ghanaCard"`
	NHIS               string `json:"nhisNumber"`
	EmergencyName      string `json:"emergencyName"`
	EmergencyPhone     string `json:"emergencyPhone"`
	ConfirmNew         bool   `json:"confirmNew"`
}

// toRegistration parses identifiers; empty optional fields stay empty.
func (q registerReq) toRegistration() (Registration, error) {
	var errs []error
	r := Registration{ClientID: ID(q.ID), GivenName: q.GivenName, OtherNames: q.OtherNames, FamilyName: q.FamilyName,
		Sex: q.Sex, EmergencyName: q.EmergencyName}
	d, err := time.Parse(time.DateOnly, q.BirthDate)
	errs = append(errs, err)
	r.BirthDate = BirthDate{Date: d, Estimated: q.BirthDateEstimated}
	r.Phone, err = ParsePhone(q.Phone)
	errs = append(errs, err)
	if q.GhanaCard != "" {
		r.GhanaCard, err = ParseGhanaCardPIN(q.GhanaCard)
		errs = append(errs, err)
	}
	if q.NHIS != "" {
		r.NHIS, err = ParseNHISNumber(q.NHIS)
		errs = append(errs, err)
	}
	if q.EmergencyPhone != "" {
		r.EmergencyPhone, err = ParsePhone(q.EmergencyPhone)
		errs = append(errs, err)
	}
	return r, errors.Join(errs...)
}

type matchDTO struct {
	Patient  patientDTO    `json:"patient"`
	Score    float64       `json:"score"`
	Strength MatchStrength `json:"strength"`
	Reasons  []string      `json:"reasons"`
}

func Routes(svc *Service) func(chi.Router) {
	return func(r chi.Router) {
		r.With(auth.Require(tenant.PermPatientRead)).Get("/", func(w http.ResponseWriter, req *http.Request) {
			ps, err := svc.Search(req.Context(), req.URL.Query().Get("q"))
			if err != nil {
				writeErr(w, err)
				return
			}
			out := make([]patientDTO, len(ps))
			for i, p := range ps {
				out[i] = toDTO(p)
			}
			httpx.JSON(w, http.StatusOK, map[string]any{"patients": out})
		})
		r.With(auth.Require(tenant.PermPatientRead)).Get("/{id}", func(w http.ResponseWriter, req *http.Request) {
			p, err := svc.Get(req.Context(), ID(chi.URLParam(req, "id")))
			if err != nil {
				writeErr(w, err)
				return
			}
			httpx.JSON(w, http.StatusOK, toDTO(p))
		})
		r.With(auth.Require(tenant.PermPatientRead)).Get("/{id}/allergies", func(w http.ResponseWriter, req *http.Request) {
			as, err := svc.Allergies(req.Context(), ID(chi.URLParam(req, "id")))
			if err != nil {
				writeErr(w, err)
				return
			}
			type dto struct {
				Substance string `json:"substance"`
				Reaction  string `json:"reaction,omitempty"`
			}
			out := make([]dto, len(as))
			for i, a := range as {
				out[i] = dto{a.Substance, a.Reaction}
			}
			httpx.JSON(w, http.StatusOK, map[string]any{"allergies": out})
		})
		// Clinicians record allergies too, so patient:read + encounter:write would also be reasonable; keep write for now.
		r.With(auth.Require(tenant.PermPatientWrite)).Post("/{id}/allergies", func(w http.ResponseWriter, req *http.Request) {
			var body struct {
				Substance string `json:"substance"`
				Reaction  string `json:"reaction"`
			}
			if !httpx.Decode(w, req, &body) {
				return
			}
			if err := svc.AddAllergy(req.Context(), ID(chi.URLParam(req, "id")), Allergy{body.Substance, body.Reaction}); err != nil {
				writeErr(w, err)
				return
			}
			w.WriteHeader(http.StatusNoContent)
		})
		r.With(auth.Require(tenant.PermPatientWrite)).Post("/", func(w http.ResponseWriter, req *http.Request) {
			var body registerReq
			if !httpx.Decode(w, req, &body) {
				return
			}
			reg, err := body.toRegistration()
			if err != nil {
				httpx.Error(w, http.StatusUnprocessableEntity, err.Error())
				return
			}
			p, err := svc.Register(req.Context(), reg, body.ConfirmNew)
			if dup := (*DuplicateError)(nil); errors.As(err, &dup) {
				ms := make([]matchDTO, len(dup.Matches))
				for i, m := range dup.Matches {
					ms[i] = matchDTO{toDTO(m.Patient), m.Score, m.Strength, m.Reasons}
				}
				httpx.JSON(w, http.StatusConflict, map[string]any{"error": "possible duplicate", "matches": ms})
				return
			}
			if err != nil {
				writeErr(w, err)
				return
			}
			httpx.JSON(w, http.StatusCreated, toDTO(p))
		})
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
