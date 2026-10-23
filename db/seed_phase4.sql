-- Phase 4: reporting + FHIR permissions; a patient-portal account role. Idempotent.
insert into role_permissions (tenant_id, role, permission)
select t.id, r.role, r.permission from tenants t cross join (values
  ('admin', 'reports:view'), ('admin', 'fhir:read'), ('billing', 'reports:view'), ('doctor', 'fhir:read')
) as r(role, permission) on conflict do nothing;
