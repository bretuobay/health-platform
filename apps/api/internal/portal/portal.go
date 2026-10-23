// Package portal is the patient-facing API behind the patient app. A patient
// signs in with their phone; everyone registered with that phone is one of
// their profiles (Ghanaian families commonly share one phone). Patients see
// verified results only, and only their own profiles.
package portal

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/jackc/pgx/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/access"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/audit"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/billing"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/patient"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/auth"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/db"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/httpx"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/queue"
)

var ErrForbidden = errors.New("not your profile")

// Middleware authenticates a patient. The IdP subject is "patient:+233…" in
// dev; with Neon Auth / Better Auth phone OTP the verified phone claim maps
// here instead. The hospital group comes from the app's X-Nkwa-Tenant header.
func Middleware(v auth.Verifier, pool *db.Pool) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			raw, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
			if !ok {
				httpx.Error(w, http.StatusUnauthorized, "missing bearer token")
				return
			}
			id, err := v.Verify(r.Context(), raw)
			phoneRaw, isPatient := strings.CutPrefix(id.Subject, "patient:")
			if err != nil || !isPatient {
				httpx.Error(w, http.StatusUnauthorized, "not a patient session")
				return
			}
			phone, err := patient.ParsePhone(phoneRaw)
			if err != nil {
				httpx.Error(w, http.StatusUnauthorized, "invalid phone in session")
				return
			}
			tid := r.Header.Get("X-Nkwa-Tenant")
			var exists bool
			if err := pool.QueryRow(r.Context(), `select exists(select 1 from tenants where id::text = $1)`, tid).Scan(&exists); err != nil || !exists {
				httpx.Error(w, http.StatusBadRequest, "unknown hospital (X-Nkwa-Tenant)")
				return
			}
			p := tenant.Principal{TenantID: tenant.TenantID(tid), PatientPhone: string(phone)}
			next.ServeHTTP(w, r.WithContext(tenant.With(r.Context(), p)))
		})
	}
}

type Service struct {
	Pool    *db.Pool
	Billing *billing.Service
	Queue   *queue.Service
	Access  *access.Service
}

// guarded runs h only if the profile belongs to the signed-in phone.
func (s *Service) guarded(h func(http.ResponseWriter, *http.Request, string)) http.HandlerFunc {
	return func(w http.ResponseWriter, req *http.Request) {
		pid := chi.URLParam(req, "id")
		if err := s.Pool.InTx(req.Context(), func(tx pgx.Tx) error { return guard(req.Context(), tx, pid) }); err != nil {
			reply(w, err, nil)
			return
		}
		h(w, req, pid)
	}
}

// guard ensures the profile belongs to the signed-in phone.
func guard(ctx context.Context, tx pgx.Tx, patientID string) error {
	p, err := tenant.From(ctx)
	if err != nil {
		return err
	}
	var ok bool
	if err := tx.QueryRow(ctx, `select exists(select 1 from patients where id::text = $1 and phone = $2)`,
		patientID, p.PatientPhone).Scan(&ok); err != nil {
		return err
	}
	if !ok {
		return ErrForbidden
	}
	return nil
}

func (s *Service) read(ctx context.Context, patientID, what string, fn func(pgx.Tx) error) error {
	return s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		if err := guard(ctx, tx, patientID); err != nil {
			return err
		}
		if err := fn(tx); err != nil {
			return err
		}
		return audit.Record(ctx, tx, audit.Event{Action: audit.ActionRead, Resource: "portal." + what, SubjectID: patientID})
	})
}

