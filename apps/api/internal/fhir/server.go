package fhir

import (
	"context"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/jackc/pgx/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/audit"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/consent"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/auth"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/db"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

type Server struct {
	Pool    *db.Pool
	BaseURL string // public FHIR base, for Bundle fullUrls
}

var errNotFound = errors.New("not found")

func write(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/fhir+json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

var errNoConsent = errors.New("patient has withdrawn consent to record sharing")

// query runs fn in a tenant transaction, enforces record-sharing consent and
// audits it as an export of the patient's data.
func (s *Server) query(ctx context.Context, patientID, what string, fn func(pgx.Tx) error) error {
	return s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		if patientID != "" {
			ok, err := consent.Allowed(ctx, tx, patientID, consent.RecordSharing)
			if err != nil {
				return err
			}
			if !ok {
				return errNoConsent
			}
		}
		if err := fn(tx); err != nil {
			return err
		}
		return audit.Record(ctx, tx, audit.Event{Action: audit.ActionExport, Resource: "fhir." + what, SubjectID: patientID})
	})
}

func (s *Server) patients(ctx context.Context, tx pgx.Tx, where string, args ...any) ([]R, error) {
	rows, err := tx.Query(ctx, `select id, mrn, given_name, other_names, family_name, sex, phone, coalesce(ghana_card, ''),
		coalesce(nhis_number, ''), birth_date, birth_date_estimated from patients where `+where, args...)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(r pgx.CollectableRow) (R, error) {
		var p PatientRow
		err := r.Scan(&p.ID, &p.MRN, &p.Given, &p.Other, &p.Family, &p.Sex, &p.Phone, &p.GhanaCard, &p.NHIS, &p.BirthDate, &p.Estimated)
		return Patient(p), err
	})
}

func (s *Server) Routes() func(chi.Router) {
	return func(r chi.Router) {
		r.Use(auth.Require(tenant.PermFHIR))
		r.Get("/metadata", func(w http.ResponseWriter, _ *http.Request) {
			types := []string{"Patient", "Encounter", "Condition", "Observation", "MedicationRequest"}
			res := make([]R, len(types))
			for i, t := range types {
				res[i] = R{"type": t, "interaction": []R{{"code": "read"}, {"code": "search-type"}}}
			}
			write(w, http.StatusOK, R{"resourceType": "CapabilityStatement", "status": "active", "kind": "instance",
				"fhirVersion": "4.0.1", "format": []string{"application/fhir+json"}, "date": time.Now().Format(time.DateOnly),
				"rest": []R{{"mode": "server", "resource": res}}})
		})
		r.Get("/Patient/{id}", func(w http.ResponseWriter, req *http.Request) {
			id := chi.URLParam(req, "id")
			var out []R
			err := s.query(req.Context(), id, "Patient", func(tx pgx.Tx) error {
				var err error
				out, err = s.patients(req.Context(), tx, "id = $1", id)
				if err == nil && len(out) == 0 {
					return errNotFound
				}
				return err
			})
			s.respond(w, err, func() any { return out[0] })
		})
		// identifier=system|value (Ghana Card, NHIS or MRN).
		r.Get("/Patient", func(w http.ResponseWriter, req *http.Request) {
			system, value, ok := strings.Cut(req.URL.Query().Get("identifier"), "|")
			col := map[string]string{SystemGhanaCard: "ghana_card", SystemNHIS: "nhis_number", SystemMRN: "mrn"}[system]
			if !ok || col == "" || value == "" {
				write(w, http.StatusBadRequest, OperationOutcome("invalid", "search by identifier=system|value (Ghana Card, NHIS or MRN)"))
				return
			}
			var out []R
			err := s.query(req.Context(), "", "Patient.search", func(tx pgx.Tx) error {
				var err error
				out, err = s.patients(req.Context(), tx, col+` = $1 and coalesce((select granted from consents c
					where c.patient_id = patients.id and c.purpose = 'record_sharing' order by recorded_at desc limit 1), true)`, value)
				return err
			})
			s.respond(w, err, func() any { return Bundle(s.BaseURL, out) })
		})
		search := func(kind string, fn func(context.Context, pgx.Tx, string, string) ([]R, error)) http.HandlerFunc {
			return func(w http.ResponseWriter, req *http.Request) {
				pid := strings.TrimPrefix(req.URL.Query().Get("patient"), "Patient/")
				if pid == "" {
					write(w, http.StatusBadRequest, OperationOutcome("required", "patient search parameter is required"))
					return
				}
				var out []R
				err := s.query(req.Context(), pid, kind, func(tx pgx.Tx) error {
					var err error
					out, err = fn(req.Context(), tx, pid, req.URL.Query().Get("category"))
					return err
				})
				s.respond(w, err, func() any { return Bundle(s.BaseURL, out) })
			}
		}
		r.Get("/Encounter", search("Encounter", encounters))
		r.Get("/Condition", search("Condition", conditions))
		r.Get("/Observation", search("Observation", observations))
		r.Get("/MedicationRequest", search("MedicationRequest", medications))
	}
}

