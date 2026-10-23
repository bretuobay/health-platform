-- Phase 5: need-to-know access (break-the-glass), consent, access review.

-- Time-limited emergency access to a patient's clinical record without a care
-- relationship. Every grant is reviewed by a privacy officer/admin.
create table access_grants (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references tenants(id),
  patient_id    uuid not null references patients(id),
  staff_id      uuid not null references staff(id),
  reason        text not null check (length(trim(reason)) >= 10),
  granted_at    timestamptz not null default now(),
  expires_at    timestamptz not null,
  reviewed_by   uuid references staff(id),
  reviewed_at   timestamptz,
  review_outcome text check (review_outcome in ('appropriate','inappropriate')),
  review_note   text
);
create index access_grants_active on access_grants (tenant_id, staff_id, patient_id, expires_at);
create index access_grants_unreviewed on access_grants (tenant_id, granted_at) where reviewed_at is null;

-- Consent per purpose; the latest row per (patient, purpose) wins.
create table consents (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null references tenants(id),
  patient_id  uuid not null references patients(id),
  purpose     text not null check (purpose in ('sms','record_sharing')),
  granted     boolean not null,
  recorded_by uuid references staff(id),       -- null when the patient changed it in the app
  channel     text not null check (channel in ('front_desk','patient_app','paper')),
  recorded_at timestamptz not null default now()
);
create index consents_latest on consents (patient_id, purpose, recorded_at desc);

do $$
declare t text;
begin
  foreach t in array array['access_grants','consents']
  loop
    execute format('alter table %I enable row level security', t);
    execute format($p$create policy tenant_isolation on %I
      using (tenant_id = current_setting('app.tenant_id', true)::uuid)
      with check (tenant_id = current_setting('app.tenant_id', true)::uuid)$p$, t);
    execute format('grant select, insert, update on %I to nkwa_app', t);
  end loop;
end $$;

-- Backfill: existing SMS opt-outs become consent records (default is opted in).
insert into consents (tenant_id, patient_id, purpose, granted, channel)
select tenant_id, id, 'sms', false, 'front_desk' from patients where sms_opt_out;
