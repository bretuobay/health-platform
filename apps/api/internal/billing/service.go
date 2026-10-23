package billing

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/audit"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/db"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/outbox"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

// orderPlaced mirrors encounter.OrderPlaced. Billing owns its own copy of the
// contract instead of importing the encounter package.
type orderPlaced struct {
	OrderID     string `json:"orderId"`
	EncounterID string `json:"encounterId"`
	PatientID   string `json:"patientId"`
	ItemID      string `json:"itemId"`
	Quantity    int    `json:"quantity"`
	Payer       Payer  `json:"payer"`
}

// HandleOrderPlaced is the outbox consumer: one charge per order, idempotent
// (redelivery hits the unique order_id and does nothing).
func HandleOrderPlaced(ctx context.Context, tx pgx.Tx, e outbox.Event) error {
	var ev orderPlaced
	if err := json.Unmarshal(e.Payload, &ev); err != nil {
		return fmt.Errorf("billing: bad payload: %w", err)
	}
	var name string
	var price Price
	if err := tx.QueryRow(ctx, `select name, price_cash_pesewas, price_nhis_pesewas from catalog_items where id = $1`,
		ev.ItemID).Scan(&name, &price.Cash, &price.NHIS); err != nil {
		return fmt.Errorf("billing: price lookup: %w", err)
	}
	unit, payer := PriceFor(price, ev.Payer)
	_, err := tx.Exec(ctx, `insert into charges (tenant_id, encounter_id, patient_id, order_id, item_id, description,
		quantity, unit_pesewas, amount_pesewas, payer) values ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)
		on conflict (order_id) do nothing`,
		e.TenantID, ev.EncounterID, ev.PatientID, ev.OrderID, ev.ItemID, name, ev.Quantity, unit,
		unit*Pesewas(ev.Quantity), payer)
	return err
}

type Service struct {
	Pool     *db.Pool
	Provider Provider
}

func (s *Service) Bill(ctx context.Context, encounterID string) (Bill, error) {
	var b Bill
	err := s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		var err error
		if b, err = loadBill(ctx, tx, encounterID); err != nil {
			return err
		}
		return audit.Record(ctx, tx, audit.Event{Action: audit.ActionRead, Resource: "bill",
			Meta: map[string]any{"encounter_id": encounterID}})
	})
	return b, err
}

// LoadBill reads a bill inside the caller's transaction (used by the patient portal).
func LoadBill(ctx context.Context, tx pgx.Tx, encounterID string) (Bill, error) {
	return loadBill(ctx, tx, encounterID)
}

func loadBill(ctx context.Context, tx pgx.Tx, encounterID string) (Bill, error) {
	b := Bill{EncounterID: encounterID}
	var exists bool
	if err := tx.QueryRow(ctx, `select exists(select 1 from encounters where id = $1)`, encounterID).Scan(&exists); err != nil {
		return b, err
	}
	if !exists {
		return b, fmt.Errorf("%w: encounter", ErrNotFound)
	}
	rows, err := tx.Query(ctx, `select id, coalesce(order_id::text, ''), description, quantity, unit_pesewas, amount_pesewas, payer
		from charges where encounter_id = $1 and status = 'open' order by created_at`, encounterID)
	if err != nil {
		return b, err
	}
	if b.Charges, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (Charge, error) {
		var c Charge
		err := r.Scan(&c.ID, &c.OrderID, &c.Description, &c.Quantity, &c.Unit, &c.Amount, &c.Payer)
		return c, err
	}); err != nil {
		return b, err
	}
	rows, err = tx.Query(ctx, `select id, amount_pesewas, method, coalesce(provider, ''), coalesce(provider_ref, ''), status
		from payments where encounter_id = $1 order by created_at`, encounterID)
	if err != nil {
		return b, err
	}
	b.Payments, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (Payment, error) {
		var p Payment
		err := r.Scan(&p.ID, &p.Amount, &p.Method, &p.Provider, &p.ProviderRef, &p.Status)
		return p, err
	})
	return b, err
}

