package patient

import (
	"context"
	"errors"
	"fmt"
	"strings"
	"time"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/audit"
)

// Store is the persistence port, valid for one tenant-scoped transaction.
type Store interface {
	Candidates(ctx context.Context, r Registration) ([]Patient, error)
	Search(ctx context.Context, q string, limit int) ([]Patient, error)
	Get(ctx context.Context, id ID) (Patient, error)
	Insert(ctx context.Context, r Registration, now time.Time) (Patient, error)
	Allergies(ctx context.Context, id ID) ([]Allergy, error)
	AddAllergy(ctx context.Context, id ID, a Allergy) error
	Audit(ctx context.Context, e audit.Event) error
}

// UnitOfWork runs fn atomically; audit rows commit or roll back with the work.
type UnitOfWork interface {
	InTx(ctx context.Context, fn func(Store) error) error
}

type Service struct {
	uow UnitOfWork
	now func() time.Time
}

func NewService(uow UnitOfWork, now func() time.Time) *Service { return &Service{uow: uow, now: now} }

// DuplicateError carries the matches so the UI can offer "use existing".
type DuplicateError struct{ Matches []Match }

func (e *DuplicateError) Error() string {
	return fmt.Sprintf("%d probable duplicate(s)", len(e.Matches))
}
func (e *DuplicateError) Unwrap() error { return ErrDuplicate }

// Register creates a patient unless a duplicate exists. A definite match
// (same Ghana Card / NHIS) always blocks; a probable match blocks unless the
// registrar explicitly confirms this is a new person.
func (s *Service) Register(ctx context.Context, r Registration, confirmNew bool) (Patient, error) {
	if err := r.Validate(s.now()); err != nil {
		return Patient{}, err
	}
	var out Patient
	err := s.uow.InTx(ctx, func(st Store) error {
		if r.ClientID != "" { // offline replay: already synced → same answer
			if p, err := st.Get(ctx, r.ClientID); err == nil {
				out = p
				return nil
			} else if !errors.Is(err, ErrNotFound) {
				return err
			}
		}
		cands, err := st.Candidates(ctx, r)
		if err != nil {
			return err
		}
		var blocking []Match
		for _, m := range RankMatches(r, cands) {
			if m.Strength == MatchDefinite || (m.Strength == MatchProbable && !confirmNew) {
				blocking = append(blocking, m)
			}
		}
		if len(blocking) > 0 {
			return &DuplicateError{Matches: blocking}
		}
		if out, err = st.Insert(ctx, r, s.now()); err != nil {
			return err
		}
		return st.Audit(ctx, audit.Event{Action: audit.ActionCreate, Resource: "patient", SubjectID: string(out.ID),
			Meta: map[string]any{"confirmed_new": confirmNew}})
	})
	return out, err
}

// Search finds patients by MRN, Ghana Card, NHIS, phone or name.
func (s *Service) Search(ctx context.Context, q string) ([]Patient, error) {
	q = strings.TrimSpace(q)
	if len([]rune(q)) < 3 {
		return nil, fmt.Errorf("%w: search needs at least 3 characters", ErrInvalid)
	}
	// Normalise identifiers so "0244 123 456" finds "+233244123456".
	if p, err := ParsePhone(q); err == nil {
		q = string(p)
	} else if g, err := ParseGhanaCardPIN(q); err == nil {
		q = string(g)
	}
	var out []Patient
	err := s.uow.InTx(ctx, func(st Store) error {
		var err error
		if out, err = st.Search(ctx, q, 20); err != nil {
			return err
		}
		return st.Audit(ctx, audit.Event{Action: audit.ActionSearch, Resource: "patient",
			Meta: map[string]any{"results": len(out)}}) // the query itself is PII: not logged
	})
	return out, err
}

func (s *Service) Get(ctx context.Context, id ID) (Patient, error) {
	var out Patient
	err := s.uow.InTx(ctx, func(st Store) error {
		var err error
		if out, err = st.Get(ctx, id); err != nil {
			return err
		}
		return st.Audit(ctx, audit.Event{Action: audit.ActionRead, Resource: "patient", SubjectID: string(id)})
	})
	if errors.Is(err, ErrNotFound) {
		return Patient{}, ErrNotFound
	}
	return out, err
}

// Allergy is matched against drug ingredients when prescribing.
type Allergy struct {
	Substance string
	Reaction  string
}

func (s *Service) Allergies(ctx context.Context, id ID) ([]Allergy, error) {
	var out []Allergy
	err := s.uow.InTx(ctx, func(st Store) error {
		var err error
		if out, err = st.Allergies(ctx, id); err != nil {
			return err
		}
		return st.Audit(ctx, audit.Event{Action: audit.ActionRead, Resource: "patient.allergies", SubjectID: string(id)})
	})
	return out, err
}

func (s *Service) AddAllergy(ctx context.Context, id ID, a Allergy) error {
	a.Substance = strings.ToLower(strings.TrimSpace(a.Substance))
	if a.Substance == "" {
		return fmt.Errorf("%w: substance required", ErrInvalid)
	}
	return s.uow.InTx(ctx, func(st Store) error {
		if err := st.AddAllergy(ctx, id, a); err != nil {
			return err
		}
		return st.Audit(ctx, audit.Event{Action: audit.ActionUpdate, Resource: "patient.allergies", SubjectID: string(id),
			Meta: map[string]any{"substance": a.Substance}})
	})
}
