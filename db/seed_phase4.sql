-- Phase 4: reporting + FHIR permissions; a patient-portal account role. Idempotent.
insert into role_permissions (tenant_id, role, permission)
select t.id, r.role, r.permission from tenants t cross join (values
  ('admin', 'reports:view'), ('admin', 'fhir:read'), ('billing', 'reports:view'), ('doctor', 'fhir:read')
) as r(role, permission) on conflict do nothing;

-- Phase 5: privacy officer duties (break-the-glass review, access reports) for admins.
insert into role_permissions (tenant_id, role, permission)
select t.id, r.role, r.permission from tenants t cross join (values
  ('admin', 'security:review'), ('front_desk', 'consent:manage'), ('admin', 'consent:manage')
) as r(role, permission) on conflict do nothing;
