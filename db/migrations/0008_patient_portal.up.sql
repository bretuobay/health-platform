-- Patient portal: patients act on their own records (and their family's,
-- via a shared phone). Audit and payments must allow a non-staff actor.
alter table audit_events alter column staff_id drop not null;
alter table audit_events add column actor text;          -- 'patient:+233…' when not staff
alter table audit_events add constraint audit_actor_present check (staff_id is not null or actor is not null);
alter table payments alter column received_by drop not null;
alter table payments add column paid_by_patient boolean not null default false;
