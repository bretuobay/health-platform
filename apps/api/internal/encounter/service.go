package encounter

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/audit"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

type Summary struct {
	Encounter Encounter
	Allergies []string
	Vitals    []Vitals
	Notes     []Note
	Diagnoses []Diagnosis
	Orders    []Order
}

type HistoryEntry struct {
	Encounter Encounter
	Diagnoses []Diagnosis
}

type Store interface {
	PatientContext(ctx context.Context, patientID string) (Payer, []string, error)
	FindByToken(ctx context.Context, tokenID string) (Encounter, bool, error)
	Insert(ctx context.Context, e Encounter) (Encounter, error)
	Get(ctx context.Context, id ID) (Encounter, error)
	InsertVitals(ctx context.Context, id ID, v Vitals) error
	InsertNote(ctx context.Context, id ID, n Note) (Note, error)
	AddDiagnosis(ctx context.Context, id ID, code string, primary bool) error
	Item(ctx context.Context, itemID string) (CatalogItem, error)
	ItemByCode(ctx context.Context, code string) (CatalogItem, bool, error)
	// Interactions returns known interactions between ingredient and the drugs
	// already ordered (and not cancelled) in this encounter.
	Interactions(ctx context.Context, id ID, ingredient string) ([]Interaction, error)
	InsertOrder(ctx context.Context, e Encounter, o Order) (Order, error)
	Summary(ctx context.Context, id ID) (Summary, error)
	History(ctx context.Context, patientID string, limit int) ([]HistoryEntry, error)
	SearchICD(ctx context.Context, q string, limit int) ([]Diagnosis, error)
	Catalog(ctx context.Context, kind OrderKind, q string, limit int) ([]CatalogItem, error)
	DiagnosisCount(ctx context.Context, id ID) (int, error)
	Close(ctx context.Context, id ID, by string, at time.Time) error
	Emit(ctx context.Context, typ string, payload any) error
	Audit(ctx context.Context, e audit.Event) error
}

type UnitOfWork interface {
	InTx(ctx context.Context, fn func(Store) error) error
}

type Service struct {
	uow UnitOfWork
	now func() time.Time
	// Gate enforces need-to-know on clinical-record reads (access.Service.Check).
	// Nil = open (tests, tools).
	Gate func(ctx context.Context, patientID string) error
}

func NewService(uow UnitOfWork, now func() time.Time) *Service { return &Service{uow: uow, now: now} }

// consultationCode is charged automatically when an OPD encounter opens.
const consultationCode = "CONS-GP"

type OpenCmd struct{ PatientID, TokenID string }

// Open starts (or resumes) the encounter for an OPD token and places the
// consultation order, so the visit is billable before the doctor types a word.
func (s *Service) Open(ctx context.Context, c OpenCmd) (Encounter, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return Encounter{}, err
	}
	var out Encounter
	err = s.uow.InTx(ctx, func(st Store) error {
		if c.TokenID != "" {
			if e, ok, err := st.FindByToken(ctx, c.TokenID); err != nil || ok {
				out = e
				return err
			}
		}
		payer, _, err := st.PatientContext(ctx, c.PatientID)
		if err != nil {
			return err
		}
		if out, err = st.Insert(ctx, Encounter{PatientID: c.PatientID, TokenID: c.TokenID, Payer: payer,
			Status: StatusOpen, ClinicianID: string(p.StaffID), OpenedAt: s.now()}); err != nil {
			return err
		}
		if item, ok, err := st.ItemByCode(ctx, consultationCode); err != nil {
			return err
		} else if ok {
			if _, err := s.placeOrder(ctx, st, out, Order{Item: item, Quantity: 1}, nil); err != nil {
				return err
			}
		}
		return st.Audit(ctx, audit.Event{Action: audit.ActionCreate, Resource: "encounter", SubjectID: c.PatientID,
			Meta: map[string]any{"encounter_id": out.ID}})
	})
	return out, err
}

func (s *Service) RecordVitals(ctx context.Context, id ID, v Vitals) ([]Flag, error) {
	if err := v.Validate(); err != nil {
		return nil, err
	}
	p, _ := tenant.From(ctx)
	v.RecordedAt, v.RecordedBy = s.now(), string(p.StaffID)
	return v.Flags(), s.write(ctx, id, "vitals", func(st Store, _ Encounter) error { return st.InsertVitals(ctx, id, v) })
}

