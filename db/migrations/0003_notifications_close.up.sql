-- Phase 1 completion: SMS log, encounter close metadata.

-- Every SMS we send (or try to). Doubles as the audit trail for patient
-- messaging and as the idempotency guard: one message per (event, kind).
create table sms_messages (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references tenants(id),
  patient_id    uuid references patients(id),
  to_phone      text not null,
  kind          text not null check (kind in ('token_issued','token_called','payment_receipt')),
  body          text not null,
  source_event  bigint not null references outbox_events(id),
  provider      text not null,
  provider_ref  text,
  status        text not null check (status in ('sent','failed','skipped')),
  error         text,
  created_at    timestamptz not null default now(),
  unique (source_event, kind)
);
create index sms_messages_patient on sms_messages (tenant_id, patient_id, created_at desc);

alter table sms_messages enable row level security;
create policy tenant_isolation on sms_messages
  using (tenant_id = current_setting('app.tenant_id', true)::uuid)
  with check (tenant_id = current_setting('app.tenant_id', true)::uuid);
grant select, insert on sms_messages to nkwa_app;

alter table encounters add column closed_by uuid references staff(id);

-- Patients can opt out of SMS (consent, Act 843).
alter table patients add column sms_opt_out boolean not null default false;
