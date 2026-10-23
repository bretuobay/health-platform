package reports

import (
	"context"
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

type Day struct {
	Date                                  time.Time
	Visits, Admissions                    int
	CashPesewas, NHISPesewas, PaidPesewas int64
	MedianWaitMin                         *float64
}

type Dashboard struct {
	From, To  time.Time
	Targets   []Target
	Occupancy struct{ Occupied, InService int }
	Counts    map[string]int
	Revenue   struct{ Cash, NHIS, Collected int64 }
	ClaimsBy  map[string]int
	Days      []Day
}

// minutes runs a percentile query that returns minutes (or null).
func minutes(ctx context.Context, tx pgx.Tx, sql string, args ...any) (*float64, error) {
	var v *float64
	if err := tx.QueryRow(ctx, sql, args...).Scan(&v); err != nil {
		return nil, err
	}
	if v != nil {
		r := round1(*v)
		v = &r
	}
	return v, nil
}

// Dashboard computes the PRD success metrics for the caller's facility over
// the last `days` days.
func (s *Service) Dashboard(ctx context.Context, days int) (Dashboard, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return Dashboard{}, err
	}
	to := s.Now()
	from := time.Date(to.Year(), to.Month(), to.Day(), 0, 0, 0, 0, time.UTC).AddDate(0, 0, -(days - 1))
	d := Dashboard{From: from, To: to, Counts: map[string]int{}, ClaimsBy: map[string]int{}}
	f := p.FacilityID
	err = s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		wait, err := minutes(ctx, tx, `select percentile_cont(0.5) within group (order by extract(epoch from called_at - issued_at) / 60)
			from queue_tokens where facility_id = $1 and issued_at >= $2 and called_at is not null`, f, from)
		if err != nil {
			return err
		}
		disch, err := minutes(ctx, tx, `select percentile_cont(0.5) within group (order by extract(epoch from discharged_at - discharge_started_at) / 60)
			from admissions where facility_id = $1 and discharged_at >= $2 and discharge_started_at is not null`, f, from)
		if err != nil {
			return err
		}
		labTAT, err := minutes(ctx, tx, `select percentile_cont(0.5) within group (order by extract(epoch from o.verified_at - o.ordered_at) / 60)
			from orders o join encounters e on e.id = o.encounter_id
			where e.facility_id = $1 and o.kind = 'lab' and o.verified_at >= $2`, f, from)
		if err != nil {
			return err
		}
		var alos *float64
		if err := tx.QueryRow(ctx, `select avg(extract(epoch from discharged_at - admitted_at) / 86400)
			from admissions where facility_id = $1 and discharged_at >= $2`, f, from).Scan(&alos); err != nil {
			return err
		}
		if alos != nil {
			r := round1(*alos)
			alos = &r
		}
		// Leakage: orders older than 5 min (relay lag) with no charge. Billing by design makes this 0.
		var orders, unbilled int
		if err := tx.QueryRow(ctx, `select count(*), count(*) filter (where c.id is null)
			from orders o join encounters e on e.id = o.encounter_id left join charges c on c.order_id = o.id
			where e.facility_id = $1 and o.ordered_at >= $2 and o.ordered_at < now() - interval '5 minutes'
			  and o.status <> 'cancelled'`, f, from).Scan(&orders, &unbilled); err != nil {
			return err
		}
		var rejected, decided int
		if err := tx.QueryRow(ctx, `select count(*) filter (where status = 'rejected'),
			count(*) filter (where status in ('accepted','rejected','paid'))
			from claims where facility_id = $1 and updated_at >= $2`, f, from).Scan(&rejected, &decided); err != nil {
			return err
		}
		var active, staff int
		if err := tx.QueryRow(ctx, `select (select count(distinct staff_id) from audit_events
			where facility_id = $1 and at >= now() - interval '7 days'),
			(select count(*) from staff where facility_id = $1 and active)`, f).Scan(&active, &staff); err != nil {
			return err
		}
		d.Targets = []Target{
			{Key: "opd_wait", Label: "Median OPD wait", Unit: "min", Value: wait, Goal: 25, LowerIsBetter: true},
			{Key: "discharge_time", Label: "Median discharge time", Unit: "min", Value: disch, Goal: 90, LowerIsBetter: true},
			{Key: "claim_denial", Label: "Claim denial rate", Unit: "%", Value: Ratio(rejected, decided), Goal: 5, LowerIsBetter: true},
			{Key: "leakage", Label: "Unbilled orders", Unit: "%", Value: Ratio(unbilled, orders), Goal: 1, LowerIsBetter: true},
			{Key: "active_staff", Label: "Weekly active staff", Unit: "%", Value: Ratio(active, staff), Goal: 90},
			{Key: "lab_tat", Label: "Median lab turnaround", Unit: "min", Value: labTAT, Goal: 120, LowerIsBetter: true},
			{Key: "alos", Label: "Average length of stay", Unit: "days", Value: alos, Goal: 5, LowerIsBetter: true},
		}
		if err := tx.QueryRow(ctx, `select count(*) filter (where b.status = 'occupied'), count(*) filter (where b.status <> 'maintenance')
			from beds b join wards w on w.id = b.ward_id where w.facility_id = $1`, f).Scan(&d.Occupancy.Occupied, &d.Occupancy.InService); err != nil {
			return err
		}
		var reg, opd, ipd, lab, crit, sms int
		if err := tx.QueryRow(ctx, `select
			(select count(*) from patients where registered_at_facility = $1 and created_at >= $2),
			(select count(*) from encounters where facility_id = $1 and kind = 'opd' and opened_at >= $2),
			(select count(*) from admissions where facility_id = $1 and admitted_at >= $2),
			(select count(*) from orders o join encounters e on e.id = o.encounter_id where e.facility_id = $1 and o.kind = 'lab' and o.ordered_at >= $2),
			(select count(distinct r.order_id) from lab_results r join orders o on o.id = r.order_id join encounters e on e.id = o.encounter_id
			   where e.facility_id = $1 and r.flag like 'critical%' and r.entered_at >= $2),
			(select count(*) from sms_messages where created_at >= $2 and status = 'sent')`, f, from).
			Scan(&reg, &opd, &ipd, &lab, &crit, &sms); err != nil {
			return err
		}
		d.Counts = map[string]int{"registrations": reg, "opdVisits": opd, "admissions": ipd, "labOrders": lab,
			"criticalResults": crit, "smsSent": sms}
		if err := tx.QueryRow(ctx, `select coalesce(sum(c.amount_pesewas) filter (where c.payer = 'cash'), 0),
			coalesce(sum(c.amount_pesewas) filter (where c.payer = 'nhis'), 0),
			coalesce((select sum(m.amount_pesewas) from payments m join encounters e2 on e2.id = m.encounter_id
			          where e2.facility_id = $1 and m.status = 'succeeded' and m.created_at >= $2), 0)
			from charges c join encounters e on e.id = c.encounter_id
			where e.facility_id = $1 and c.status = 'open' and c.created_at >= $2`, f, from).
			Scan(&d.Revenue.Cash, &d.Revenue.NHIS, &d.Revenue.Collected); err != nil {
			return err
		}
		rows, err := tx.Query(ctx, `select status, count(*) from claims where facility_id = $1 group by status`, f)
		if err != nil {
			return err
		}
		for rows.Next() {
			var st string
			var n int
			if err := rows.Scan(&st, &n); err != nil {
				return err
			}
			d.ClaimsBy[st] = n
		}
		if err := rows.Err(); err != nil {
			return err
		}
		rows, err = tx.Query(ctx, `with days as (select generate_series($2::date, $3::date, interval '1 day')::date as day)
			select day,
			  (select count(*) from encounters e where e.facility_id = $1 and e.kind = 'opd' and e.opened_at::date = day),
			  (select count(*) from admissions a where a.facility_id = $1 and a.admitted_at::date = day),
			  coalesce((select sum(c.amount_pesewas) from charges c join encounters e on e.id = c.encounter_id
			            where e.facility_id = $1 and c.payer = 'cash' and c.status = 'open' and c.created_at::date = day), 0),
			  coalesce((select sum(c.amount_pesewas) from charges c join encounters e on e.id = c.encounter_id
			            where e.facility_id = $1 and c.payer = 'nhis' and c.status = 'open' and c.created_at::date = day), 0),
			  coalesce((select sum(m.amount_pesewas) from payments m join encounters e on e.id = m.encounter_id
			            where e.facility_id = $1 and m.status = 'succeeded' and m.created_at::date = day), 0),
			  (select percentile_cont(0.5) within group (order by extract(epoch from called_at - issued_at) / 60)
			     from queue_tokens where facility_id = $1 and issued_at::date = day and called_at is not null)
			from days order by day`, f, from, to)
		if err != nil {
			return err
		}
		d.Days, err = pgx.CollectRows(rows, func(r pgx.CollectableRow) (Day, error) {
			var x Day
			err := r.Scan(&x.Date, &x.Visits, &x.Admissions, &x.CashPesewas, &x.NHISPesewas, &x.PaidPesewas, &x.MedianWaitMin)
			if x.MedianWaitMin != nil {
				v := round1(*x.MedianWaitMin)
				x.MedianWaitMin = &v
			}
			return x, err
		})
		if err != nil {
			return err
		}
		return audit.Record(ctx, tx, audit.Event{Action: audit.ActionRead, Resource: "reports.dashboard",
			Meta: map[string]any{"days": days}})
	})
	return d, err
}

