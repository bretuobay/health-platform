package reports

import (
	"encoding/csv"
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

func Routes(svc *Service) func(chi.Router) {
	return func(r chi.Router) {
		r.Use(auth.Require(tenant.PermReports))
		r.Get("/dashboard", func(w http.ResponseWriter, req *http.Request) {
			days, _ := strconv.Atoi(req.URL.Query().Get("days"))
			if days < 1 || days > 90 {
				days = 7
			}
			d, err := svc.Dashboard(req.Context(), days)
			if err != nil {
				slog.Error("dashboard", "err", err)
				httpx.Error(w, http.StatusInternalServerError, "internal error")
				return
			}
			type targetDTO struct {
				Key           string   `json:"key"`
				Label         string   `json:"label"`
				Unit          string   `json:"unit"`
				Value         *float64 `json:"value"`
				Goal          float64  `json:"goal"`
				LowerIsBetter bool     `json:"lowerIsBetter"`
				Met           *bool    `json:"met"`
			}
			ts := make([]targetDTO, len(d.Targets))
			for i, t := range d.Targets {
				ts[i] = targetDTO{t.Key, t.Label, t.Unit, t.Value, t.Goal, t.LowerIsBetter, t.Met()}
			}
			type dayDTO struct {
				Date          string   `json:"date"`
				Visits        int      `json:"visits"`
				Admissions    int      `json:"admissions"`
				Cash          int64    `json:"cashPesewas"`
				NHIS          int64    `json:"nhisPesewas"`
				Paid          int64    `json:"paidPesewas"`
				MedianWaitMin *float64 `json:"medianWaitMin"`
			}
			ds := make([]dayDTO, len(d.Days))
			for i, x := range d.Days {
				ds[i] = dayDTO{x.Date.Format(time.DateOnly), x.Visits, x.Admissions, x.CashPesewas, x.NHISPesewas, x.PaidPesewas, x.MedianWaitMin}
			}
			httpx.JSON(w, http.StatusOK, map[string]any{
				"from": d.From.Format(time.DateOnly), "to": d.To.Format(time.DateOnly), "targets": ts,
				"occupancy": map[string]int{"occupied": d.Occupancy.Occupied, "inService": d.Occupancy.InService},
				"counts":    d.Counts, "claimsByStatus": d.ClaimsBy, "days": ds,
				"revenue": map[string]int64{"cashPesewas": d.Revenue.Cash, "nhisPesewas": d.Revenue.NHIS, "collectedPesewas": d.Revenue.Collected},
			})
		})
		r.With(auth.RequireRecentMFA(15*time.Minute)).Get("/dhims2/opd-morbidity/{period}.csv", func(w http.ResponseWriter, req *http.Request) {
			period := chi.URLParam(req, "period")
			rows, facility, err := svc.Morbidity(req.Context(), period)
			if err != nil {
				httpx.Error(w, http.StatusUnprocessableEntity, "period must be YYYY-MM")
				return
			}
			w.Header().Set("Content-Type", "text/csv")
			w.Header().Set("Content-Disposition", fmt.Sprintf(`attachment; filename="dhims2-opd-morbidity-%s.csv"`, period))
			_ = csv.NewWriter(w).WriteAll(MorbidityCSV(facility, period, rows))
		})
	}
}
