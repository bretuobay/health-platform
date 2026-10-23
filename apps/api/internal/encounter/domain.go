// Package encounter is the clinical hub: an OPD visit with its vitals,
// notes, diagnoses and orders. Billing learns about orders only through
// outbox events, never by being called.
package encounter

import (
	"errors"
	"fmt"
	"strings"
	"time"
)

type ID string

type Payer string

const (
	PayerCash Payer = "cash"
	PayerNHIS Payer = "nhis"
)

type Status string

const (
	StatusOpen   Status = "open"
	StatusClosed Status = "closed"
)

type Encounter struct {
	ID          ID
	Kind        string // opd | ipd | emergency
	PatientID   string
	TokenID     string
	Payer       Payer
	Status      Status
	ClinicianID string
	OpenedAt    time.Time
}

var (
	ErrInvalid  = errors.New("invalid")
	ErrNotFound = errors.New("encounter not found")
	ErrClosed   = errors.New("encounter is closed")
)

// ── Vitals ────────────────────────────────────────────────────────────────

// Vitals uses pointers: an unmeasured value is absent, not zero.
type Vitals struct {
	ID                  string // optional client-generated UUID (offline sync)
	Systolic, Diastolic *int
	Pulse               *int
	TempC               *float64
	RespRate            *int
	SpO2                *int
	WeightKg            *float64
	RecordedAt          time.Time
	RecordedBy          string
}

type FlagLevel string

const (
	FlagWarning  FlagLevel = "warning"
	FlagCritical FlagLevel = "critical"
)

type Flag struct {
	Field   string    `json:"field"`
	Level   FlagLevel `json:"level"`
	Message string    `json:"message"`
}

// Validate rejects physiologically impossible values (typos like 1200 for 120),
// not abnormal ones: abnormal values are exactly what Flags is for.
func (v Vitals) Validate() error {
	var errs []error
	check := func(name string, val *int, lo, hi int) {
		if val != nil && (*val < lo || *val > hi) {
			errs = append(errs, fmt.Errorf("%w: %s %d outside %d–%d", ErrInvalid, name, *val, lo, hi))
		}
	}
	check("systolic", v.Systolic, 40, 300)
	check("diastolic", v.Diastolic, 20, 200)
	check("pulse", v.Pulse, 20, 250)
	check("respiratory rate", v.RespRate, 4, 80)
	check("SpO2", v.SpO2, 40, 100)
	if v.TempC != nil && (*v.TempC < 25 || *v.TempC > 45) {
		errs = append(errs, fmt.Errorf("%w: temperature %.1f°C outside 25–45", ErrInvalid, *v.TempC))
	}
	if v.WeightKg != nil && (*v.WeightKg <= 0 || *v.WeightKg > 400) {
		errs = append(errs, fmt.Errorf("%w: weight %.1f kg outside 0–400", ErrInvalid, *v.WeightKg))
	}
	if (v.Systolic == nil) != (v.Diastolic == nil) {
		errs = append(errs, fmt.Errorf("%w: blood pressure needs both systolic and diastolic", ErrInvalid))
	} else if v.Systolic != nil && *v.Diastolic >= *v.Systolic {
		errs = append(errs, fmt.Errorf("%w: diastolic must be below systolic", ErrInvalid))
	}
	return errors.Join(errs...)
}

// Flags highlights adult values that need attention. Paediatric ranges differ
// and come with age-banded rules later.
func (v Vitals) Flags() []Flag {
	var fs []Flag
	add := func(field string, lvl FlagLevel, msg string) { fs = append(fs, Flag{field, lvl, msg}) }
	if v.Systolic != nil && v.Diastolic != nil {
		switch s, d := *v.Systolic, *v.Diastolic; {
		case s >= 180 || d >= 120:
			add("bp", FlagCritical, fmt.Sprintf("BP %d/%d: hypertensive crisis range", s, d))
		case s >= 140 || d >= 90:
			add("bp", FlagWarning, fmt.Sprintf("BP %d/%d: raised", s, d))
		case s < 90:
			add("bp", FlagWarning, fmt.Sprintf("BP %d/%d: low", s, d))
		}
	}
	if t := v.TempC; t != nil {
		switch {
		case *t >= 39.5:
			add("temp", FlagCritical, fmt.Sprintf("Temp %.1f°C: high fever", *t))
		case *t >= 38:
			add("temp", FlagWarning, fmt.Sprintf("Temp %.1f°C: fever", *t))
		case *t < 35:
			add("temp", FlagCritical, fmt.Sprintf("Temp %.1f°C: hypothermia", *t))
		}
	}
	if s := v.SpO2; s != nil {
		switch {
		case *s < 90:
			add("spo2", FlagCritical, fmt.Sprintf("SpO₂ %d%%: hypoxia", *s))
		case *s < 94:
			add("spo2", FlagWarning, fmt.Sprintf("SpO₂ %d%%: low", *s))
		}
	}
	if p := v.Pulse; p != nil && (*p > 120 || *p < 50) {
		add("pulse", FlagWarning, fmt.Sprintf("Pulse %d bpm", *p))
	}
	if r := v.RespRate; r != nil && *r > 24 {
		add("resp", FlagWarning, fmt.Sprintf("Resp rate %d/min: raised", *r))
	}
	return fs
}

