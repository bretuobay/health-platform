-- Per-consumer outbox delivery. An event is "done" per consumer, not
-- globally, so a relay that lacks a consumer (older build mid-deploy, or a
-- narrower relay) can never swallow the event for the consumers it lacks.
create table outbox_deliveries (
  event_id     bigint not null references outbox_events(id),
  consumer     text not null,               -- e.g. 'billing.charge', 'ipd.mar'
  tenant_id    uuid not null references tenants(id),
  processed_at timestamptz,
  attempts     int not null default 0,
  last_error   text,
  primary key (event_id, consumer)
);
alter table outbox_deliveries enable row level security;
create policy tenant_isolation on outbox_deliveries
  using (tenant_id = current_setting('app.tenant_id', true)::uuid)
  with check (tenant_id = current_setting('app.tenant_id', true)::uuid);
grant select, insert, update on outbox_deliveries to nkwa_app;

-- Events already processed under the old model stay done (never replayed).
-- New code leaves outbox_events.processed_at null and tracks deliveries instead.
create index outbox_events_open on outbox_events (id) where processed_at is null;
