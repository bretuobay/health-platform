-- Dev/test seed. Idempotent. Two tenants so tenant-isolation tests have
-- something to leak. Staff idp_subjects match AUTH_MODE=dev tokens: "dev:<subject>".

insert into tenants (id, name) values
  ('00000000-0000-0000-0000-0000000000a1', 'Asafo Hospital Group'),
  ('00000000-0000-0000-0000-0000000000b1', 'Other Tenant Clinic')
on conflict do nothing;

insert into facilities (id, tenant_id, name, region) values
  ('00000000-0000-0000-0000-0000000000a2', '00000000-0000-0000-0000-0000000000a1', 'Asafo Hospital (Main)', 'Eastern'),
  ('00000000-0000-0000-0000-0000000000a3', '00000000-0000-0000-0000-0000000000a1', 'Asafo Polyclinic (Koforidua)', 'Eastern'),
  ('00000000-0000-0000-0000-0000000000b2', '00000000-0000-0000-0000-0000000000b1', 'Other Clinic', 'Greater Accra')
on conflict do nothing;

insert into role_permissions (tenant_id, role, permission)
select t.id, r.role, r.permission
from tenants t
cross join (values
  ('front_desk', 'patient:read'), ('front_desk', 'patient:write'), ('front_desk', 'queue:manage'),
  ('doctor', 'patient:read'), ('doctor', 'queue:manage'), ('doctor', 'patient:break_glass'),
  ('nurse', 'patient:read'), ('nurse', 'queue:manage'),
  ('admin', 'patient:read'), ('admin', 'patient:write'), ('admin', 'queue:manage'),
  ('doctor', 'encounter:read'), ('doctor', 'encounter:write'),
  ('nurse', 'encounter:read'), ('nurse', 'encounter:write'),
  ('front_desk', 'billing:manage'), ('front_desk', 'encounter:read'),
  ('billing', 'patient:read'), ('billing', 'encounter:read'), ('billing', 'billing:manage'),
  ('admin', 'encounter:read'), ('admin', 'billing:manage')
) as r(role, permission)
on conflict do nothing;

insert into staff (tenant_id, facility_id, idp_subject, full_name, role) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a2', 'front-desk-1', 'Abena Front Desk', 'front_desk'),
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a2', 'doctor-1', 'Dr. Kwame Mensah', 'doctor'),
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a2', 'nurse-1', 'Nurse Efua Owusu', 'nurse'),
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a2', 'admin-1', 'Yaw Administrator', 'admin'),
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a2', 'billing-1', 'Akua Billing', 'billing'),
  ('00000000-0000-0000-0000-0000000000b1', '00000000-0000-0000-0000-0000000000b2', 'other-1', 'Other Tenant Staff', 'front_desk')
on conflict (idp_subject) do nothing;