func (s *Server) respond(w http.ResponseWriter, err error, body func() any) {
	switch {
	case errors.Is(err, errNoConsent):
		write(w, http.StatusForbidden, OperationOutcome("forbidden", errNoConsent.Error()))
	case errors.Is(err, errNotFound):
		write(w, http.StatusNotFound, OperationOutcome("not-found", "resource not found"))
	case err != nil:
		slog.Error("fhir", "err", err)
		write(w, http.StatusInternalServerError, OperationOutcome("exception", "internal error"))
	default:
		write(w, http.StatusOK, body())
	}
}

func encounters(ctx context.Context, tx pgx.Tx, pid, _ string) ([]R, error) {
	rows, err := tx.Query(ctx, `select id, patient_id, kind, status, opened_at, closed_at from encounters
		where patient_id = $1 order by opened_at desc limit 100`, pid)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(r pgx.CollectableRow) (R, error) {
		var e EncounterRow
		err := r.Scan(&e.ID, &e.PatientID, &e.Kind, &e.Status, &e.Start, &e.End)
		return Encounter(e), err
	})
}

func conditions(ctx context.Context, tx pgx.Tx, pid, _ string) ([]R, error) {
	rows, err := tx.Query(ctx, `select d.id, e.patient_id, d.encounter_id, d.icd10_code, c.title, d.is_primary, d.created_at
		from diagnoses d join encounters e on e.id = d.encounter_id join icd10_codes c on c.code = d.icd10_code
		where e.patient_id = $1 order by d.created_at desc limit 200`, pid)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(r pgx.CollectableRow) (R, error) {
		var c ConditionRow
		err := r.Scan(&c.ID, &c.PatientID, &c.EncounterID, &c.Code, &c.Title, &c.Primary, &c.Recorded)
		return Condition(c), err
	})
}

// observations: vitals and *verified* lab results only (unverified values never leave the hospital).
func observations(ctx context.Context, tx pgx.Tx, pid, category string) ([]R, error) {
	var out []R
	if category == "" || category == "vital-signs" {
		rows, err := tx.Query(ctx, `select v.id, e.patient_id, v.encounter_id, v.recorded_at, v.systolic, v.diastolic, v.pulse,
			v.resp_rate, v.spo2, v.temp_c::float8, v.weight_kg::float8
			from vitals v join encounters e on e.id = v.encounter_id where e.patient_id = $1 order by v.recorded_at desc limit 200`, pid)
		if err != nil {
			return nil, err
		}
		vs, err := pgx.CollectRows(rows, func(r pgx.CollectableRow) (VitalsRow, error) {
			var v VitalsRow
			err := r.Scan(&v.ID, &v.PatientID, &v.EncounterID, &v.At, &v.Systolic, &v.Diastolic, &v.Pulse, &v.RespRate, &v.SpO2,
				&v.TempC, &v.WeightKg)
			return v, err
		})
		if err != nil {
			return nil, err
		}
		for _, v := range vs {
			out = append(out, Vitals(v)...)
		}
	}
	if category == "" || category == "laboratory" {
		rows, err := tx.Query(ctx, `select r.id, o.patient_id, o.encounter_id, a.code, a.name, coalesce(a.unit, ''),
			coalesce(r.value_num::text, r.value_text, ''), r.flag, a.value_type = 'numeric', o.verified_at,
			a.ref_low::float8, a.ref_high::float8
			from lab_results r join orders o on o.id = r.order_id join lab_analytes a on a.id = r.analyte_id
			where o.patient_id = $1 and o.status = 'completed' and o.verified_at is not null
			order by o.verified_at desc limit 300`, pid)
		if err != nil {
			return nil, err
		}
		ls, err := pgx.CollectRows(rows, func(r pgx.CollectableRow) (R, error) {
			var l LabRow
			err := r.Scan(&l.ID, &l.PatientID, &l.EncounterID, &l.LOINC, &l.Name, &l.Unit, &l.Value, &l.Flag, &l.Numeric, &l.At,
				&l.RefLow, &l.RefHigh)
			return Lab(l), err
		})
		if err != nil {
			return nil, err
		}
		out = append(out, ls...)
	}
	return out, nil
}

func medications(ctx context.Context, tx pgx.Tx, pid, _ string) ([]R, error) {
	rows, err := tx.Query(ctx, `select o.id, o.patient_id, o.encounter_id, i.name, o.status, coalesce(o.instructions, ''),
		coalesce(o.frequency, ''), o.quantity, coalesce(o.duration_days, 0), o.ordered_at
		from orders o join catalog_items i on i.id = o.item_id where o.patient_id = $1 and o.kind = 'drug'
		order by o.ordered_at desc limit 200`, pid)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(r pgx.CollectableRow) (R, error) {
		var m MedicationRow
		err := r.Scan(&m.ID, &m.PatientID, &m.EncounterID, &m.Drug, &m.Status, &m.Instructions, &m.Frequency, &m.Quantity,
			&m.DurationDays, &m.Authored)
		return MedicationRequest(m), err
	})
}
