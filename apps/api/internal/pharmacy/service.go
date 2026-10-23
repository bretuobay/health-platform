package pharmacy

import (
	"context"
	"errors"
	"fmt"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/audit"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/db"
	"github.com/bretuobay/nkwa-health-platform/apps/api/internal/platform/tenant"
)

type Service struct {
	Pool *db.Pool
	Now  func() time.Time
}

func (s *Service) today() time.Time {
	n := s.Now().UTC()
	return time.Date(n.Year(), n.Month(), n.Day(), 0, 0, 0, 0, time.UTC)
}

// Rx is a prescription line waiting at the pharmacy window.
type Rx struct {
	OrderID, EncounterID, PatientName, MRN, Drug, Unit, Instructions string
	Quantity                                                         int
	Payer                                                            string
	BalancePesewas                                                   int64 // what the patient still owes on this visit
	OrderedAt                                                        time.Time
	Available                                                        int
}

// Queue lists undispensed prescriptions at the facility. Balance comes from
// billing's tables (read model) so the pharmacist can see "pay first".
func (s *Service) Queue(ctx context.Context) ([]Rx, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return nil, err
	}
	var out []Rx
	err = s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `select o.id, o.encounter_id, pt.given_name || ' ' || pt.family_name, pt.mrn, i.name,
			coalesce(i.unit, ''), coalesce(o.instructions, ''), o.quantity, e.payer,
			coalesce((select sum(amount_pesewas) from charges c where c.encounter_id = e.id and c.status = 'open' and c.payer = 'cash'), 0)
			- coalesce((select sum(amount_pesewas) from payments m where m.encounter_id = e.id and m.status = 'succeeded'), 0),
			o.ordered_at,
			coalesce((select sum(qty_on_hand) from stock_batches b where b.item_id = o.item_id and b.facility_id = e.facility_id
			          and b.expires_on >= current_date), 0)
			from orders o join encounters e on e.id = o.encounter_id join patients pt on pt.id = o.patient_id
			join catalog_items i on i.id = o.item_id
			where o.kind = 'drug' and o.status = 'ordered' and e.facility_id = $1
			order by o.ordered_at limit 200`, p.FacilityID)
		if err != nil {
			return err
		}
		out, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (Rx, error) {
			var x Rx
			err := r.Scan(&x.OrderID, &x.EncounterID, &x.PatientName, &x.MRN, &x.Drug, &x.Unit, &x.Instructions,
				&x.Quantity, &x.Payer, &x.BalancePesewas, &x.OrderedAt, &x.Available)
			return x, err
		})
		return err
	})
	return out, err
}

func batchesFor(ctx context.Context, tx pgx.Tx, facilityID, itemID string, lock bool) ([]Batch, error) {
	q := `select id, batch_no, expires_on, qty_on_hand from stock_batches where facility_id = $1 and item_id = $2`
	if lock {
		q += ` for update`
	}
	rows, err := tx.Query(ctx, q, facilityID, itemID)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, func(r pgx.CollectableRow) (Batch, error) {
		var b Batch
		err := r.Scan(&b.ID, &b.BatchNo, &b.Expires, &b.Qty)
		return b, err
	})
}

