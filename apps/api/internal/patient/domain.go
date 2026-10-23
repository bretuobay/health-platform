// Package patient is the Master Patient Index bounded context.
package patient

import (
	"errors"
	"fmt"
	"regexp"
	"strings"
	"time"
	"unicode"
)

type ID string

// GhanaCardPIN is a validated NIA Ghana Card number, normalised to GHA-XXXXXXXXX-X.
type GhanaCardPIN string

var ghanaCardRe = regexp.MustCompile(`^GHA-?(\d{9})-?(\d)$`)

func ParseGhanaCardPIN(s string) (GhanaCardPIN, error) {
	m := ghanaCardRe.FindStringSubmatch(strings.ToUpper(strings.ReplaceAll(s, " ", "")))
	if m == nil {
		return "", fmt.Errorf("%w: ghana card must look like GHA-123456789-0", ErrInvalid)
	}
	return GhanaCardPIN("GHA-" + m[1] + "-" + m[2]), nil
}

// NHISNumber is a National Health Insurance Scheme membership number (8–10 digits).
type NHISNumber string

func ParseNHISNumber(s string) (NHISNumber, error) {
	d := digitsOnly(s)
	if len(d) < 8 || len(d) > 10 {
		return "", fmt.Errorf("%w: NHIS number must be 8–10 digits", ErrInvalid)
	}
	return NHISNumber(d), nil
}

// Phone is E.164. Local Ghana numbers (024…, 24…) are normalised to +233.
type Phone string

func ParsePhone(s string) (Phone, error) {
	d := digitsOnly(s)
	switch {
	case strings.HasPrefix(d, "233") && len(d) == 12:
	case strings.HasPrefix(d, "0") && len(d) == 10:
		d = "233" + d[1:]
	case len(d) == 9:
		d = "233" + d
	default:
		if strings.HasPrefix(strings.TrimSpace(s), "+") && len(d) >= 8 && len(d) <= 15 {
			return Phone("+" + d), nil // foreign number
		}
		return "", fmt.Errorf("%w: phone %q is not a valid number", ErrInvalid, s)
	}
	return Phone("+" + d), nil
}

type Sex string

const (
	SexFemale Sex = "female"
	SexMale   Sex = "male"
	SexOther  Sex = "other"
)

// BirthDate supports "estimated" DOBs: common for elderly patients without records.
type BirthDate struct {
	Date      time.Time
	Estimated bool
}

type Insurance struct {
	Payer     string // "NHIS" or HMO code
	MemberNo  string
	ExpiresAt *time.Time
}

type Patient struct {
	ID             ID
	MRN            string // facility-group medical record number, e.g. NKW-2026-000123
	GivenName      string
	OtherNames     string
	FamilyName     string
	Sex            Sex
	BirthDate      BirthDate
	Phone          Phone
	GhanaCard      GhanaCardPIN // optional
	NHIS           NHISNumber   // optional
	Insurance      []Insurance
	EmergencyName  string
	EmergencyPhone Phone
	Allergies      []string
	CreatedAt      time.Time
}

func (p Patient) FullName() string {
	return strings.Join(strings.Fields(p.GivenName+" "+p.OtherNames+" "+p.FamilyName), " ")
}

// Age in whole years at t.
func (p Patient) Age(t time.Time) int {
	y := t.Year() - p.BirthDate.Date.Year()
	if t.YearDay() < p.BirthDate.Date.YearDay() {
		y--
	}
	return y
}

var (
	ErrInvalid   = errors.New("invalid")
	ErrNotFound  = errors.New("patient not found")
	ErrDuplicate = errors.New("probable duplicate patient")
)

// Registration is the validated input for creating a patient.
type Registration struct {
	// ClientID is set by offline-capable clients (UUIDv7 generated on device),
	// making a replayed registration idempotent.
	ClientID                          ID
	GivenName, OtherNames, FamilyName string
	Sex                               Sex
	BirthDate                         BirthDate
	Phone                             Phone
	GhanaCard                         GhanaCardPIN
	NHIS                              NHISNumber
	EmergencyName                     string
	EmergencyPhone                    Phone
}

func (r Registration) Validate(now time.Time) error {
	var errs []error
	if strings.TrimSpace(r.GivenName) == "" || strings.TrimSpace(r.FamilyName) == "" {
		errs = append(errs, fmt.Errorf("%w: given and family name are required", ErrInvalid))
	}
	switch r.Sex {
	case SexFemale, SexMale, SexOther:
	default:
		errs = append(errs, fmt.Errorf("%w: sex", ErrInvalid))
	}
	if r.BirthDate.Date.IsZero() || r.BirthDate.Date.After(now) || now.Year()-r.BirthDate.Date.Year() > 130 {
		errs = append(errs, fmt.Errorf("%w: birth date", ErrInvalid))
	}
	if r.Phone == "" {
		errs = append(errs, fmt.Errorf("%w: phone is required for SMS queue updates", ErrInvalid))
	}
	return errors.Join(errs...)
}

func digitsOnly(s string) string {
	return strings.Map(func(r rune) rune {
		if unicode.IsDigit(r) {
			return r
		}
		return -1
	}, s)
}
