-- Phase 3: inpatient (IPD): wards, beds, admissions (ADT), bed-day charges,
-- medication administration record (MAR), discharge workflow.

alter table catalog_items drop constraint catalog_items_kind_check;
alter table catalog_items add constraint catalog_items_kind_check
  check (kind in ('consultation','lab','imaging','drug','procedure','accommodation'));

create table wards (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null references tenants(id),
  facility_id uuid not null references facilities(id),
  name        text not null,               -- e.g. 'Female Medical'
  bed_class   text not null check (bed_class in ('general','semi_private','private')),
  tariff_item uuid not null references catalog_items(id),  -- the nightly accommodation charge
  unique (facility_id, name)
);

create table beds (
  id         uuid primary key default gen_random_uuid(),
  tenant_id  uuid not null references tenants(id),
  ward_id    uuid not null references wards(id),
  label      text not null,                -- 'B-04'
  status     text not null default 'available'
               check (status in ('available','occupied','cleaning','maintenance')),
  status_at  timestamptz not null default now(),
  unique (ward_id, label)
);

create table admissions (
  id                    uuid primary key default gen_random_uuid(),
  tenant_id             uuid not null references tenants(id),
  facility_id           uuid not null references facilities(id),
  patient_id            uuid not null references patients(id),
  encounter_id          uuid not null unique references encounters(id),  -- the IPD encounter
  source_encounter_id   uuid references encounters(id),                  -- the OPD visit that admitted
  bed_id                uuid references beds(id),                        -- null after discharge
  admitting_doctor      uuid not null references staff(id),
  reason                text not null,
  status                text not null default 'admitted'
                          check (status in ('admitted','discharge_pending','discharged')),
  admitted_at           timestamptz not null default now(),
  discharge_started_at  timestamptz,
  discharged_at         timestamptz,
  discharge_summary     jsonb,
  summary_signed_by     uuid references staff(id),
  take_home_done        boolean not null default false
);
-- A bed holds at most one current admission.
create unique index admissions_one_per_bed on admissions (bed_id) where status <> 'discharged';
create unique index admissions_one_active_per_patient on admissions (patient_id) where status <> 'discharged';

create table bed_moves (
  id           uuid primary key default gen_random_uuid(),
  tenant_id    uuid not null references tenants(id),
  admission_id uuid not null references admissions(id),
  from_bed     uuid references beds(id),
  to_bed       uuid references beds(id),
  moved_by     uuid not null references staff(id),
  moved_at     timestamptz not null default now()
);

-- One accommodation charge per admission per night: makes the daily job idempotent.
create table bed_day_charges (
  admission_id uuid not null references admissions(id),
  night        date not null,
  tenant_id    uuid not null references tenants(id),
  charge_id    uuid not null references charges(id),
  primary key (admission_id, night)
);

-- ── Medication administration ─────────────────────────────────────────────
alter table orders add column frequency text
  check (frequency in ('stat','od','bd','tds','qds','prn'));
alter table orders add column duration_days int check (duration_days between 1 and 90);
alter table orders add column route text default 'oral';

create table mar_doses (
  id           uuid primary key default gen_random_uuid(),
  tenant_id    uuid not null references tenants(id),
  order_id     uuid not null references orders(id),
  admission_id uuid not null references admissions(id),
  due_at       timestamptz not null,
  status       text not null default 'due' check (status in ('due','given','held','refused','missed')),
  recorded_by  uuid references staff(id),
  recorded_at  timestamptz,
  note         text,
  unique (order_id, due_at)
);
create index mar_due on mar_doses (admission_id, due_at);

do $$
declare t text;
begin
  foreach t in array array['wards','beds','admissions','bed_moves','bed_day_charges','mar_doses']
  loop
    execute format('alter table %I enable row level security', t);
    execute format($p$create policy tenant_isolation on %I
      using (tenant_id = current_setting('app.tenant_id', true)::uuid)
      with check (tenant_id = current_setting('app.tenant_id', true)::uuid)$p$, t);
    execute format('grant select, insert, update on %I to nkwa_app', t);
  end loop;
end $$;
