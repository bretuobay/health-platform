-- Reference + catalogue seed. Idempotent.
-- ICD-10: common Ghanaian OPD diagnoses (subset; full WHO list is a later import).
insert into icd10_codes (code, title) values
  ('B50.9', 'Plasmodium falciparum malaria, unspecified'),
  ('B54',   'Unspecified malaria'),
  ('A01.0', 'Typhoid fever'),
  ('A09',   'Infectious gastroenteritis and colitis, unspecified'),
  ('J06.9', 'Acute upper respiratory infection, unspecified'),
  ('J18.9', 'Pneumonia, unspecified organism'),
  ('J45.9', 'Asthma, unspecified'),
  ('I10',   'Essential (primary) hypertension'),
  ('E11.9', 'Type 2 diabetes mellitus without complications'),
  ('D64.9', 'Anaemia, unspecified'),
  ('D57.1', 'Sickle-cell disease without crisis'),
  ('N39.0', 'Urinary tract infection, site not specified'),
  ('K29.7', 'Gastritis, unspecified'),
  ('M54.5', 'Low back pain'),
  ('R50.9', 'Fever, unspecified'),
  ('R51',   'Headache'),
  ('L30.9', 'Dermatitis, unspecified'),
  ('H10.9', 'Conjunctivitis, unspecified'),
  ('O80',   'Encounter for full-term uncomplicated delivery'),
  ('Z34.9', 'Supervision of normal pregnancy, unspecified'),
  ('B20',   'HIV disease'),
  ('A15.0', 'Tuberculosis of lung'),
  ('K02.9', 'Dental caries, unspecified'),
  ('T14.9', 'Injury, unspecified')
on conflict do nothing;

-- Catalogue for tenant A (prices in pesewas; NHIS prices illustrative, not the real G-DRG tariff).
insert into catalog_items (tenant_id, kind, code, name, ingredient, unit, price_cash_pesewas, price_nhis_pesewas, nhis_gdrg)
select '00000000-0000-0000-0000-0000000000a1', kind, code, name, ingredient, unit, cash, nhis, gdrg
from (values
  ('consultation', 'CONS-GP',  'GP consultation',               null,           null,  8000,  4500, 'OPDC01A'),
  ('lab',          'LAB-MRDT', 'Malaria RDT',                   null,           null,  2500,  1200, null),
  ('lab',          'LAB-FBC',  'Full blood count',              null,           null,  6000,  3000, null),
  ('lab',          'LAB-WIDAL','Widal test',                    null,           null,  4000,  null, null),
  ('lab',          'LAB-FBS',  'Fasting blood sugar',           null,           null,  2000,  1000, null),
  ('lab',          'LAB-UA',   'Urinalysis',                    null,           null,  2500,  1200, null),
  ('imaging',      'IMG-CXR',  'Chest X-ray',                   null,           null, 15000,  8000, null),
  ('drug',         'DRG-AL',   'Artemether/Lumefantrine 20/120mg', 'artemether', 'tab',  150,    80, 'ARTLUM1'),
  ('drug',         'DRG-PCM',  'Paracetamol 500mg',             'paracetamol',  'tab',   20,    10, 'PARACE1'),
  ('drug',         'DRG-AMX',  'Amoxicillin 500mg',             'amoxicillin',  'cap',   80,    40, 'AMOXYC1'),
  ('drug',         'DRG-CIP',  'Ciprofloxacin 500mg',           'ciprofloxacin','tab',  120,    60, 'CIPROF1'),
  ('drug',         'DRG-AML',  'Amlodipine 5mg',                'amlodipine',   'tab',   60,    30, 'AMLODI1'),
  ('drug',         'DRG-MET',  'Metformin 500mg',               'metformin',    'tab',   40,    20, 'METFOR1'),
  ('drug',         'DRG-IBU',  'Ibuprofen 400mg',               'ibuprofen',    'tab',   30,  null, null)
) as v(kind, code, name, ingredient, unit, cash, nhis, gdrg)
on conflict (tenant_id, code) do nothing;