func (s *Service) AddNote(ctx context.Context, id ID, template string, body map[string]string) (Note, error) {
	n := Note{Template: template, Body: body}
	if n.Template == "" {
		n.Template = "soap"
	}
	if err := n.Validate(); err != nil {
		return Note{}, err
	}
	p, _ := tenant.From(ctx)
	n.AuthorID, n.CreatedAt = string(p.StaffID), s.now()
	var out Note
	err := s.write(ctx, id, "note", func(st Store, _ Encounter) error {
		var err error
		out, err = st.InsertNote(ctx, id, n)
		return err
	})
	return out, err
}

func (s *Service) AddDiagnosis(ctx context.Context, id ID, code string, primary bool) error {
	if code == "" {
		return fmt.Errorf("%w: ICD-10 code required", ErrInvalid)
	}
	return s.write(ctx, id, "diagnosis", func(st Store, _ Encounter) error { return st.AddDiagnosis(ctx, id, code, primary) })
}

type OrderCmd struct {
	ItemID              string
	Quantity            int
	Instructions        string
	OverrideReason      string // allergy override
	InteractionOverride string // interaction acknowledgement
	Frequency           string // required for inpatient drugs (drives the MAR)
	DurationDays        int
}

var validFrequency = map[string]bool{"": true, "stat": true, "od": true, "bd": true, "tds": true, "qds": true, "prn": true}

func (s *Service) PlaceOrder(ctx context.Context, id ID, c OrderCmd) (Order, error) {
	if c.Quantity <= 0 {
		c.Quantity = 1
	}
	var out Order
	err := s.write(ctx, id, "order", func(st Store, e Encounter) error {
		item, err := st.Item(ctx, c.ItemID)
		if err != nil {
			return err
		}
		if !validFrequency[c.Frequency] {
			return fmt.Errorf("%w: unknown frequency %q", ErrInvalid, c.Frequency)
		}
		if e.Kind == "ipd" && item.Kind == KindDrug && c.Frequency == "" {
			return fmt.Errorf("%w: inpatient prescriptions need a frequency (od, bd, tds, qds, stat or prn)", ErrInvalid)
		}
		_, allergies, err := st.PatientContext(ctx, e.PatientID)
		if err != nil {
			return err
		}
		if item.Kind == KindDrug && item.Ingredient != "" {
			found, err := st.Interactions(ctx, id, item.Ingredient)
			if err != nil {
				return err
			}
			if err := CheckInteractions(item, found, c.InteractionOverride); err != nil {
				return err
			}
		}
		out, err = s.placeOrder(ctx, st, e, Order{Item: item, Quantity: c.Quantity, Instructions: c.Instructions,
			OverrideReason: c.OverrideReason, InteractionOverride: c.InteractionOverride,
			Frequency: c.Frequency, DurationDays: c.DurationDays}, allergies)
		return err
	})
	return out, err
}

// placeOrder is the single path every order takes: allergy check, insert,
// and the OrderPlaced event in the same transaction. No order without a charge.
func (s *Service) placeOrder(ctx context.Context, st Store, e Encounter, o Order, allergies []string) (Order, error) {
	if err := CheckAllergy(o.Item, allergies, o.OverrideReason); err != nil {
		return Order{}, err
	}
	p, _ := tenant.From(ctx)
	o.OrderedBy, o.OrderedAt, o.Status = string(p.StaffID), s.now(), "ordered"
	out, err := st.InsertOrder(ctx, e, o)
	if err != nil {
		return Order{}, err
	}
	if err := st.Emit(ctx, EventOrderPlaced, OrderPlaced{OrderID: out.ID, EncounterID: string(e.ID), EncounterKind: e.Kind,
		PatientID: e.PatientID, ItemID: o.Item.ID, Kind: o.Item.Kind, Quantity: o.Quantity, Frequency: o.Frequency,
		DurationDays: o.DurationDays, Payer: e.Payer, OrderedAt: o.OrderedAt}); err != nil {
		return Order{}, err
	}
	if o.OverrideReason != "" {
		if err := st.Audit(ctx, audit.Event{Action: audit.ActionUpdate, Resource: "allergy_override",
			SubjectID: e.PatientID, Reason: o.OverrideReason, Meta: map[string]any{"order_id": out.ID}}); err != nil {
			return Order{}, err
		}
	}
	if o.InteractionOverride != "" {
		if err := st.Audit(ctx, audit.Event{Action: audit.ActionUpdate, Resource: "interaction_override",
			SubjectID: e.PatientID, Reason: o.InteractionOverride, Meta: map[string]any{"order_id": out.ID}}); err != nil {
			return Order{}, err
		}
	}
	return out, nil
}

