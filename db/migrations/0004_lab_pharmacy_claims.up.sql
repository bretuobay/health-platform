-- Phase 2: laboratory, pharmacy & inventory, NHIS claims.

alter table staff add column phone text;  -- E.164; critical-result alerts go here

-- ── Laboratory ─────────────────────────────────────────────────────────────
-- What a lab test measures. One catalogue item (e.g. FBC) has many analytes.
create table lab_analytes (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null references tenants(id),
  item_id     uuid not null references catalog_items(id),
  code        text not null,               -- LOINC where known
  name        text not null,
  unit        text,
  value_type  text not null check (value_type in ('numeric','choice')),
  choices     text[],                      -- for 'choice', e.g. {negative,positive}
  abnormal_choices text[],                 -- which choices are abnormal (e.g. {positive})
  ref_low     numeric, ref_high numeric,   -- adult reference range
  crit_low    numeric, crit_high numeric,  -- panic values → immediate alert
  sort        int not null default 0,
  unique (item_id, code)
);

create table lab_samples (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references tenants(id),
  order_id      uuid not null unique references orders(id),
  accession     text not null,             -- barcode on the tube, e.g. L261023-0007
  specimen      text not null default 'blood',
  collected_by  uuid not null references staff(id),
  collected_at  timestamptz not null default now(),
  unique (tenant_id, accession)
);

create table lab_accession_counters (
  tenant_id uuid not null, day date not null, last int not null,
  primary key (tenant_id, day)
);

create table lab_results (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references tenants(id),
  order_id      uuid not null references orders(id),
  analyte_id    uuid not null references lab_analytes(id),
  value_num     numeric,
  value_text    text,
  flag          text not null check (flag in ('normal','low','high','critical_low','critical_high','abnormal')),
  entered_by    uuid not null references staff(id),
  entered_at    timestamptz not null default now(),
  unique (order_id, analyte_id)
);

-- Verification (sign-off) is a separate person/step from entry.
alter table orders add column verified_by uuid references staff(id);
alter table orders add column verified_at timestamptz;

-- ── Pharmacy & inventory ──────────────────────────────────────────────────
create table stock_batches (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null references tenants(id),
  facility_id uuid not null references facilities(id),
  item_id     uuid not null references catalog_items(id),
  batch_no    text not null,
  expires_on  date not null,
  qty_on_hand int not null check (qty_on_hand >= 0),
  received_at timestamptz not null default now(),
  unique (facility_id, item_id, batch_no)
);
create index stock_fefo on stock_batches (facility_id, item_id, expires_on) where qty_on_hand > 0;

create table stock_levels (
  tenant_id     uuid not null references tenants(id),
  facility_id   uuid not null references facilities(id),
  item_id       uuid not null references catalog_items(id),
  reorder_level int not null default 0,
  primary key (facility_id, item_id)
);

create table dispenses (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references tenants(id),
  order_id      uuid not null references orders(id),
  batch_id      uuid not null references stock_batches(id),
  quantity      int not null check (quantity > 0),
  dispensed_by  uuid not null references staff(id),
  dispensed_at  timestamptz not null default now()
);

-- Starter interaction list (global). Replace with a licensed dataset before go-live.
create table drug_interactions (
  ingredient_a text not null,
  ingredient_b text not null,
  severity     text not null check (severity in ('major','moderate')),
  note         text not null,
  primary key (ingredient_a, ingredient_b),
  check (ingredient_a < ingredient_b)       -- store each pair once, alphabetically
);
grant select on drug_interactions to nkwa_app;

alter table orders add column interaction_override_reason text;

-- ── NHIS claims ────────────────────────────────────────────────────────────
create table claim_batches (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null references tenants(id),
  facility_id uuid not null references facilities(id),
  period      text not null,               -- 'YYYY-MM'
  status      text not null default 'open' check (status in ('open','exported','submitted')),
  exported_at timestamptz,
  unique (facility_id, period)
);

create table claims (
  id             uuid primary key default gen_random_uuid(),
  tenant_id      uuid not null references tenants(id),
  facility_id    uuid not null references facilities(id),
  encounter_id   uuid not null unique references encounters(id),
  patient_id     uuid not null references patients(id),
  batch_id       uuid references claim_batches(id),
  nhis_number    text not null,
  status         text not null default 'draft'
                   check (status in ('draft','ready','submitted','accepted','rejected','paid')),
  issues         text[] not null default '{}',  -- validation problems blocking 'ready'
  total_pesewas  bigint not null default 0,
  rejection_code text, rejection_note text,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);
create index claims_status on claims (tenant_id, status);

create table claim_lines (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references tenants(id),
  claim_id      uuid not null references claims(id),
  charge_id     uuid not null unique references charges(id),
  description   text not null,
  nhis_code     text,                       -- G-DRG / medicines list code
  quantity      int not null,
  amount_pesewas bigint not null
);

do $$
declare t text;
begin
  foreach t in array array['lab_analytes','lab_samples','lab_accession_counters','lab_results','stock_batches',
                           'stock_levels','dispenses','claim_batches','claims','claim_lines']
  loop
    execute format('alter table %I enable row level security', t);
    execute format($p$create policy tenant_isolation on %I
      using (tenant_id = current_setting('app.tenant_id', true)::uuid)
      with check (tenant_id = current_setting('app.tenant_id', true)::uuid)$p$, t);
    execute format('grant select, insert, update on %I to nkwa_app', t);
  end loop;
end $$;

-- New SMS kinds.
alter table sms_messages drop constraint sms_messages_kind_check;
alter table sms_messages add constraint sms_messages_kind_check
  check (kind in ('token_issued','token_called','payment_receipt','results_ready','critical_result'));
alter table sms_messages alter column patient_id drop not null;
