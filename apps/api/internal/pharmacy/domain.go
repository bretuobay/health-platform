// Package pharmacy dispenses prescriptions from stock batches (first-expiry,
// first-out) and watches stock levels and expiry.
package pharmacy

import (
	"errors"
	"fmt"
	"slices"
	"time"
)

var (
	ErrInvalid      = errors.New("invalid")
	ErrNotFound     = errors.New("not found")
	ErrState        = errors.New("invalid state")
	ErrInsufficient = errors.New("insufficient stock")
)

type Batch struct {
	ID, BatchNo string
	Expires     time.Time // date, UTC midnight
	Qty         int
}

func (b Batch) Expired(today time.Time) bool { return b.Expires.Before(today) }

type Allocation struct {
	BatchID, BatchNo string
	Qty              int
}

// AllocateFEFO takes stock from the batch that expires first, skipping expired
// batches. All-or-nothing: a partial allocation is an error, so a patient is
// never sent home with half a malaria course by accident.
func AllocateFEFO(batches []Batch, qty int, today time.Time) ([]Allocation, error) {
	if qty <= 0 {
		return nil, fmt.Errorf("%w: quantity must be positive", ErrInvalid)
	}
	usable := slices.DeleteFunc(slices.Clone(batches), func(b Batch) bool { return b.Expired(today) || b.Qty <= 0 })
	slices.SortStableFunc(usable, func(a, b Batch) int { return a.Expires.Compare(b.Expires) })
	var out []Allocation
	left := qty
	for _, b := range usable {
		if left == 0 {
			break
		}
		take := min(left, b.Qty)
		out = append(out, Allocation{BatchID: b.ID, BatchNo: b.BatchNo, Qty: take})
		left -= take
	}
	if left > 0 {
		return nil, fmt.Errorf("%w: need %d, %d usable in stock", ErrInsufficient, qty, qty-left)
	}
	return out, nil
}

type AlertKind string

const (
	AlertLow      AlertKind = "low_stock"
	AlertExpiring AlertKind = "expiring_soon"
	AlertExpired  AlertKind = "expired_on_shelf"
)

const expiryWarning = 60 * 24 * time.Hour // flag batches expiring within ~2 months

type StockStatus struct {
	Usable, Expired, Expiring int
	Reorder                   int
	Alerts                    []AlertKind
}

func Status(batches []Batch, reorder int, today time.Time) StockStatus {
	s := StockStatus{Reorder: reorder}
	for _, b := range batches {
		switch {
		case b.Qty <= 0:
		case b.Expired(today):
			s.Expired += b.Qty
		default:
			s.Usable += b.Qty
			if b.Expires.Sub(today) <= expiryWarning {
				s.Expiring += b.Qty
			}
		}
	}
	if reorder > 0 && s.Usable <= reorder {
		s.Alerts = append(s.Alerts, AlertLow)
	}
	if s.Expiring > 0 {
		s.Alerts = append(s.Alerts, AlertExpiring)
	}
	if s.Expired > 0 {
		s.Alerts = append(s.Alerts, AlertExpired) // must be quarantined, not dispensed
	}
	return s
}
