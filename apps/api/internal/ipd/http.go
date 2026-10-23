package ipd

import (
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"time"

	"github.com/go-chi/chi/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/access"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/encounter"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/auth"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/httpx"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

type Waker interface {
	Subscribe(key string) (<-chan struct{}, func())
}

type bedDTO struct {
	ID       string       `json:"id"`
	Label    string       `json:"label"`
	Status   BedStatus    `json:"status"`
	Since    string       `json:"since"`
	Occupant *occupantDTO `json:"occupant,omitempty"`
}

type occupantDTO struct {
	AdmissionID string `json:"admissionId"`
	PatientID   string `json:"patientId"`
	PatientName string `json:"patientName"`
	MRN         string `json:"mrn"`
	Sex         string `json:"sex"`
	Reason      string `json:"reason"`
	Status      string `json:"status"`
	AdmittedAt  string `json:"admittedAt"`
}

func boardDTO(ws []Ward) map[string]any {
	type wardDTO struct {
		ID        string   `json:"id"`
		Name      string   `json:"name"`
		Class     string   `json:"bedClass"`
		Available int      `json:"available"`
		Occupied  int      `json:"occupied"`
		Beds      []bedDTO `json:"beds"`
	}
	out := make([]wardDTO, len(ws))
	total, occupied := 0, 0
	for i, w := range ws {
		bs := make([]bedDTO, len(w.Beds))
		for j, b := range w.Beds {
			d := bedDTO{b.ID, b.Label, b.Status, b.Since.Format(time.RFC3339), nil}
			if o := b.Occupant; o != nil {
				d.Occupant = &occupantDTO{o.AdmissionID, o.PatientID, o.PatientName, o.MRN, o.Sex, o.Reason, o.Status,
					o.AdmittedAt.Format(time.RFC3339)}
			}
			bs[j] = d
		}
		out[i] = wardDTO{w.ID, w.Name, w.Class, w.Count(BedAvailable), w.Count(BedOccupied), bs}
		total += len(w.Beds) - w.Count(BedMaintenance)
		occupied += w.Count(BedOccupied)
	}
	pct := 0
	if total > 0 {
		pct = occupied * 100 / total
	}
	return map[string]any{"wards": out, "occupancyPercent": pct, "occupied": occupied, "inService": total}
}

func Routes(svc *Service, waker Waker) func(chi.Router) {
	beds, admit, ward, mar, discharge := auth.Require(tenant.PermIPDBeds), auth.Require(tenant.PermIPDAdmit),
		auth.Require(tenant.PermIPDWard), auth.Require(tenant.PermIPDMAR), auth.Require(tenant.PermIPDDischarge)
	return func(r chi.Router) {
		r.With(beds).Get("/board", func(w http.ResponseWriter, req *http.Request) {
			ws, err := svc.Board(req.Context())
			if err != nil {
				writeErr(w, err)
				return
			}
			httpx.JSON(w, http.StatusOK, boardDTO(ws))
		})
		r.With(beds).Get("/board/stream", func(w http.ResponseWriter, req *http.Request) {
			p, _ := tenant.From(req.Context())
			flusher, ok := w.(http.Flusher)
			if !ok {
				httpx.Error(w, http.StatusInternalServerError, "streaming unsupported")
				return
			}
			wake, cancel := waker.Subscribe(fmt.Sprintf("%s/%s", p.TenantID, p.FacilityID))
			defer cancel()
			w.Header().Set("Content-Type", "text/event-stream")
			w.Header().Set("Cache-Control", "no-cache")
			send := func() bool {
				ws, err := svc.Board(req.Context())
				if err != nil {
					return false
				}
				b, _ := json.Marshal(boardDTO(ws))
				fmt.Fprintf(w, "event: board\ndata: %s\n\n", b)
				flusher.Flush()
				return true
			}
			if !send() {
				return
			}
			hb := time.NewTicker(30 * time.Second)
			defer hb.Stop()
			for {
				select {
				case <-req.Context().Done():
					return
				case <-wake:
					if !send() {
						return
					}
				case <-hb.C:
					fmt.Fprint(w, ": ping\n\n")
					flusher.Flush()
				}
			}
		})
		r.With(beds).Post("/beds/{id}/status", func(w http.ResponseWriter, req *http.Request) {
			var body struct {
				Status BedStatus `json:"status"`
			}
			if !httpx.Decode(w, req, &body) {
				return
			}
			if err := svc.SetBedStatus(req.Context(), chi.URLParam(req, "id"), body.Status); err != nil {
				writeErr(w, err)
				return
			}
			w.WriteHeader(http.StatusNoContent)
		})
		r.With(admit).Post("/admissions", func(w http.ResponseWriter, req *http.Request) {
			var body struct {
				PatientID         string `json:"patientId"`
				SourceEncounterID string `json:"sourceEncounterId"`
				BedID             string `json:"bedId"`
				Reason            string `json:"reason"`
			}
			if !httpx.Decode(w, req, &body) {
				return
			}
			aid, eid, err := svc.Admit(req.Context(), AdmitCmd{body.PatientID, body.SourceEncounterID, body.BedID, body.Reason})
			if err != nil {
				writeErr(w, err)
				return
			}
			httpx.JSON(w, http.StatusCreated, map[string]string{"admissionId": aid, "encounterId": eid})
		})
		r.With(admit).Post("/admissions/{id}/transfer", func(w http.ResponseWriter, req *http.Request) {
			var body struct {
				BedID string `json:"bedId"`
			}
			if !httpx.Decode(w, req, &body) {
				return
			}
			if err := svc.Transfer(req.Context(), chi.URLParam(req, "id"), body.BedID); err != nil {
				writeErr(w, err)
				return
			}
			w.WriteHeader(http.StatusNoContent)
		})
		r.With(ward).Get("/round", func(w http.ResponseWriter, req *http.Request) {
			rows, err := svc.Round(req.Context())
			if err != nil {
				writeErr(w, err)
				return
			}
			type dto struct {
				AdmissionID string `json:"admissionId"`
				PatientName string `json:"patientName"`
				MRN         string `json:"mrn"`
				Ward        string `json:"ward"`
				Bed         string `json:"bed"`
				Reason      string `json:"reason"`
				Status      string `json:"status"`
				AdmittedAt  string `json:"admittedAt"`
				DueNow      int    `json:"dueNow"`
				Overdue     int    `json:"overdue"`
			}
			out := make([]dto, len(rows))
			for i, x := range rows {
				out[i] = dto{x.AdmissionID, x.PatientName, x.MRN, x.Ward, x.Bed, x.Reason, x.Status,
					x.AdmittedAt.Format(time.RFC3339), x.DueNow, x.Overdue}
			}
			httpx.JSON(w, http.StatusOK, map[string]any{"patients": out})
		})
		r.With(ward).Get("/admissions/{id}/chart", func(w http.ResponseWriter, req *http.Request) {
			c, err := svc.Chart(req.Context(), chi.URLParam(req, "id"))
			if err != nil {
				writeErr(w, err)
				return
			}
			type doseDTO struct {
				ID           string `json:"id"`
				Drug         string `json:"drug"`
				Instructions string `json:"instructions,omitempty"`
				Frequency    string `json:"frequency"`
				Status       string `json:"status"`
				Note         string `json:"note,omitempty"`
				DueAt        string `json:"dueAt"`
				Overdue      bool   `json:"overdue"`
			}
			ds := make([]doseDTO, len(c.Doses))
			for i, d := range c.Doses {
				ds[i] = doseDTO{d.ID, d.Drug, d.Instructions, d.Frequency, d.Status, d.Note, d.DueAt.Format(time.RFC3339), d.Overdue}
			}
			httpx.JSON(w, http.StatusOK, map[string]any{"admissionId": c.AdmissionID, "encounterId": c.EncounterID,
				"patientId": c.PatientID, "patientName": c.PatientName, "mrn": c.MRN, "ward": c.Ward, "bed": c.Bed,
				"reason": c.Reason, "status": c.Status, "admittedAt": c.AdmittedAt.Format(time.RFC3339), "doses": ds})
		})
		r.With(mar).Post("/doses/{id}", func(w http.ResponseWriter, req *http.Request) {
			var body struct {
				Status string `json:"status"`
				Note   string `json:"note"`
			}
			if !httpx.Decode(w, req, &body) {
				return
			}
			if err := svc.RecordDose(req.Context(), chi.URLParam(req, "id"), body.Status, body.Note); err != nil {
				writeErr(w, err)
				return
			}
			w.WriteHeader(http.StatusNoContent)
		})
		dischargeJSON := func(w http.ResponseWriter, v DischargeView, status int) {
			var started string
			if v.StartedAt != nil {
				started = v.StartedAt.Format(time.RFC3339)
			}
			missing := v.Checklist.Missing()
			if missing == nil {
				missing = []string{}
			}
			httpx.JSON(w, status, map[string]any{"admissionId": v.AdmissionID, "status": v.Status, "startedAt": started,
				"summary": v.Summary, "signed": v.Signed, "takeHomeDone": v.Checklist.TakeHomeDone,
				"diagnosed": v.Checklist.Diagnosed, "billSettled": v.Checklist.BillSettled,
				"balancePesewas": v.BalancePesewas, "missing": missing})
		}
		r.With(ward).Get("/admissions/{id}/discharge", func(w http.ResponseWriter, req *http.Request) {
			v, err := svc.Discharge(req.Context(), chi.URLParam(req, "id"))
			if err != nil {
				writeErr(w, err)
				return
			}
			dischargeJSON(w, v, http.StatusOK)
		})
		r.With(discharge).Post("/admissions/{id}/discharge", func(w http.ResponseWriter, req *http.Request) {
			v, err := svc.StartDischarge(req.Context(), chi.URLParam(req, "id"))
			if err != nil {
				writeErr(w, err)
				return
			}
			dischargeJSON(w, v, http.StatusOK)
		})
		r.With(discharge).Post("/admissions/{id}/discharge/summary", func(w http.ResponseWriter, req *http.Request) {
			var body map[string]string
			if !httpx.Decode(w, req, &body) {
				return
			}
			if err := svc.SignSummary(req.Context(), chi.URLParam(req, "id"), body); err != nil {
				writeErr(w, err)
				return
			}
			w.WriteHeader(http.StatusNoContent)
		})
		// Nurses or pharmacists confirm take-home medicines.
		r.With(ward).Post("/admissions/{id}/discharge/take-home", func(w http.ResponseWriter, req *http.Request) {
			if err := svc.TakeHomeDone(req.Context(), chi.URLParam(req, "id")); err != nil {
				writeErr(w, err)
				return
			}
			w.WriteHeader(http.StatusNoContent)
		})
		r.With(ward).Post("/admissions/{id}/discharge/complete", func(w http.ResponseWriter, req *http.Request) {
			mins, err := svc.Complete(req.Context(), chi.URLParam(req, "id"))
			if ie := (*IncompleteError)(nil); errors.As(err, &ie) {
				httpx.JSON(w, http.StatusConflict, map[string]any{"error": ie.Error(), "missing": ie.Missing})
				return
			}
			if err != nil {
				writeErr(w, err)
				return
			}
			httpx.JSON(w, http.StatusOK, map[string]int{"dischargeMinutes": mins})
		})
	}
}

func writeErr(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, ErrInvalid), errors.Is(err, encounter.ErrInvalid):
		httpx.Error(w, http.StatusUnprocessableEntity, err.Error())
	case errors.Is(err, access.ErrNeedsBreakGlass):
		pid, _ := access.DeniedPatient(err)
		httpx.JSON(w, http.StatusForbidden, map[string]any{"error": err.Error(), "breakGlass": true, "patientId": pid})
	case errors.Is(err, ErrNotFound):
		httpx.Error(w, http.StatusNotFound, err.Error())
	case errors.Is(err, ErrState):
		httpx.Error(w, http.StatusConflict, err.Error())
	default:
		slog.Error("unhandled error", "err", err)
		httpx.Error(w, http.StatusInternalServerError, "internal error")
	}
}
