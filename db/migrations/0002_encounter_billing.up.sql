-- Phase 1: OPD encounter (vitals, notes, diagnoses, orders) → outbox → billing.
-- Money is integer pesewas (GHS × 100). Never floats.

-- ── Reference data (global, not tenant-scoped) ─────────────────────────────
create table icd10_codes (
  code   text primary key,          -- e.g. 'B54'
  title  text not null,
  search text generated always as (lower(code || ' ' || title)) stored
);
create index icd10_search_trgm on icd10_codes using gin (search gin_trgm_ops);
grant select on icd10_codes to nkwa_app;

-- ── Catalogue: what a hospital can order and what it costs ────────────────
create table catalog_items (
  id                  uuid primary key default gen_random_uuid(),
  tenant_id           uuid not null references tenants(id),
  kind                text not null check (kind in ('consultation','lab','imaging','drug','procedure')),
  code                text not null,
  name                text not null,
  ingredient          text,                 -- drugs: active ingredient, for allergy checks
  unit                text,                 -- drugs: 'tab', 'ml', 'vial'
  price_cash_pesewas  bigint not null check (price_cash_pesewas >= 0),
  price_nhis_pesewas  bigint,               -- null = not covered by NHIS
  nhis_gdrg           text,                 -- G-DRG / NHIS medicines list code, used by claims (Phase 2)
  active              boolean not null default true,
  unique (tenant_id, code)
);

create table patient_allergies (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null references tenants(id),
  patient_id  uuid not null references patients(id),
  substance   text not null,                -- matched against catalog_items.ingredient
  reaction    text,
  recorded_by uuid not null references staff(id),
  recorded_at timestamptz not null default now(),
  unique (tenant_id, patient_id, substance)
);

-- ── Encounter ──────────────────────────────────────────────────────────────
create table encounters (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references tenants(id),
  facility_id   uuid not null references facilities(id),
  patient_id    uuid not null references patients(id),
  token_id      uuid unique references queue_tokens(id),   -- one encounter per OPD token
  kind          text not null default 'opd' check (kind in ('opd','ipd','emergency')),
  payer         text not null check (payer in ('cash','nhis')),
  status        text not null default 'open' check (status in ('open','closed')),
  clinician_id  uuid not null references staff(id),
  opened_at     timestamptz not null default now(),
  closed_at     timestamptz
);
create index encounters_patient on encounters (tenant_id, patient_id, opened_at desc);

create table vitals (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references tenants(id),
  encounter_id  uuid not null references encounters(id),
  recorded_by   uuid not null references staff(id),
  recorded_at   timestamptz not null default now(),
  systolic      smallint, diastolic smallint,  -- mmHg
  pulse         smallint,                       -- bpm
  temp_c        numeric(4,1),
  resp_rate     smallint,
  spo2          smallint,                       -- %
  weight_kg     numeric(5,1)
);

-- Notes are append-only: corrections are new notes, never edits.
create table clinical_notes (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references tenants(id),
  encounter_id  uuid not null references encounters(id),
  author_id     uuid not null references staff(id),
  template      text not null default 'soap',
  body          jsonb not null,                 -- {"subjective": "...", "objective": "...", ...}
  created_at    timestamptz not null default now()
);

create table diagnoses (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references tenants(id),
  encounter_id  uuid not null references encounters(id),
  icd10_code    text not null references icd10_codes(code),
  is_primary    boolean not null default false,
  created_at    timestamptz not null default now(),
  unique (encounter_id, icd10_code)
);

create table orders (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references tenants(id),
  encounter_id  uuid not null references encounters(id),
  patient_id    uuid not null references patients(id),
  item_id       uuid not null references catalog_items(id),
  kind          text not null,
  quantity      int not null default 1 check (quantity > 0),
  instructions  text,                           -- e.g. '1 tab bd x 5 days'
  status        text not null default 'ordered' check (status in ('ordered','in_progress','completed','cancelled')),
  allergy_override_reason text,                 -- set when a clinician overrides an allergy alert
  ordered_by    uuid not null references staff(id),
  ordered_at    timestamptz not null default now()
);

-- ── Outbox: cross-context events, written in the producer's transaction ──
create table outbox_events (
  id            bigint generated always as identity primary key,
  tenant_id     uuid not null references tenants(id),
  type          text not null,                  -- e.g. 'encounter.order_placed'
  payload       jsonb not null,
  created_at    timestamptz not null default now(),
  processed_at  timestamptz,
  attempts      int not null default 0,
  last_error    text
);
create index outbox_pending on outbox_events (id) where processed_at is null;

-- ── Billing ────────────────────────────────────────────────────────────────
create table charges (
  id             uuid primary key default gen_random_uuid(),
  tenant_id      uuid not null references tenants(id),
  encounter_id   uuid not null references encounters(id),
  patient_id     uuid not null references patients(id),
  order_id       uuid unique references orders(id),   -- idempotency: one charge per order
  item_id        uuid not null references catalog_items(id),
  description    text not null,
  quantity       int not null,
  unit_pesewas   bigint not null,
  amount_pesewas bigint not null,
  payer          text not null check (payer in ('cash','nhis')),
  status         text not null default 'open' check (status in ('open','void')),
  created_at     timestamptz not null default now()
);
create index charges_encounter on charges (encounter_id);

create table payments (
  id             uuid primary key default gen_random_uuid(),
  tenant_id      uuid not null references tenants(id),
  encounter_id   uuid not null references encounters(id),
  amount_pesewas bigint not null check (amount_pesewas > 0),
  method         text not null check (method in ('cash','momo','card')),
  provider       text,                          -- 'paystack' | 'hubtel'
  provider_ref   text unique,
  status         text not null check (status in ('pending','succeeded','failed')),
  received_by    uuid not null references staff(id),
  created_at     timestamptz not null default now()
);

-- ── RLS + grants ───────────────────────────────────────────────────────────
do $$
declare t text;
begin
  foreach t in array array['catalog_items','patient_allergies','encounters','vitals','clinical_notes',
                           'diagnoses','orders','outbox_events','charges','payments']
  loop
    execute format('alter table %I enable row level security', t);
    execute format($p$create policy tenant_isolation on %I
      using (tenant_id = current_setting('app.tenant_id', true)::uuid)
      with check (tenant_id = current_setting('app.tenant_id', true)::uuid)$p$, t);
    execute format('grant select, insert, update on %I to nkwa_app', t);
  end loop;
end $$;
revoke update on clinical_notes from nkwa_app;      -- append-only
grant usage on all sequences in schema public to nkwa_app;