type PayCmd struct {
	EncounterID string
	Amount      Pesewas
	Method      Method
	Phone       string
	Network     string
}

// Pay records cash immediately, or initiates MoMo/card with the provider.
// The bill row is locked so two cashiers cannot overpay the same encounter.
func (s *Service) Pay(ctx context.Context, c PayCmd) (Payment, string, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return Payment{}, "", err
	}
	var out Payment
	var msg string
	err = s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx, `select 1 from encounters where id = $1 for update`, c.EncounterID); err != nil {
			return err
		}
		bill, err := loadBill(ctx, tx, c.EncounterID)
		if err != nil {
			return err
		}
		// Pending payments count against the balance too, to block double-initiation.
		pending := Pesewas(0)
		for _, pm := range bill.Payments {
			if pm.Status == PaymentPending {
				pending += pm.Amount
			}
		}
		if err := (Bill{Charges: bill.Charges, Payments: append(bill.Payments,
			Payment{Amount: pending, Status: PaymentSucceeded})}).ValidatePayment(c.Amount); err != nil {
			return err
		}
		out = Payment{Amount: c.Amount, Method: c.Method, Status: PaymentSucceeded}
		switch c.Method {
		case MethodCash:
		case MethodMoMo, MethodCard:
			out.ProviderRef, out.Provider = NewReference(), s.Provider.Name()
			res, err := s.Provider.Initiate(ctx, ChargeRequest{Reference: out.ProviderRef, Amount: c.Amount, Method: c.Method,
				Phone: c.Phone, Network: c.Network, Email: "patient+" + out.ProviderRef + "@pay.nkwa.health"})
			if err != nil {
				return err
			}
			out.Status, msg = res.Status, res.Message
		default:
			return fmt.Errorf("%w: method %q", ErrInvalid, c.Method)
		}
		if err := tx.QueryRow(ctx, `insert into payments (tenant_id, encounter_id, amount_pesewas, method, provider, provider_ref, status,
			received_by, paid_by_patient)
			values ($1,$2,$3,$4,nullif($5,''),nullif($6,''),$7,nullif($8,'')::uuid,$9) returning id`,
			p.TenantID, c.EncounterID, c.Amount, c.Method, out.Provider, out.ProviderRef, out.Status, string(p.StaffID),
			p.PatientPhone != "").Scan(&out.ID); err != nil {
			return err
		}
		if out.Status == PaymentSucceeded {
			if err := emitPaid(ctx, tx, out, c.EncounterID); err != nil {
				return err
			}
		}
		return audit.Record(ctx, tx, audit.Event{Action: audit.ActionCreate, Resource: "payment",
			Meta: map[string]any{"encounter_id": c.EncounterID, "amount": int64(c.Amount), "method": c.Method, "status": out.Status}})
	})
	return out, msg, err
}

const EventPaymentSucceeded = "billing.payment_succeeded"

// PaidEvent drives the SMS receipt (and, later, ERP posting).
type PaidEvent struct {
	PaymentID   string  `json:"paymentId"`
	EncounterID string  `json:"encounterId"`
	Amount      Pesewas `json:"amountPesewas"`
	Method      Method  `json:"method"`
	Reference   string  `json:"reference,omitempty"`
}

func emitPaid(ctx context.Context, tx pgx.Tx, p Payment, encounterID string) error {
	return outbox.Write(ctx, tx, EventPaymentSucceeded, PaidEvent{PaymentID: p.ID, EncounterID: encounterID,
		Amount: p.Amount, Method: p.Method, Reference: p.ProviderRef})
}

