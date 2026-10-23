package patient

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/audit"
)

func TestParsePhone(t *testing.T) {
	for in, want := range map[string]Phone{
		"0244 123 456":     "+233244123456",
		"244123456":        "+233244123456",
		"+233 24 412 3456": "+233244123456",
		"+44 7700 900123":  "+447700900123",
	} {
		got, err := ParsePhone(in)
		if err != nil || got != want {
			t.Errorf("ParsePhone(%q) = %q, %v; want %q", in, got, err, want)
		}
	}
	if _, err := ParsePhone("12345"); !errors.Is(err, ErrInvalid) {
		t.Errorf("expected ErrInvalid for short number")
	}
}

func TestParseGhanaCardPIN(t *testing.T) {
	for _, in := range []string{"GHA-123456789-0", "gha1234567890", "GHA 123456789 0"} {
		if got, err := ParseGhanaCardPIN(in); err != nil || got != "GHA-123456789-0" {
			t.Errorf("ParseGhanaCardPIN(%q) = %q, %v", in, got, err)
		}
	}
	if _, err := ParseGhanaCardPIN("GHA-12345-0"); err == nil {
		t.Error("expected error for short PIN")
	}
}

var dob = time.Date(1988, 3, 14, 0, 0, 0, 0, time.UTC)

func existing() Patient {
	return Patient{ID: "p1", GivenName: "Ama", OtherNames: "Serwaa", FamilyName: "Mensah",
		BirthDate: BirthDate{Date: dob}, Phone: "+233244123456", GhanaCard: "GHA-123456789-0"}
}

func TestScoreMatch(t *testing.T) {
	cases := []struct {
		name string
		reg  Registration
		want MatchStrength
		ok   bool
	}{
		{"same ghana card", Registration{GivenName: "X", FamilyName: "Y", GhanaCard: "GHA-123456789-0"}, MatchDefinite, true},
		{"swapped name order, same dob", Registration{GivenName: "Mensah", OtherNames: "Ama", FamilyName: "Serwaa",
			BirthDate: BirthDate{Date: dob}}, MatchProbable, true},
		{"spelling drift, same phone", Registration{GivenName: "Amma", OtherNames: "Serwa", FamilyName: "Mensah",
			Phone: "+233244123456", BirthDate: BirthDate{Date: dob.AddDate(5, 0, 0)}}, MatchProbable, true},
		{"family member on shared phone", Registration{GivenName: "Kofi", FamilyName: "Boateng",
			Phone: "+233244123456", BirthDate: BirthDate{Date: dob.AddDate(20, 0, 0)}}, "", false},
		{"estimated dob, elderly", Registration{GivenName: "Ama", OtherNames: "Serwaa", FamilyName: "Mensah",
			BirthDate: BirthDate{Date: dob.AddDate(1, 0, 0), Estimated: true}}, MatchPossible, true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			m, ok := ScoreMatch(tc.reg, existing())
			if ok != tc.ok || m.Strength != tc.want {
				t.Fatalf("got %v %q (score %.2f, %v); want %v %q", ok, m.Strength, m.Score, m.Reasons, tc.ok, tc.want)
			}
		})
	}
}

// fakeUoW is an in-memory Store for use-case tests.
type fakeUoW struct {
	patients []Patient
	audits   []audit.Event
}

func (f *fakeUoW) InTx(_ context.Context, fn func(Store) error) error { return fn(f) }
func (f *fakeUoW) Candidates(context.Context, Registration) ([]Patient, error) {
	return f.patients, nil
}
func (f *fakeUoW) Search(context.Context, string, int) ([]Patient, error) { return f.patients, nil }
func (f *fakeUoW) Get(_ context.Context, id ID) (Patient, error) {
	for _, p := range f.patients {
		if p.ID == id {
			return p, nil
		}
	}
	return Patient{}, ErrNotFound
}
func (f *fakeUoW) Insert(_ context.Context, r Registration, now time.Time) (Patient, error) {
	p := Patient{ID: "new", GivenName: r.GivenName, FamilyName: r.FamilyName, BirthDate: r.BirthDate, CreatedAt: now}
	f.patients = append(f.patients, p)
	return p, nil
}
func (f *fakeUoW) Allergies(context.Context, ID) ([]Allergy, error) { return nil, nil }
func (f *fakeUoW) AddAllergy(context.Context, ID, Allergy) error    { return nil }
func (f *fakeUoW) Audit(_ context.Context, e audit.Event) error {
	f.audits = append(f.audits, e)
	return nil
}

func TestRegister(t *testing.T) {
	now := func() time.Time { return time.Date(2026, 10, 23, 9, 0, 0, 0, time.UTC) }
	probable := Registration{GivenName: "Ama", OtherNames: "Serwaa", FamilyName: "Mensah", Sex: SexFemale,
		BirthDate: BirthDate{Date: dob}, Phone: "+233200000000"}

	uow := &fakeUoW{patients: []Patient{existing()}}
	svc := NewService(uow, now)
	if _, err := svc.Register(context.Background(), probable, false); !errors.Is(err, ErrDuplicate) {
		t.Fatalf("want ErrDuplicate, got %v", err)
	}
	if _, err := svc.Register(context.Background(), probable, true); err != nil {
		t.Fatalf("confirmNew should allow a probable match: %v", err)
	}
	if len(uow.audits) != 1 || uow.audits[0].Action != audit.ActionCreate {
		t.Fatalf("expected one create audit, got %+v", uow.audits)
	}

	definite := probable
	definite.GhanaCard = "GHA-123456789-0"
	if _, err := svc.Register(context.Background(), definite, true); !errors.Is(err, ErrDuplicate) {
		t.Fatal("a Ghana Card match must block even with confirmNew")
	}
}
