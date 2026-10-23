-- Charges that don't come from an order (bed nights, later: procedures by
-- tariff) need their own idempotency key. Billing owns charges; IPD only
-- records which nights it has emitted.
alter table charges add column source_key text unique;
alter table bed_day_charges drop column charge_id;
