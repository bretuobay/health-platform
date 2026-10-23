-- Phase 3 seed: accommodation tariffs, wards, beds, nurse/ward permissions. Idempotent.

insert into catalog_items (tenant_id, kind, code, name, price_cash_pesewas, price_nhis_pesewas, nhis_gdrg)
values
  ('00000000-0000-0000-0000-0000000000a1', 'accommodation', 'ACC-GEN',  'General ward (per night)',      15000,  9000, 'IPDACC01'),
  ('00000000-0000-0000-0000-0000000000a1', 'accommodation', 'ACC-SEMI', 'Semi-private ward (per night)', 30000,  9000, 'IPDACC01'),
  ('00000000-0000-0000-0000-0000000000a1', 'accommodation', 'ACC-PRIV', 'Private room (per night)',      60000,  null, null)
on conflict (tenant_id, code) do nothing;

insert into wards (tenant_id, facility_id, name, bed_class, tariff_item)
select '00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a2', w.name, w.cls, i.id
from (values ('Female Medical', 'general', 'ACC-GEN'), ('Male Medical', 'general', 'ACC-GEN'),
             ('Paediatrics', 'general', 'ACC-GEN'), ('Private Wing', 'private', 'ACC-PRIV')) as w(name, cls, code)
join catalog_items i on i.code = w.code and i.tenant_id = '00000000-0000-0000-0000-0000000000a1'
on conflict (facility_id, name) do nothing;

insert into beds (tenant_id, ward_id, label, status)
select w.tenant_id, w.id, b.label, b.status
from wards w
cross join lateral (
  select 'B-' || lpad(n::text, 2, '0') as label,
         case when w.name = 'Female Medical' and n = 3 then 'cleaning'
              when w.name = 'Male Medical' and n = 6 then 'maintenance' else 'available' end as status
  from generate_series(1, case when w.name = 'Private Wing' then 4 else 8 end) n
) b
where w.tenant_id = '00000000-0000-0000-0000-0000000000a1'
on conflict (ward_id, label) do nothing;

insert into role_permissions (tenant_id, role, permission)
select t.id, r.role, r.permission from tenants t cross join (values
  ('doctor', 'ipd:admit'), ('doctor', 'ipd:discharge'), ('doctor', 'ipd:ward'),
  ('nurse', 'ipd:ward'), ('nurse', 'ipd:mar'), ('nurse', 'ipd:beds'),
  ('admin', 'ipd:beds'), ('front_desk', 'ipd:beds'), ('billing', 'ipd:beds')
) as r(role, permission) on conflict do nothing;