// Morbidity returns OPD diagnoses for a month (YYYY-MM), banded by age and sex
// for the GHS DHIMS2 OPD morbidity return.
func (s *Service) Morbidity(ctx context.Context, period string) ([]MorbidityRow, string, error) {
	p, err := tenant.From(ctx)
	if err != nil {
		return nil, "", err
	}
	start, err := time.Parse("2006-01", period)
	if err != nil {
		return nil, "", err
	}
	var out []MorbidityRow
	var facility string
	err = s.Pool.InTx(ctx, func(tx pgx.Tx) error {
		_ = tx.QueryRow(ctx, `select coalesce(nhia_code, name) from facilities where id = $1`, p.FacilityID).Scan(&facility)
		rows, err := tx.Query(ctx, `select d.icd10_code, c.title, pt.birth_date, pt.sex, e.opened_at
			from diagnoses d join encounters e on e.id = d.encounter_id join patients pt on pt.id = e.patient_id
			join icd10_codes c on c.code = d.icd10_code
			where e.facility_id = $1 and e.kind = 'opd' and e.opened_at >= $2 and e.opened_at < $3`,
			p.FacilityID, start, start.AddDate(0, 1, 0))
		if err != nil {
			return err
		}
		agg := map[[4]string]int{}
		for rows.Next() {
			var code, title, sex string
			var dob, visit time.Time
			if err := rows.Scan(&code, &title, &dob, &sex, &visit); err != nil {
				return err
			}
			agg[[4]string{code, title, AgeBand(dob, visit), sex}]++
		}
		if err := rows.Err(); err != nil {
			return err
		}
		for k, n := range agg {
			out = append(out, MorbidityRow{k[0], k[1], k[2], k[3], n})
		}
		return audit.Record(ctx, tx, audit.Event{Action: audit.ActionExport, Resource: "reports.dhims2_morbidity",
			Meta: map[string]any{"period": period, "rows": len(out)}})
	})
	return out, facility, err
}