func Routes(s *Service) func(chi.Router) {
	return func(r chi.Router) {
		r.Get("/profiles", func(w http.ResponseWriter, req *http.Request) {
			p, _ := tenant.From(req.Context())
			type dto struct {
				ID        string `json:"id"`
				MRN       string `json:"mrn"`
				Name      string `json:"name"`
				Sex       string `json:"sex"`
				BirthDate string `json:"birthDate"`
				NHIS      bool   `json:"nhis"`
			}
			var out []dto
			err := s.Pool.InTx(req.Context(), func(tx pgx.Tx) error {
				rows, err := tx.Query(req.Context(), `select id, mrn, given_name || ' ' || family_name, sex, birth_date, nhis_number is not null
					from patients where phone = $1 order by birth_date`, p.PatientPhone)
				if err != nil {
					return err
				}
				out, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (dto, error) {
					var d dto
					var dob time.Time
					err := r.Scan(&d.ID, &d.MRN, &d.Name, &d.Sex, &dob, &d.NHIS)
					d.BirthDate = dob.Format(time.DateOnly)
					return d, err
				})
				if err != nil {
					return err
				}
				return audit.Record(req.Context(), tx, audit.Event{Action: audit.ActionRead, Resource: "portal.profiles",
					Meta: map[string]any{"profiles": len(out)}})
			})
			if out == nil {
				out = []dto{}
			}
			reply(w, err, map[string]any{"profiles": out})
		})

		r.Get("/profiles/{id}/visits", func(w http.ResponseWriter, req *http.Request) {
			pid := chi.URLParam(req, "id")
			type dto struct {
				ID        string   `json:"id"`
				Kind      string   `json:"kind"`
				Facility  string   `json:"facility"`
				Date      string   `json:"date"`
				Status    string   `json:"status"`
				Diagnoses []string `json:"diagnoses"`
			}
			out := []dto{}
			err := s.read(req.Context(), pid, "visits", func(tx pgx.Tx) error {
				rows, err := tx.Query(req.Context(), `select e.id, e.kind, f.name, e.opened_at, e.status,
					coalesce((select array_agg(c.title order by d.is_primary desc) from diagnoses d join icd10_codes c on c.code = d.icd10_code
					          where d.encounter_id = e.id), '{}')
					from encounters e join facilities f on f.id = e.facility_id where e.patient_id = $1 order by e.opened_at desc limit 50`, pid)
				if err != nil {
					return err
				}
				out, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (dto, error) {
					var d dto
					var at time.Time
					err := r.Scan(&d.ID, &d.Kind, &d.Facility, &at, &d.Status, &d.Diagnoses)
					d.Date = at.Format(time.RFC3339)
					return d, err
				})
				return err
			})
			reply(w, err, map[string]any{"visits": out})
		})

		r.Get("/profiles/{id}/results", func(w http.ResponseWriter, req *http.Request) {
			pid := chi.URLParam(req, "id")
			type line struct {
				Name     string `json:"name"`
				Value    string `json:"value"`
				Unit     string `json:"unit,omitempty"`
				Flag     string `json:"flag"`
				RefRange string `json:"refRange,omitempty"`
			}
			type dto struct {
				OrderID  string `json:"orderId"`
				Test     string `json:"test"`
				Verified string `json:"verifiedAt"`
				Lines    []line `json:"lines"`
			}
			out := []dto{}
			err := s.read(req.Context(), pid, "results", func(tx pgx.Tx) error {
				rows, err := tx.Query(req.Context(), `select o.id, i.name, o.verified_at, a.name, coalesce(r.value_num::text, r.value_text, ''),
					coalesce(a.unit, ''), r.flag, case when a.ref_low is not null then a.ref_low::text || '–' || a.ref_high::text else '' end
					from orders o join catalog_items i on i.id = o.item_id join lab_results r on r.order_id = o.id
					join lab_analytes a on a.id = r.analyte_id
					where o.patient_id = $1 and o.status = 'completed' and o.verified_at is not null
					order by o.verified_at desc, a.sort limit 300`, pid)
				if err != nil {
					return err
				}
				defer rows.Close()
				idx := map[string]int{}
				for rows.Next() {
					var oid, test, name, val, unit, flag, rr string
					var at time.Time
					if err := rows.Scan(&oid, &test, &at, &name, &val, &unit, &flag, &rr); err != nil {
						return err
					}
					i, ok := idx[oid]
					if !ok {
						i = len(out)
						idx[oid] = i
						out = append(out, dto{OrderID: oid, Test: test, Verified: at.Format(time.RFC3339)})
					}
					out[i].Lines = append(out[i].Lines, line{name, val, unit, flag, rr})
				}
				return rows.Err()
			})
			reply(w, err, map[string]any{"results": out})
		})

		r.Get("/profiles/{id}/prescriptions", func(w http.ResponseWriter, req *http.Request) {
			pid := chi.URLParam(req, "id")
			type dto struct {
				Drug         string `json:"drug"`
				Instructions string `json:"instructions,omitempty"`
				Frequency    string `json:"frequency,omitempty"`
				Quantity     int    `json:"quantity"`
				Status       string `json:"status"`
				Date         string `json:"date"`
			}
			out := []dto{}
			err := s.read(req.Context(), pid, "prescriptions", func(tx pgx.Tx) error {
				rows, err := tx.Query(req.Context(), `select i.name, coalesce(o.instructions, ''), coalesce(o.frequency, ''), o.quantity,
					case when o.status = 'completed' then 'dispensed' else 'to collect' end, o.ordered_at
					from orders o join catalog_items i on i.id = o.item_id where o.patient_id = $1 and o.kind = 'drug'
					order by o.ordered_at desc limit 100`, pid)
				if err != nil {
					return err
				}
				out, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (dto, error) {
					var d dto
					var at time.Time
					err := r.Scan(&d.Drug, &d.Instructions, &d.Frequency, &d.Quantity, &d.Status, &at)
					d.Date = at.Format(time.RFC3339)
					return d, err
				})
				return err
			})
			reply(w, err, map[string]any{"prescriptions": out})
		})

		r.Get("/profiles/{id}/bills", func(w http.ResponseWriter, req *http.Request) {
			pid := chi.URLParam(req, "id")
			type lineDTO struct {
				Description string `json:"description"`
				Amount      int64  `json:"amountPesewas"`
				Payer       string `json:"payer"`
			}
			type dto struct {
				EncounterID string    `json:"encounterId"`
				Date        string    `json:"date"`
				Lines       []lineDTO `json:"lines"`
				Balance     int64     `json:"balancePesewas"`
				NHIS        int64     `json:"nhisPesewas"`
			}
			out := []dto{}
			err := s.read(req.Context(), pid, "bills", func(tx pgx.Tx) error {
				rows, err := tx.Query(req.Context(), `select id, opened_at from encounters where patient_id = $1 order by opened_at desc limit 20`, pid)
				if err != nil {
					return err
				}
				type enc struct {
					id string
					at time.Time
				}
				es, err := pgx.CollectRows(rows, func(r pgx.CollectableRow) (enc, error) {
					var e enc
					err := r.Scan(&e.id, &e.at)
					return e, err
				})
				if err != nil {
					return err
				}
				for _, e := range es {
					b, err := billing.LoadBill(req.Context(), tx, e.id)
					if err != nil {
						return err
					}
					if len(b.Charges) == 0 {
						continue
					}
					d := dto{EncounterID: e.id, Date: e.at.Format(time.RFC3339), Balance: int64(b.Balance()), NHIS: int64(b.NHISTotal())}
					for _, c := range b.Charges {
						d.Lines = append(d.Lines, lineDTO{c.Description, int64(c.Amount), string(c.Payer)})
					}
					out = append(out, d)
				}
				return nil
			})
			reply(w, err, map[string]any{"bills": out})
		})

		r.Post("/profiles/{id}/bills/{enc}/pay", func(w http.ResponseWriter, req *http.Request) {
			pid, enc := chi.URLParam(req, "id"), chi.URLParam(req, "enc")
			var body struct {
				Amount  billing.Pesewas `json:"amountPesewas"`
				Phone   string          `json:"phone"`
				Network string          `json:"network"`
			}
			if !httpx.Decode(w, req, &body) {
				return
			}
			// The encounter must belong to one of this phone's profiles.
			err := s.Pool.InTx(req.Context(), func(tx pgx.Tx) error {
				if err := guard(req.Context(), tx, pid); err != nil {
					return err
				}
				var ok bool
				if err := tx.QueryRow(req.Context(), `select exists(select 1 from encounters where id::text = $1 and patient_id::text = $2)`,
					enc, pid).Scan(&ok); err != nil || !ok {
					return ErrForbidden
				}
				return nil
			})
			if err != nil {
				reply(w, err, nil)
				return
			}
			p, msg, err := s.Billing.Pay(req.Context(), billing.PayCmd{EncounterID: enc, Amount: body.Amount,
				Method: billing.MethodMoMo, Phone: body.Phone, Network: body.Network})
			if errors.Is(err, billing.ErrInvalid) {
				httpx.Error(w, http.StatusUnprocessableEntity, err.Error())
				return
			}
			reply(w, err, map[string]any{"status": p.Status, "reference": p.ProviderRef, "message": msg})
		})

		r.Get("/profiles/{id}/consents", s.guarded(func(w http.ResponseWriter, req *http.Request, pid string) {
			access.ConsentGet(s.Access, w, req, pid)
		}))
		r.Post("/profiles/{id}/consents", s.guarded(func(w http.ResponseWriter, req *http.Request, pid string) {
			access.ConsentSet(s.Access, w, req, pid, "patient_app")
		}))
		// Right of access: who at the hospital looked at this record.
		r.Get("/profiles/{id}/access-log", s.guarded(func(w http.ResponseWriter, req *http.Request, pid string) {
			access.AccessLogHandler(s.Access, w, req, pid)
		}))

		// Live queue position for today's token (polling; staff screens use SSE).
		r.Get("/profiles/{id}/queue", func(w http.ResponseWriter, req *http.Request) {
			pid := chi.URLParam(req, "id")
			var tokenID, number, sp, status, facility string
			var room *string
			err := s.read(req.Context(), pid, "queue", func(tx pgx.Tx) error {
				err := tx.QueryRow(req.Context(), `select id, number, service_point, status, room, facility_id from queue_tokens
					where patient_id = $1 and issued_at >= current_date and status in ('waiting','called','in_consult')
					order by issued_at desc limit 1`, pid).Scan(&tokenID, &number, &sp, &status, &room, &facility)
				if errors.Is(err, pgx.ErrNoRows) {
					return nil
				}
				return err
			})
			if err != nil || tokenID == "" {
				reply(w, err, map[string]any{"active": false})
				return
			}
			pr, _ := tenant.From(req.Context())
			pr.FacilityID = tenant.FacilityID(facility)
			b, err := s.Queue.Board(tenant.With(req.Context(), pr), queue.ServicePoint(sp))
			if err != nil {
				reply(w, err, nil)
				return
			}
			res := map[string]any{"active": true, "number": number, "servicePoint": sp, "status": status, "room": room}
			for _, e := range b.Waiting {
				if string(e.Token.ID) == tokenID {
					res["position"], res["etaMinutes"] = e.Position, int(e.ETA.Minutes())
				}
			}
			if len(b.NowServing) > 0 {
				res["nowServing"] = b.NowServing[0].Number
			}
			reply(w, nil, res)
		})
	}
}

func reply(w http.ResponseWriter, err error, body any) {
	switch {
	case errors.Is(err, ErrForbidden):
		httpx.Error(w, http.StatusForbidden, ErrForbidden.Error())
	case err != nil:
		slog.Error("portal", "err", fmt.Sprint(err))
		httpx.Error(w, http.StatusInternalServerError, "internal error")
	default:
		httpx.JSON(w, http.StatusOK, body)
	}
}
