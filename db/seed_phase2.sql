-- Phase 2 reference + demo data for tenant A. Idempotent.

update staff set phone = '+233244000001' where idp_subject = 'doctor-1' and phone is null;

insert into role_permissions (tenant_id, role, permission)
select t.id, r.role, r.permission from tenants t cross join (values
  ('lab', 'patient:read'), ('lab', 'lab:read'), ('lab', 'lab:work'), ('lab', 'lab:verify'),
  ('pharmacist', 'patient:read'), ('pharmacist', 'pharmacy:dispense'), ('pharmacist', 'pharmacy:stock'),
  ('billing', 'claims:manage'), ('admin', 'claims:manage'), ('admin', 'pharmacy:stock'),
  ('doctor', 'lab:read'), ('nurse', 'lab:read'), ('doctor', 'lab:verify')
) as r(role, permission) on conflict do nothing;

insert into staff (tenant_id, facility_id, idp_subject, full_name, role) values
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a2', 'lab-1', 'Kojo Lab Scientist', 'lab'),
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a2', 'lab-2', 'Esi Lab Supervisor', 'lab'),
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000a2', 'pharmacist-1', 'Adjoa Pharmacist', 'pharmacist')
on conflict (idp_subject) do nothing;

-- Lab analytes (adult ranges; illustrative, to be reviewed by the lab lead).
insert into lab_analytes (tenant_id, item_id, code, name, unit, value_type, choices, abnormal_choices,
                          ref_low, ref_high, crit_low, crit_high, sort)
select i.tenant_id, i.id, a.code, a.name, a.unit, a.vt, a.choices, a.abn, a.rl, a.rh, a.cl, a.ch, a.sort
from catalog_items i join (values
  ('LAB-MRDT', '70569-9', 'Malaria antigen (RDT)', null, 'choice', '{negative,positive}'::text[], '{positive}'::text[], null::numeric, null::numeric, null::numeric, null::numeric, 1),
  ('LAB-FBC',  '718-7',   'Haemoglobin', 'g/dL', 'numeric', null, null, 12.0, 17.5, 7.0, 20.0, 1),
  ('LAB-FBC',  '6690-2',  'White cell count', '×10⁹/L', 'numeric', null, null, 4.0, 11.0, 2.0, 30.0, 2),
  ('LAB-FBC',  '777-3',   'Platelets', '×10⁹/L', 'numeric', null, null, 150, 400, 50, 1000, 3),
  ('LAB-WIDAL','5765-3',  'Widal (S. Typhi O)', 'titre', 'choice', '{"<1:80","1:80","1:160",">=1:320"}'::text[], '{"1:160",">=1:320"}'::text[], null, null, null, null, 1),
  ('LAB-FBS',  '1558-6',  'Fasting glucose', 'mmol/L', 'numeric', null, null, 3.9, 5.5, 2.5, 25.0, 1),
  ('LAB-UA',   '5792-7',  'Urine glucose', null, 'choice', '{negative,trace,+,++,+++}'::text[], '{+,++,+++}'::text[], null, null, null, null, 1),
  ('LAB-UA',   '5804-0',  'Urine protein', null, 'choice', '{negative,trace,+,++,+++}'::text[], '{+,++,+++}'::text[], null, null, null, null, 2)
) as a(item_code, code, name, unit, vt, choices, abn, rl, rh, cl, ch, sort) on a.item_code = i.code
where i.tenant_id = '00000000-0000-0000-0000-0000000000a1'
on conflict (item_id, code) do nothing;

-- Pharmacy stock at the main facility: one near-expiry and one expired batch to exercise FEFO.
insert into stock_batches (tenant_id, facility_id, item_id, batch_no, expires_on, qty_on_hand)
select i.tenant_id, '00000000-0000-0000-0000-0000000000a2', i.id, b.batch, b.exp, b.qty
from catalog_items i join (values
  ('DRG-AL',  'AL-2407', current_date + 20,  30),
  ('DRG-AL',  'AL-2502', current_date + 400, 500),
  ('DRG-AL',  'AL-2311', current_date - 10,  48),
  ('DRG-PCM', 'PC-2501', current_date + 300, 2000),
  ('DRG-AMX', 'AM-2412', current_date + 150, 300),
  ('DRG-CIP', 'CP-2410', current_date + 90,  40),
  ('DRG-AML', 'AD-2505', current_date + 500, 600),
  ('DRG-MET', 'MF-2503', current_date + 420, 25),
  ('DRG-IBU', 'IB-2502', current_date + 380, 400)
) as b(code, batch, exp, qty) on b.code = i.code
where i.tenant_id = '00000000-0000-0000-0000-0000000000a1'
on conflict (facility_id, item_id, batch_no) do nothing;

insert into stock_levels (tenant_id, facility_id, item_id, reorder_level)
select i.tenant_id, '00000000-0000-0000-0000-0000000000a2', i.id, r.lvl
from catalog_items i join (values ('DRG-AL', 200), ('DRG-PCM', 500), ('DRG-AMX', 100), ('DRG-CIP', 60),
  ('DRG-AML', 100), ('DRG-MET', 100), ('DRG-IBU', 100)) as r(code, lvl) on r.code = i.code
where i.tenant_id = '00000000-0000-0000-0000-0000000000a1'
on conflict do nothing;

-- Starter interaction pairs (alphabetical). NOT clinically exhaustive.
insert into drug_interactions (ingredient_a, ingredient_b, severity, note) values
  ('artemether', 'ciprofloxacin', 'moderate', 'Both can prolong the QT interval; consider ECG or an alternative.'),
  ('ciprofloxacin', 'ibuprofen', 'moderate', 'NSAIDs with quinolones raise seizure risk.'),
  ('amlodipine', 'ibuprofen', 'moderate', 'NSAIDs can blunt the antihypertensive effect.'),
  ('ibuprofen', 'metformin', 'moderate', 'NSAIDs may impair renal function and raise metformin levels.')
on conflict do nothing;
