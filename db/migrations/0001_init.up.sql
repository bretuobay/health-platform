-- Nkwa Health: core tenancy, staff, MPI, queue, audit.
-- Every tenant table has RLS keyed on current_setting('app.tenant_id').
-- Migrations run as the table owner (not subject to RLS). Every API transaction
-- does SET LOCAL ROLE nkwa_app, which RLS always applies to. resolve_staff()
-- is SECURITY DEFINER (runs as owner) so login can look up staff pre-tenant.

create extension if not exists pg_trgm;
create extension if not exists pgcrypto;

create table tenants (
  id          uuid primary key default gen_random_uuid(),
  name        text not null,                 -- hospital group
  country     char(2) not null default 'GH',
  created_at  timestamptz not null default now()
);

create table facilities (
  id          uuid primary key default gen_random_uuid(),
  tenant_id   uuid not null references tenants(id),
  name        text not null,
  region      text,                          -- e.g. 'Greater Accra', for DHIMS2 reporting
  nhia_code   text,                          -- NHIA accreditation / facility code
  timezone    text not null default 'Africa/Accra'
);

create table staff (
  id            uuid primary key default gen_random_uuid(),
  tenant_id     uuid not null references tenants(id),
  facility_id   uuid not null references facilities(id),
  idp_subject   text not null unique,        -- Neon Auth / eco accounts user id
  full_name     text not null,
  role          text not null,               -- 'front_desk','doctor','nurse','lab','pharmacist','billing','admin'
  active        boolean not null default true
);

create table role_permissions (
  tenant_id   uuid not null references tenants(id),
  role        text not null,
  permission  text not null,
  primary key (tenant_id, role, permission)
);

-- Pre-tenant lookup. SECURITY DEFINER bypasses RLS for exactly this query.
create function resolve_staff(subject text)
returns table (tenant_id uuid, facility_id uuid, staff_id uuid, permissions text[])
language sql stable security definer set search_path = public as $$
  select s.tenant_id, s.facility_id, s.id,
         coalesce(array_agg(rp.permission) filter (where rp.permission is not null), '{}')
  from staff s
  left join role_permissions rp on rp.tenant_id = s.tenant_id and rp.role = s.role
  where s.idp_subject = subject and s.active
  group by s.tenant_id, s.facility_id, s.id
$$;

create table mrn_counters (
  tenant_id uuid not null references tenants(id),
  year      int  not null,
  last      bigint not null,
  primary key (tenant_id, year)
);

create table patients (
  id                     uuid primary key default gen_random_uuid(),
  tenant_id              uuid not null references tenants(id),
  registered_at_facility uuid not null references facilities(id),
  mrn                    text not null,
  given_name             text not null,
  other_names            text not null default '',
  family_name            text not null,
  search_name            text not null,      -- canonical sorted tokens, maintained by the app
  sex                    text not null check (sex in ('female','male','other')),
  birth_date             date not null,
  birth_date_estimated   boolean not null default false,
  phone                  text not null,      -- E.164
  ghana_card             text,               -- GHA-XXXXXXXXX-X
  nhis_number            text,
  emergency_name         text,
  emergency_phone        text,
  created_at             timestamptz not null default now(),
  unique (tenant_id, mrn),
  unique (tenant_id, ghana_card)
);
create index patients_search_trgm on patients using gin (search_name gin_trgm_ops);
create index patients_phone on patients (tenant_id, phone);
create index patients_nhis on patients (tenant_id, nhis_number) where nhis_number is not null;

create table queue_counters (
  tenant_id     uuid not null,
  facility_id   uuid not null,
  service_point text not null,
  day           date not null,
  last          int  not null,
  primary key (tenant_id, facility_id, service_point, day)
);

create table queue_tokens (
  id                   uuid primary key default gen_random_uuid(),
  tenant_id            uuid not null references tenants(id),
  facility_id          uuid not null references facilities(id),
  number               text not null,
  patient_id           uuid not null references patients(id),
  patient_display_name text not null,        -- "Ama M." only; shown on public screens
  service_point        text not null,
  priority             smallint not null default 0,
  status               text not null check (status in ('waiting','called','in_consult','done','no_show')),
  room                 text,
  issued_at            timestamptz not null,
  called_at            timestamptz,
  consult_started_at   timestamptz,
  finished_at          timestamptz
);
create index queue_tokens_board on queue_tokens (facility_id, service_point, issued_at);

-- Append-only. nkwa_app may insert and select, never update/delete.
create table audit_events (
  id          bigint generated always as identity primary key,
  at          timestamptz not null default now(),
  tenant_id   uuid not null,
  facility_id uuid not null,
  staff_id    uuid not null,
  action      text not null,
  resource    text not null,
  subject_id  uuid,
  reason      text,
  meta        jsonb not null default '{}',
  check (action <> 'break_glass' or reason is not null)
);
create index audit_events_subject on audit_events (tenant_id, subject_id, at desc);

-- Row-level security
do $$
declare t text;
begin
  foreach t in array array['facilities','staff','role_permissions','mrn_counters','patients',
                           'queue_counters','queue_tokens','audit_events']
  loop
    execute format('alter table %I enable row level security', t);
    execute format($p$create policy tenant_isolation on %I
      using (tenant_id = current_setting('app.tenant_id', true)::uuid)
      with check (tenant_id = current_setting('app.tenant_id', true)::uuid)$p$, t);
  end loop;
end $$;

do $$ begin
  if not exists (select from pg_roles where rolname = 'nkwa_app') then
    create role nkwa_app nologin;
  end if;
end $$;
grant select, insert, update on all tables in schema public to nkwa_app;
revoke update, delete on audit_events from nkwa_app;
grant usage on all sequences in schema public to nkwa_app;
grant execute on function resolve_staff(text) to nkwa_app;
grant nkwa_app to current_user; -- lets the API's login role SET ROLE nkwa_app