// Dispense issues the full prescribed quantity using FEFO, under row locks so
// two pharmacists cannot sell the same tablets.
func (s *Service) Dispense(ctx context.Context, orderID string) ([]Allocation, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return nil, err
	}
	var out []Allocation
	err = s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		var itemID, status, patientID string
		var qty int
		err := tx.QueryRow(ctx, `select o.item_id, o.status, o.quantity, o.patient_id from orders o
			join encounters e on e.id = o.encounter_id
			where o.id = $1 and o.kind = 'drug' and e.facility_id = $2 for update of o`, orderID, p.FacilityID).
			Scan(&itemID, &status, &qty, &patientID)
		if errors.Is(err, pgx.ErrNoRows) {
			return fmt.Errorf("%w: prescription", ErrNotFound)
		}
		if err != nil {
			return err
		}
		if status != "ordered" {
			return fmt.Errorf("%w: already dispensed or cancelled", ErrState)
		}
		batches, err := batchesFor(ctx, tx, string(p.FacilityID), itemID, true)
		if err != nil {
			return err
		}
		if out, err = AllocateFEFO(batches, qty, s.today()); err != nil {
			return err
		}
		for _, a := range out {
			if _, err := tx.Exec(ctx, `update stock_batches set qty_on_hand = qty_on_hand - $2 where id = $1`, a.BatchID, a.Qty); err != nil {
				return err
			}
			if _, err := tx.Exec(ctx, `insert into dispenses (tenant_id, order_id, batch_id, quantity, dispensed_by)
				values ($1,$2,$3,$4,$5)`, p.TenantID, orderID, a.BatchID, a.Qty, p.StaffID); err != nil {
				return err
			}
		}
		if _, err := tx.Exec(ctx, `update orders set status = 'completed' where id = $1`, orderID); err != nil {
			return err
		}
		return audit.Record(ctx, tx, audit.Event{Action: audit.ActionUpdate, Resource: "pharmacy.dispense", SubjectID: patientID,
			Meta: map[string]any{"order_id": orderID, "quantity": qty}})
	})
	return out, err
}

type StockItem struct {
	ItemID, Code, Name, Unit string
	Status                   StockStatus
	Batches                  []Batch
}

func (s *Service) Stock(ctx context.Context) ([]StockItem, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return nil, err
	}
	var out []StockItem
	err = s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `select i.id, i.code, i.name, coalesce(i.unit, ''), coalesce(l.reorder_level, 0)
			from catalog_items i left join stock_levels l on l.item_id = i.id and l.facility_id = $1
			where i.kind = 'drug' and i.active order by i.name`, p.FacilityID)
		if err != nil {
			return err
		}
		type row struct {
			item    StockItem
			reorder int
		}
		items, err := pgx.CollectRows(rows, func(r pgx.CollectableRow) (row, error) {
			var x row
			err := r.Scan(&x.item.ItemID, &x.item.Code, &x.item.Name, &x.item.Unit, &x.reorder)
			return x, err
		})
		if err != nil {
			return err
		}
		for _, x := range items {
			if x.item.Batches, err = batchesFor(ctx, tx, string(p.FacilityID), x.item.ItemID, false); err != nil {
				return err
			}
			x.item.Status = Status(x.item.Batches, x.reorder, s.today())
			out = append(out, x.item)
		}
		return nil
	})
	return out, err
}

type Receipt struct {
	ItemID, BatchNo string
	Expires         time.Time
	Qty             int
}

// Receive books stock in (goods received note). Same batch number tops up.
func (s *Service) Receive(ctx context.Context, r Receipt) error {
	p, err := tenant.From(ctx)
	if err != nil {
		return err
	}
	switch {
	case r.Qty <= 0:
		return fmt.Errorf("%w: quantity must be positive", ErrInvalid)
	case r.BatchNo == "":
		return fmt.Errorf("%w: batch number required", ErrInvalid)
	case !r.Expires.After(s.today()):
		return fmt.Errorf("%w: cannot receive expired stock", ErrInvalid)
	}
	return s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `insert into stock_batches (tenant_id, facility_id, item_id, batch_no, expires_on, qty_on_hand)
			values ($1,$2,$3,$4,$5,$6)
			on conflict (facility_id, item_id, batch_no) do update set qty_on_hand = stock_batches.qty_on_hand + excluded.qty_on_hand`,
			p.TenantID, p.FacilityID, r.ItemID, r.BatchNo, r.Expires, r.Qty)
		if db.IsCode(err, db.CodeForeignKeyViolation) {
			return fmt.Errorf("%w: unknown item", ErrInvalid)
		}
		if err != nil {
			return err
		}
		return audit.Record(ctx, tx, audit.Event{Action: audit.ActionCreate, Resource: "pharmacy.receive",
			Meta: map[string]any{"item_id": r.ItemID, "batch": r.BatchNo, "qty": r.Qty}})
	})
}