// write loads an open encounter, runs fn, and audits the change.
func (s *Service) write(ctx context.Context, id ID, what string, fn func(Store, Encounter) error) error {
	return s.uow.InTx(ctx, func(st Store) error {
		e, err := st.Get(ctx, id)
		if err != nil {
			return err
		}
		if e.Status != StatusOpen {
			return ErrClosed
		}
		if err := fn(st, e); err != nil {
			return err
		}
		return st.Audit(ctx, audit.Event{Action: audit.ActionUpdate, Resource: "encounter." + what, SubjectID: e.PatientID,
			Meta: map[string]any{"encounter_id": id}})
	})
}

// Close finishes the consultation. The queue learns via encounter.closed.
func (s *Service) Close(ctx context.Context, id ID) error {
	p, err := tenant.From(ctx)
	if err != nil {
		return err
	}
	return s.uow.InTx(ctx, func(st Store) error {
		e, err := st.Get(ctx, id)
		if err != nil {
			return err
		}
		n, err := st.DiagnosisCount(ctx, id)
		if err != nil {
			return err
		}
		if err := CanClose(e, n); err != nil {
			return err
		}
		if err := st.Close(ctx, id, string(p.StaffID), s.now()); err != nil {
			return err
		}
		if err := st.Emit(ctx, EventClosed, Closed{EncounterID: string(id), PatientID: e.PatientID, TokenID: e.TokenID}); err != nil {
			return err
		}
		return st.Audit(ctx, audit.Event{Action: audit.ActionUpdate, Resource: "encounter.close", SubjectID: e.PatientID,
			Meta: map[string]any{"encounter_id": id}})
	})
}

func (s *Service) Summary(ctx context.Context, id ID) (Summary, error) {
	var out Summary
	err := s.uow.InTx(ctx, func(st Store) error {
		var err error
		if out, err = st.Summary(ctx, id); err != nil {
			return err
		}
		if s.Gate != nil {
			if err := s.Gate(ctx, out.Encounter.PatientID); err != nil {
				return err
			}
		}
		return st.Audit(ctx, audit.Event{Action: audit.ActionRead, Resource: "encounter", SubjectID: out.Encounter.PatientID,
			Meta: map[string]any{"encounter_id": id}})
	})
	return out, err
}

func (s *Service) History(ctx context.Context, patientID string) ([]HistoryEntry, error) {
	if s.Gate != nil {
		if err := s.Gate(ctx, patientID); err != nil {
			return nil, err
		}
	}
	var out []HistoryEntry
	err := s.uow.InTx(ctx, func(st Store) error {
		var err error
		if out, err = st.History(ctx, patientID, 20); err != nil {
			return err
		}
		return st.Audit(ctx, audit.Event{Action: audit.ActionRead, Resource: "encounter.history", SubjectID: patientID})
	})
	return out, err
}

func (s *Service) SearchICD(ctx context.Context, q string) ([]Diagnosis, error) {
	var out []Diagnosis
	err := s.uow.InTx(ctx, func(st Store) error {
		var err error
		out, err = st.SearchICD(ctx, q, 15)
		return err
	})
	return out, err
}

func (s *Service) Catalog(ctx context.Context, kind OrderKind, q string) ([]CatalogItem, error) {
	var out []CatalogItem
	err := s.uow.InTx(ctx, func(st Store) error {
		var err error
		out, err = st.Catalog(ctx, kind, q, 30)
		return err
	})
	return out, err
}

// IsInteraction reports whether err is an interaction block.
func IsInteraction(err error) (*InteractionError, bool) {
	var i *InteractionError
	return i, errors.As(err, &i)
}

// IsAllergy reports whether err is an allergy block (for transport mapping).
func IsAllergy(err error) (*AllergyError, bool) {
	var a *AllergyError
	return a, errors.As(err, &a)
}
