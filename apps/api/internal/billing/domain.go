// Package billing turns clinical orders into charges, bills and payments.
// It never calls the encounter context; it consumes encounter.order_placed.
package billing

import (
	"errors"
	"fmt"
)

// Pesewas is GHS × 100. All money is integer; formatting happens at the edge.
type Pesewas int64

func (p Pesewas) String() string { return fmt.Sprintf("GH₵%d.%02d", p/100, p%100) }

type Payer string

const (
	PayerCash Payer = "cash"
	PayerNHIS Payer = "nhis"
)

type Price struct {
	Cash Pesewas
	NHIS *Pesewas // nil: not covered by NHIS
}

// PriceFor picks the tariff. An NHIS patient pays cash for items NHIS does
// not cover; that split is what makes the bill and the claim both correct.
func PriceFor(p Price, encounterPayer Payer) (Pesewas, Payer) {
	if encounterPayer == PayerNHIS && p.NHIS != nil {
		return *p.NHIS, PayerNHIS
	}
	return p.Cash, PayerCash
}

type Charge struct {
	ID          string
	OrderID     string
	Description string
	Quantity    int
	Unit        Pesewas
	Amount      Pesewas
	Payer       Payer
}

type Method string

const (
	MethodCash Method = "cash"
	MethodMoMo Method = "momo"
	MethodCard Method = "card"
)

type PaymentStatus string

const (
	PaymentPending   PaymentStatus = "pending"
	PaymentSucceeded PaymentStatus = "succeeded"
	PaymentFailed    PaymentStatus = "failed"
)

type Payment struct {
	ID          string
	Amount      Pesewas
	Method      Method
	Provider    string
	ProviderRef string
	Status      PaymentStatus
}

// Bill is the encounter's financial position.
type Bill struct {
	EncounterID string
	Charges     []Charge
	Payments    []Payment
}

// PatientTotal is what the patient owes overall (cash-payer lines).
func (b Bill) PatientTotal() Pesewas { return b.sum(PayerCash) }

// NHISTotal is what will be claimed from NHIA.
func (b Bill) NHISTotal() Pesewas { return b.sum(PayerNHIS) }

func (b Bill) Paid() Pesewas {
	var t Pesewas
	for _, p := range b.Payments {
		if p.Status == PaymentSucceeded {
			t += p.Amount
		}
	}
	return t
}

func (b Bill) Balance() Pesewas { return b.PatientTotal() - b.Paid() }

func (b Bill) sum(payer Payer) Pesewas {
	var t Pesewas
	for _, c := range b.Charges {
		if c.Payer == payer {
			t += c.Amount
		}
	}
	return t
}

var (
	ErrInvalid  = errors.New("invalid")
	ErrNotFound = errors.New("not found")
)

// ValidatePayment rejects zero/negative amounts and overpayment.
func (b Bill) ValidatePayment(amount Pesewas) error {
	switch {
	case amount <= 0:
		return fmt.Errorf("%w: amount must be positive", ErrInvalid)
	case amount > b.Balance():
		return fmt.Errorf("%w: %s exceeds balance %s", ErrInvalid, amount, b.Balance())
	}
	return nil
}