// ── Orders ────────────────────────────────────────────────────────────────

type OrderKind string

const (
	KindConsultation OrderKind = "consultation"
	KindLab          OrderKind = "lab"
	KindImaging      OrderKind = "imaging"
	KindDrug         OrderKind = "drug"
	KindProcedure    OrderKind = "procedure"
)

type CatalogItem struct {
	ID         string
	Kind       OrderKind
	Code, Name string
	Ingredient string
	Unit       string
}

// ResultView is a verified lab value as the clinician sees it (read model of the lab context).
type ResultView struct {
	Name, Value, Unit, Flag, RefRange string
}

type Order struct {
	ID                  string
	Results             []ResultView // lab orders, once verified
	Item                CatalogItem
	Quantity            int
	Instructions        string
	Status              string
	OverrideReason      string
	InteractionOverride string
	Frequency           string // inpatient drugs: stat|od|bd|tds|qds|prn
	DurationDays        int
	OrderedBy           string
	OrderedAt           time.Time
}

// AllergyError blocks a prescription that matches a recorded allergy.
type AllergyError struct{ Substance, Item string }

func (e *AllergyError) Error() string {
	return fmt.Sprintf("patient is allergic to %s (ordered %s)", e.Substance, e.Item)
}

// CheckAllergy matches a drug's active ingredient against recorded allergies.
// Override requires a written reason, which is stored on the order and audited.
func CheckAllergy(item CatalogItem, allergies []string, overrideReason string) error {
	if item.Kind != KindDrug || item.Ingredient == "" || strings.TrimSpace(overrideReason) != "" {
		return nil
	}
	ing := strings.ToLower(item.Ingredient)
	for _, a := range allergies {
		if a = strings.ToLower(strings.TrimSpace(a)); a != "" && (strings.Contains(ing, a) || strings.Contains(a, ing)) {
			return &AllergyError{Substance: a, Item: item.Name}
		}
	}
	return nil
}

// Interaction is a known pair between the new drug and one already prescribed.
type Interaction struct {
	With, Severity, Note string
}

// InteractionError blocks a prescription until the clinician acknowledges it.
type InteractionError struct {
	Item         string
	Interactions []Interaction
}

func (e *InteractionError) Error() string {
	return fmt.Sprintf("%s interacts with %d prescribed drug(s)", e.Item, len(e.Interactions))
}

// CheckInteractions decides whether known interactions block the order.
func CheckInteractions(item CatalogItem, found []Interaction, overrideReason string) error {
	if item.Kind != KindDrug || len(found) == 0 || strings.TrimSpace(overrideReason) != "" {
		return nil
	}
	return &InteractionError{Item: item.Name, Interactions: found}
}

// OrderPlaced is the outbox payload billing consumes. Treat it as a public contract.
type OrderPlaced struct {
	OrderID       string    `json:"orderId"`
	EncounterID   string    `json:"encounterId"`
	EncounterKind string    `json:"encounterKind"`
	PatientID     string    `json:"patientId"`
	ItemID        string    `json:"itemId"`
	Kind          OrderKind `json:"kind"`
	Quantity      int       `json:"quantity"`
	Frequency     string    `json:"frequency,omitempty"`
	DurationDays  int       `json:"durationDays,omitempty"`
	Payer         Payer     `json:"payer"`
	OrderedAt     time.Time `json:"orderedAt"`
}

const EventOrderPlaced = "encounter.order_placed"

// Closed is emitted when the clinician finishes; queue marks the token done.
type Closed struct {
	EncounterID string `json:"encounterId"`
	PatientID   string `json:"patientId"`
	TokenID     string `json:"tokenId,omitempty"`
}

const EventClosed = "encounter.closed"

// CanClose enforces the minimum record for a billable, claimable visit:
// NHIS claims are rejected without a diagnosis.
func CanClose(e Encounter, diagnoses int) error {
	switch {
	case e.Status != StatusOpen:
		return ErrClosed
	case diagnoses == 0:
		return fmt.Errorf("%w: add a diagnosis before finishing the consultation", ErrInvalid)
	}
	return nil
}

// ── Notes & diagnoses ────────────────────────────────────────────────────

// SOAP is the default note template; hospitals add templates as data later.
type Note struct {
	ID        string
	Template  string
	Body      map[string]string
	AuthorID  string
	CreatedAt time.Time
}

func (n Note) Validate() error {
	for _, v := range n.Body {
		if strings.TrimSpace(v) != "" {
			return nil
		}
	}
	return fmt.Errorf("%w: note is empty", ErrInvalid)
}

type Diagnosis struct {
	Code, Title string
	Primary     bool
}