// Settle applies a provider webhook outcome. Webhooks carry no tenant, so this
// runs as the owner role and matches strictly on the unique provider_ref.
func (s *Service) Settle(ctx context.Context, ref string, succeeded bool) error {
	status := PaymentFailed
	if succeeded {
		status = PaymentSucceeded
	}
	return pgx.BeginFunc(ctx, s.Pool.Pool, func(tx pgx.Tx) error {
		var p Payment
		var tenantID, encounterID string
		err := tx.QueryRow(ctx, `update payments set status = $2 where provider_ref = $1 and status = 'pending'
			returning id, tenant_id, encounter_id, amount_pesewas, method, provider_ref`, ref, status).
			Scan(&p.ID, &tenantID, &encounterID, &p.Amount, &p.Method, &p.ProviderRef)
		if errors.Is(err, pgx.ErrNoRows) {
			return ErrNotFound // unknown or already settled: webhook retries are harmless
		}
		if err != nil || !succeeded {
			return err
		}
		return emitPaid(tenant.With(ctx, tenant.Principal{TenantID: tenant.TenantID(tenantID)}), tx, p, encounterID)
	})
}

func IsNotFound(err error) bool { return errors.Is(err, ErrNotFound) }

// OpenBill is a row on the billing desk worklist.
type OpenBill struct {
	EncounterID, PatientID, PatientName, MRN string
	Payer                                    Payer
	Total, Paid                              Pesewas
	OpenedAt                                 time.Time
}

func (b OpenBill) Balance() Pesewas { return b.Total - b.Paid }

// Today lists today's encounters at the caller's facility with what each patient owes.
func (s *Service) Today(ctx context.Context, day time.Time) ([]OpenBill, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return nil, err
	}
	var out []OpenBill
	err = s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `select e.id, e.patient_id, pt.given_name || ' ' || pt.family_name, pt.mrn, e.payer, e.opened_at,
			coalesce((select sum(amount_pesewas) from charges c where c.encounter_id = e.id and c.status = 'open' and c.payer = 'cash'), 0),
			coalesce((select sum(amount_pesewas) from payments m where m.encounter_id = e.id and m.status = 'succeeded'), 0)
			from encounters e join patients pt on pt.id = e.patient_id
			where e.facility_id = $1 and e.opened_at >= $2 and e.opened_at < $2 + interval '1 day'
			order by e.opened_at desc limit 200`, p.FacilityID, day)
		if err != nil {
			return err
		}
		out, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (OpenBill, error) {
			var b OpenBill
			err := r.Scan(&b.EncounterID, &b.PatientID, &b.PatientName, &b.MRN, &b.Payer, &b.OpenedAt, &b.Total, &b.Paid)
			return b, err
		})
		return err
	})
	return out, err
}

// HandleBedNight charges one night of accommodation at the ward's tariff.
// Idempotent on source_key, so the nightly accrual can run as often as it likes.
func HandleBedNight(ctx context.Context, tx pgx.Tx, e outbox.Event) error {
	var ev struct {
		AdmissionID string `json:"admissionId"`
		EncounterID string `json:"encounterId"`
		PatientID   string `json:"patientId"`
		ItemID      string `json:"itemId"`
		Night       string `json:"night"` // YYYY-MM-DD
		Payer       Payer  `json:"payer"`
	}
	if err := json.Unmarshal(e.Payload, &ev); err != nil {
		return fmt.Errorf("billing: bad payload: %w", err)
	}
	var name string
	var price Price
	if err := tx.QueryRow(ctx, `select name, price_cash_pesewas, price_nhis_pesewas from catalog_items where id = $1`,
		ev.ItemID).Scan(&name, &price.Cash, &price.NHIS); err != nil {
		return fmt.Errorf("billing: tariff lookup: %w", err)
	}
	unit, payer := PriceFor(price, ev.Payer)
	_, err := tx.Exec(ctx, `insert into charges (tenant_id, encounter_id, patient_id, item_id, description,
		quantity, unit_pesewas, amount_pesewas, payer, source_key) values ($1,$2,$3,$4,$5,1,$6,$6,$7,$8)
		on conflict (source_key) do nothing`,
		e.TenantID, ev.EncounterID, ev.PatientID, ev.ItemID, name+" · night of "+ev.Night, unit, payer,
		"bed:"+ev.AdmissionID+":"+ev.Night)
	return err
}
