package encounter

import (
	"errors"
	"log/slog"
	"net/http"
	"time"

	"github.com/go-chi/chi/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/access"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/auth"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/httpx"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

type encounterDTO struct {
	ID        string `json:"id"`
	Kind      string `json:"kind"`
	PatientID string `json:"patientId"`
	TokenID   string `json:"tokenId,omitempty"`
	Payer     Payer  `json:"payer"`
	Status    Status `json:"status"`
	OpenedAt  string `json:"openedAt"`
}

func toDTO(e Encounter) encounterDTO {
	return encounterDTO{string(e.ID), e.Kind, e.PatientID, e.TokenID, e.Payer, e.Status, e.OpenedAt.Format(time.RFC3339)}
}

type vitalsDTO struct {
	ID         string   `json:"id,omitempty"`
	Systolic   *int     `json:"systolic,omitempty"`
	Diastolic  *int     `json:"diastolic,omitempty"`
	Pulse      *int     `json:"pulse,omitempty"`
	TempC      *float64 `json:"tempC,omitempty"`
	RespRate   *int     `json:"respRate,omitempty"`
	SpO2       *int     `json:"spo2,omitempty"`
	WeightKg   *float64 `json:"weightKg,omitempty"`
	RecordedAt string   `json:"recordedAt,omitempty"`
	Flags      []Flag   `json:"flags"`
}

func (d vitalsDTO) toDomain() Vitals {
	return Vitals{ID: d.ID, Systolic: d.Systolic, Diastolic: d.Diastolic, Pulse: d.Pulse, TempC: d.TempC,
		RespRate: d.RespRate, SpO2: d.SpO2, WeightKg: d.WeightKg}
}

func vitalsToDTO(v Vitals) vitalsDTO {
	flags := v.Flags()
	if flags == nil {
		flags = []Flag{}
	}
	return vitalsDTO{v.ID, v.Systolic, v.Diastolic, v.Pulse, v.TempC, v.RespRate, v.SpO2, v.WeightKg,
		v.RecordedAt.Format(time.RFC3339), flags}
}

type itemDTO struct {
	ID         string    `json:"id"`
	Kind       OrderKind `json:"kind"`
	Code       string    `json:"code"`
	Name       string    `json:"name"`
	Ingredient string    `json:"ingredient,omitempty"`
	Unit       string    `json:"unit,omitempty"`
}

func itemToDTO(i CatalogItem) itemDTO {
	return itemDTO{i.ID, i.Kind, i.Code, i.Name, i.Ingredient, i.Unit}
}

type resultDTO struct {
	Name     string `json:"name"`
	Value    string `json:"value"`
	Unit     string `json:"unit,omitempty"`
	Flag     string `json:"flag"`
	RefRange string `json:"refRange,omitempty"`
}

type orderDTO struct {
	ID             string      `json:"id"`
	Results        []resultDTO `json:"results,omitempty"`
	Item           itemDTO     `json:"item"`
	Quantity       int         `json:"quantity"`
	Instructions   string      `json:"instructions,omitempty"`
	Status         string      `json:"status"`
	OverrideReason string      `json:"overrideReason,omitempty"`
	Frequency      string      `json:"frequency,omitempty"`
	DurationDays   int         `json:"durationDays,omitempty"`
	OrderedAt      string      `json:"orderedAt"`
}

func orderToDTO(o Order) orderDTO {
	var rs []resultDTO
	for _, r := range o.Results {
		rs = append(rs, resultDTO{r.Name, r.Value, r.Unit, r.Flag, r.RefRange})
	}
	return orderDTO{o.ID, rs, itemToDTO(o.Item), o.Quantity, o.Instructions, o.Status, o.OverrideReason,
		o.Frequency, o.DurationDays, o.OrderedAt.Format(time.RFC3339)}
}

type diagnosisDTO struct {
	Code    string `json:"code"`
	Title   string `json:"title"`
	Primary bool   `json:"primary"`
}

func diagnosesToDTO(ds []Diagnosis) []diagnosisDTO {
	out := make([]diagnosisDTO, len(ds))
	for i, d := range ds {
		out[i] = diagnosisDTO{d.Code, d.Title, d.Primary}
	}
	return out
}

type noteDTO struct {
	ID        string            `json:"id"`
	Template  string            `json:"template"`
	Body      map[string]string `json:"body"`
	CreatedAt string            `json:"createdAt"`
}

func Routes(svc *Service) func(chi.Router) {
	read, write := auth.Require(tenant.PermEncounterRead), auth.Require(tenant.PermEncounterWrite)
	return func(r chi.Router) {
		r.With(write).Post("/", func(w http.ResponseWriter, req *http.Request) {
			var body struct {
				PatientID string `json:"patientId"`
				TokenID   string `json:"tokenId"`
			}
			if !httpx.Decode(w, req, &body) {
				return
			}
			e, err := svc.Open(req.Context(), OpenCmd{body.PatientID, body.TokenID})
			if err != nil {
				writeErr(w, err)
				return
			}
			httpx.JSON(w, http.StatusOK, toDTO(e))
		})
		r.With(read).Get("/", func(w http.ResponseWriter, req *http.Request) {
			hs, err := svc.History(req.Context(), req.URL.Query().Get("patientId"))
			if err != nil {
				writeErr(w, err)
				return
			}
			type entry struct {
				encounterDTO
				Diagnoses []diagnosisDTO `json:"diagnoses"`
			}
			out := make([]entry, len(hs))
			for i, h := range hs {
				out[i] = entry{toDTO(h.Encounter), diagnosesToDTO(h.Diagnoses)}
			}
			httpx.JSON(w, http.StatusOK, map[string]any{"encounters": out})
		})
		r.With(read).Get("/{id}", func(w http.ResponseWriter, req *http.Request) {
			s, err := svc.Summary(req.Context(), ID(chi.URLParam(req, "id")))
			if err != nil {
				writeErr(w, err)
				return
			}
			vs := make([]vitalsDTO, len(s.Vitals))
			for i, v := range s.Vitals {
				vs[i] = vitalsToDTO(v)
			}
			ns := make([]noteDTO, len(s.Notes))
			for i, n := range s.Notes {
				ns[i] = noteDTO{n.ID, n.Template, n.Body, n.CreatedAt.Format(time.RFC3339)}
			}
			os := make([]orderDTO, len(s.Orders))
			for i, o := range s.Orders {
				os[i] = orderToDTO(o)
			}
			allergies := s.Allergies
			if allergies == nil {
				allergies = []string{}
			}
			httpx.JSON(w, http.StatusOK, map[string]any{"encounter": toDTO(s.Encounter), "allergies": allergies,
				"vitals": vs, "notes": ns, "diagnoses": diagnosesToDTO(s.Diagnoses), "orders": os})
		})
		r.With(write).Post("/{id}/close", func(w http.ResponseWriter, req *http.Request) {
			if err := svc.Close(req.Context(), ID(chi.URLParam(req, "id"))); err != nil {
				writeErr(w, err)
				return
			}
			w.WriteHeader(http.StatusNoContent)
		})
		r.With(write).Post("/{id}/vitals", func(w http.ResponseWriter, req *http.Request) {
			var body vitalsDTO
			if !httpx.Decode(w, req, &body) {
				return
			}
			flags, err := svc.RecordVitals(req.Context(), ID(chi.URLParam(req, "id")), body.toDomain())
			if err != nil {
				writeErr(w, err)
				return
			}
			if flags == nil {
				flags = []Flag{}
			}
			httpx.JSON(w, http.StatusCreated, map[string]any{"flags": flags})
		})
		r.With(write).Post("/{id}/notes", func(w http.ResponseWriter, req *http.Request) {
			var body struct {
				Template string            `json:"template"`
				Body     map[string]string `json:"body"`
			}
			if !httpx.Decode(w, req, &body) {
				return
			}
			n, err := svc.AddNote(req.Context(), ID(chi.URLParam(req, "id")), body.Template, body.Body)
			if err != nil {
				writeErr(w, err)
				return
			}
			httpx.JSON(w, http.StatusCreated, noteDTO{n.ID, n.Template, n.Body, n.CreatedAt.Format(time.RFC3339)})
		})
		r.With(write).Post("/{id}/diagnoses", func(w http.ResponseWriter, req *http.Request) {
			var body struct {
				Code    string `json:"code"`
				Primary bool   `json:"primary"`
			}
			if !httpx.Decode(w, req, &body) {
				return
			}
			if err := svc.AddDiagnosis(req.Context(), ID(chi.URLParam(req, "id")), body.Code, body.Primary); err != nil {
				writeErr(w, err)
				return
			}
			w.WriteHeader(http.StatusNoContent)
		})
		r.With(write).Post("/{id}/orders", func(w http.ResponseWriter, req *http.Request) {
			var body struct {
				ItemID              string `json:"itemId"`
				Quantity            int    `json:"quantity"`
				Instructions        string `json:"instructions"`
				OverrideReason      string `json:"overrideReason"`
				InteractionOverride string `json:"interactionOverride"`
				Frequency           string `json:"frequency"`
				DurationDays        int    `json:"durationDays"`
			}
			if !httpx.Decode(w, req, &body) {
				return
			}
			o, err := svc.PlaceOrder(req.Context(), ID(chi.URLParam(req, "id")),
				OrderCmd{body.ItemID, body.Quantity, body.Instructions, body.OverrideReason, body.InteractionOverride,
					body.Frequency, body.DurationDays})
			if x, ok := IsInteraction(err); ok {
				type dto struct {
					With     string `json:"with"`
					Severity string `json:"severity"`
					Note     string `json:"note"`
				}
				is := make([]dto, len(x.Interactions))
				for i, it := range x.Interactions {
					is[i] = dto{it.With, it.Severity, it.Note}
				}
				httpx.JSON(w, http.StatusConflict, map[string]any{"error": x.Error(), "interactions": is})
				return
			}
			if a, ok := IsAllergy(err); ok {
				httpx.JSON(w, http.StatusConflict, map[string]any{"error": a.Error(), "allergy": a.Substance})
				return
			}
			if err != nil {
				writeErr(w, err)
				return
			}
			httpx.JSON(w, http.StatusCreated, orderToDTO(o))
		})
	}
}

// ReferenceRoutes serves ICD-10 search and the order catalogue.
func ReferenceRoutes(svc *Service) func(chi.Router) {
	return func(r chi.Router) {
		r.Use(auth.Require(tenant.PermEncounterRead))
		r.Get("/icd10", func(w http.ResponseWriter, req *http.Request) {
			ds, err := svc.SearchICD(req.Context(), req.URL.Query().Get("q"))
			if err != nil {
				writeErr(w, err)
				return
			}
			httpx.JSON(w, http.StatusOK, map[string]any{"codes": diagnosesToDTO(ds)})
		})
		r.Get("/catalog", func(w http.ResponseWriter, req *http.Request) {
			is, err := svc.Catalog(req.Context(), OrderKind(req.URL.Query().Get("kind")), req.URL.Query().Get("q"))
			if err != nil {
				writeErr(w, err)
				return
			}
			out := make([]itemDTO, len(is))
			for i, it := range is {
				out[i] = itemToDTO(it)
			}
			httpx.JSON(w, http.StatusOK, map[string]any{"items": out})
		})
	}
}

func writeErr(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, ErrInvalid):
		httpx.Error(w, http.StatusUnprocessableEntity, err.Error())
	case errors.Is(err, ErrNotFound):
		httpx.Error(w, http.StatusNotFound, err.Error())
	case errors.Is(err, access.ErrNeedsBreakGlass):
		pid, _ := access.DeniedPatient(err)
		httpx.JSON(w, http.StatusForbidden, map[string]any{"error": err.Error(), "breakGlass": true, "patientId": pid})
	case errors.Is(err, ErrClosed):
		httpx.Error(w, http.StatusConflict, err.Error())
	default:
		slog.Error("unhandled error", "err", err)
		httpx.Error(w, http.StatusInternalServerError, "internal error")
	}
}
