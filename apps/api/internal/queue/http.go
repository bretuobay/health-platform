package queue

import (
	"encoding/json"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"time"

	"github.com/go-chi/chi/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/auth"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/httpx"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

type tokenDTO struct {
	ID           string `json:"id"`
	Number       string `json:"number"`
	PatientID    string `json:"patientId"` // staff-only API; public boards render name + number only
	PatientName  string `json:"patientName"`
	ServicePoint string `json:"servicePoint"`
	Priority     string `json:"priority"`
	Status       Status `json:"status"`
	Room         string `json:"room,omitempty"`
	IssuedAt     string `json:"issuedAt"`
}

var priorityNames = map[Priority]string{PriorityNormal: "normal", PriorityVulnerable: "vulnerable", PriorityEmergency: "emergency"}

func parsePriority(s string) Priority {
	for p, n := range priorityNames {
		if n == s {
			return p
		}
	}
	return PriorityNormal
}

func toDTO(t Token) tokenDTO {
	return tokenDTO{string(t.ID), t.Number, t.PatientID, t.PatientName, string(t.ServicePoint), priorityNames[t.Priority],
		t.Status, t.Room, t.IssuedAt.Format(time.RFC3339)}
}

type boardDTO struct {
	ServicePoint string       `json:"servicePoint"`
	NowServing   []tokenDTO   `json:"nowServing"`
	Waiting      []waitingDTO `json:"waiting"`
}

type waitingDTO struct {
	tokenDTO
	Position   int `json:"position"`
	ETAMinutes int `json:"etaMinutes"`
}

func boardToDTO(b Board) boardDTO {
	out := boardDTO{ServicePoint: string(b.ServicePoint), NowServing: []tokenDTO{}, Waiting: []waitingDTO{}}
	for _, t := range b.NowServing {
		out.NowServing = append(out.NowServing, toDTO(t))
	}
	for _, e := range b.Waiting {
		out.Waiting = append(out.Waiting, waitingDTO{toDTO(e.Token), e.Position, int(e.ETA.Minutes())})
	}
	return out
}

// Waker is notified when a board changes (Postgres LISTEN fan-out).
type Waker interface {
	Subscribe(key string) (<-chan struct{}, func())
}

func Routes(svc *Service, waker Waker) func(chi.Router) {
	return func(r chi.Router) {
		r.Use(auth.Require(tenant.PermQueueManage))
		r.Post("/tokens", func(w http.ResponseWriter, req *http.Request) {
			var body struct {
				PatientID    string `json:"patientId"`
				PatientName  string `json:"patientName"`
				ServicePoint string `json:"servicePoint"`
				Priority     string `json:"priority"`
			}
			if !httpx.Decode(w, req, &body) {
				return
			}
			t, err := svc.Issue(req.Context(), IssueCmd{body.PatientID, body.PatientName,
				ServicePoint(body.ServicePoint), parsePriority(body.Priority)})
			if err != nil {
				writeErr(w, err)
				return
			}
			httpx.JSON(w, http.StatusCreated, toDTO(t))
		})
		r.Post("/tokens/{id}/{status}", func(w http.ResponseWriter, req *http.Request) {
			t, err := svc.Transition(req.Context(), TokenID(chi.URLParam(req, "id")),
				Status(chi.URLParam(req, "status")), req.URL.Query().Get("room"))
			if err != nil {
				writeErr(w, err)
				return
			}
			httpx.JSON(w, http.StatusOK, toDTO(t))
		})
		r.Get("/boards/{sp}", func(w http.ResponseWriter, req *http.Request) {
			b, err := svc.Board(req.Context(), ServicePoint(chi.URLParam(req, "sp")))
			if err != nil {
				writeErr(w, err)
				return
			}
			httpx.JSON(w, http.StatusOK, boardToDTO(b))
		})
		// SSE stream: pushes a fresh board on every change, plus a 30s heartbeat.
		r.Get("/boards/{sp}/stream", func(w http.ResponseWriter, req *http.Request) {
			sp := ServicePoint(chi.URLParam(req, "sp"))
			p, _ := tenant.From(req.Context())
			flusher, ok := w.(http.Flusher)
			if !ok {
				httpx.Error(w, http.StatusInternalServerError, "streaming unsupported")
				return
			}
			wake, cancel := waker.Subscribe(fmt.Sprintf("%s/%s/%s", p.TenantID, p.FacilityID, sp))
			defer cancel()
			w.Header().Set("Content-Type", "text/event-stream")
			w.Header().Set("Cache-Control", "no-cache")
			send := func() bool {
				b, err := svc.Board(req.Context(), sp)
				if err != nil {
					return false
				}
				data, _ := json.Marshal(boardToDTO(b))
				fmt.Fprintf(w, "event: board\ndata: %s\n\n", data)
				flusher.Flush()
				return true
			}
			if !send() {
				return
			}
			heartbeat := time.NewTicker(30 * time.Second)
			defer heartbeat.Stop()
			for {
				select {
				case <-req.Context().Done():
					return
				case <-wake:
					if !send() {
						return
					}
				case <-heartbeat.C:
					fmt.Fprint(w, ": ping\n\n")
					flusher.Flush()
				}
			}
		})
	}
}

func writeErr(w http.ResponseWriter, err error) {
	switch {
	case errors.Is(err, ErrTransition):
		httpx.Error(w, http.StatusConflict, err.Error())
	case errors.Is(err, ErrNotFound):
		httpx.Error(w, http.StatusNotFound, err.Error())
	default:
		slog.Error("unhandled error", "err", err)
		httpx.Error(w, http.StatusInternalServerError, "internal error")
	}
}
