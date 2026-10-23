import 'package:nkwa_core/nkwa_core.dart';

import 'demo_repositories.dart';

/// In-memory encounter + billing, sharing state the way the real outbox does:
/// every order becomes a charge at the NHIS or cash tariff.
class DemoClinic implements EncounterRepository, BillingRepository {
  DemoClinic(this._patients);
  final DemoPatientRepository _patients;

  static const _catalog = [
    (CatalogItem('c1', OrderKind.consultation, 'CONS-GP', 'GP consultation'), 8000, 4500),
    (CatalogItem('l1', OrderKind.lab, 'LAB-MRDT', 'Malaria RDT'), 2500, 1200),
    (CatalogItem('l2', OrderKind.lab, 'LAB-FBC', 'Full blood count'), 6000, 3000),
    (CatalogItem('l3', OrderKind.lab, 'LAB-WIDAL', 'Widal test'), 4000, null),
    (CatalogItem('l4', OrderKind.lab, 'LAB-FBS', 'Fasting blood sugar'), 2000, 1000),
    (CatalogItem('i1', OrderKind.imaging, 'IMG-CXR', 'Chest X-ray'), 15000, 8000),
    (CatalogItem('d1', OrderKind.drug, 'DRG-AL', 'Artemether/Lumefantrine 20/120mg', ingredient: 'artemether', unit: 'tab'), 150, 80),
    (CatalogItem('d2', OrderKind.drug, 'DRG-PCM', 'Paracetamol 500mg', ingredient: 'paracetamol', unit: 'tab'), 20, 10),
    (CatalogItem('d3', OrderKind.drug, 'DRG-AMX', 'Amoxicillin 500mg', ingredient: 'amoxicillin', unit: 'cap'), 80, 40),
    (CatalogItem('d4', OrderKind.drug, 'DRG-AML', 'Amlodipine 5mg', ingredient: 'amlodipine', unit: 'tab'), 60, 30),
    (CatalogItem('d5', OrderKind.drug, 'DRG-IBU', 'Ibuprofen 400mg', ingredient: 'ibuprofen', unit: 'tab'), 30, null),
  ];
  static const _icd = [
    Diagnosis('B50.9', 'Plasmodium falciparum malaria, unspecified'), Diagnosis('A01.0', 'Typhoid fever'),
    Diagnosis('J06.9', 'Acute upper respiratory infection, unspecified'), Diagnosis('I10', 'Essential (primary) hypertension'),
    Diagnosis('E11.9', 'Type 2 diabetes mellitus without complications'), Diagnosis('A09', 'Infectious gastroenteritis'),
    Diagnosis('N39.0', 'Urinary tract infection'), Diagnosis('R50.9', 'Fever, unspecified'), Diagnosis('D64.9', 'Anaemia, unspecified'),
  ];
  static const _allergies = {'1': ['amoxicillin']}; // Ama Mensah is allergic to amoxicillin

  final _encounters = <String, _Enc>{};
  var _seq = 0;

  @override
  Future<Result<Encounter>> open({required String patientId, String? tokenId}) async {
    final existing = _encounters.values.where((e) => tokenId != null && e.enc.tokenId == tokenId).firstOrNull;
    if (existing != null) return Ok(existing.enc);
    final p = _patients.byId(patientId);
    final enc = Encounter('e${++_seq}', patientId, p?.nhisNumber != null ? Payer.nhis : Payer.cash, 'open', DateTime.now(),
        tokenId: tokenId);
    final e = _encounters[enc.id] = _Enc(enc, p?.fullName ?? 'Patient', p?.mrn ?? '');
    _order(e, _catalog.first.$1, 1);
    return Ok(enc);
  }

  void _order(_Enc e, CatalogItem item, int qty, {String? instructions, String? override}) {
    final o = ClinicalOrder('o${++_seq}', item, qty, 'ordered', instructions: instructions, overrideReason: override);
    e.orders.add(o);
    final (_, cash, nhis) = _catalog.firstWhere((c) => c.$1.id == item.id);
    final useNhis = e.enc.payer == Payer.nhis && nhis != null;
    final unit = useNhis ? nhis : cash;
    e.charges.add(Charge('ch${o.id}', item.name, qty, Pesewas(unit), Pesewas(unit * qty), useNhis ? Payer.nhis : Payer.cash));
  }

  Result<_Enc> _get(String id) {
    final e = _encounters[id];
    return e == null ? const Err(ValidationFailure('Encounter not found')) : Ok(e);
  }

  @override
  Future<Result<EncounterSummary>> summary(String id) async => switch (_get(id)) {
        Ok(value: final e) => Ok(EncounterSummary(
            e.closed ? Encounter(e.enc.id, e.enc.patientId, e.enc.payer, 'closed', e.enc.openedAt, tokenId: e.enc.tokenId) : e.enc,
            _allergies[e.enc.patientId] ?? const [], List.of(e.vitals),
            List.of(e.notes), List.of(e.diagnoses), List.of(e.orders))),
        Err(:final failure) => Err(failure),
      };

  @override
  Future<Result<List<VitalsFlag>>> recordVitals(String id, Vitals v) async {
    final e = _encounters[id]!;
    final flags = <VitalsFlag>[
      if (v.systolic != null && v.diastolic != null && (v.systolic! >= 180 || v.diastolic! >= 120))
        VitalsFlag('bp', FlagLevel.critical, 'BP ${v.systolic}/${v.diastolic}: hypertensive crisis range')
      else if (v.systolic != null && v.diastolic != null && (v.systolic! >= 140 || v.diastolic! >= 90))
        VitalsFlag('bp', FlagLevel.warning, 'BP ${v.systolic}/${v.diastolic}: raised'),
      if (v.tempC != null && v.tempC! >= 39.5) VitalsFlag('temp', FlagLevel.critical, 'Temp ${v.tempC}°C: high fever')
      else if (v.tempC != null && v.tempC! >= 38) VitalsFlag('temp', FlagLevel.warning, 'Temp ${v.tempC}°C: fever'),
      if (v.spo2 != null && v.spo2! < 90) VitalsFlag('spo2', FlagLevel.critical, 'SpO₂ ${v.spo2}%: hypoxia')
      else if (v.spo2 != null && v.spo2! < 94) VitalsFlag('spo2', FlagLevel.warning, 'SpO₂ ${v.spo2}%: low'),
    ];
    e.vitals.add(Vitals(systolic: v.systolic, diastolic: v.diastolic, pulse: v.pulse, tempC: v.tempC, respRate: v.respRate,
        spo2: v.spo2, weightKg: v.weightKg, recordedAt: DateTime.now(), flags: flags));
    return Ok(flags);
  }

  @override
  Future<Result<void>> addNote(String id, Map<String, String> body) async {
    _encounters[id]!.notes.add(ClinicalNote('n${++_seq}', 'soap', body, DateTime.now()));
    return const Ok(null);
  }

  @override
  Future<Result<void>> addDiagnosis(String id, String code, {bool primary = false}) async {
    final e = _encounters[id]!;
    final d = _icd.firstWhere((d) => d.code == code);
    e.diagnoses
      ..removeWhere((x) => x.code == code)
      ..add(Diagnosis(d.code, d.title, primary: primary || e.diagnoses.isEmpty));
    return const Ok(null);
  }

  @override
  Future<Result<OrderOutcome>> placeOrder(String id, String itemId,
      {int quantity = 1, String? instructions, String? overrideReason}) async {
    final e = _encounters[id]!;
    final item = _catalog.firstWhere((c) => c.$1.id == itemId).$1;
    final allergic = (_allergies[e.enc.patientId] ?? const []).where((a) => item.ingredient == a).firstOrNull;
    if (allergic != null && (overrideReason == null || overrideReason.trim().isEmpty)) {
      return Ok(AllergyBlocked(allergic, 'Patient is allergic to $allergic (ordered ${item.name})'));
    }
    _order(e, item, quantity, instructions: instructions, override: overrideReason);
    return Ok(OrderPlaced(e.orders.last));
  }

  @override
  Future<Result<void>> close(String id) async {
    final e = _encounters[id]!;
    if (e.diagnoses.isEmpty) return const Err(ValidationFailure('Add a diagnosis before finishing the consultation'));
    e.closed = true;
    return const Ok(null);
  }

  @override
  Future<Result<List<Diagnosis>>> searchIcd10(String q) async => Ok(_icd
      .where((d) => '${d.code} ${d.title}'.toLowerCase().contains(q.toLowerCase()))
      .toList());

  @override
  Future<Result<List<CatalogItem>>> catalog({OrderKind? kind, String q = ''}) async => Ok([
        for (final (item, _, _) in _catalog)
          if ((kind == null || item.kind == kind) && item.name.toLowerCase().contains(q.toLowerCase())) item,
      ]);

  // ── Billing ──
  Bill _bill(_Enc e) {
    int sum(Payer p) => e.charges.where((c) => c.payer == p).fold(0, (t, c) => t + c.amount.value);
    final paid = e.payments.where((p) => p.status == PaymentStatus.succeeded).fold(0, (t, p) => t + p.amount.value);
    return Bill(e.enc.id, List.of(e.charges), List.of(e.payments), Pesewas(sum(Payer.cash)), Pesewas(sum(Payer.nhis)),
        Pesewas(paid), Pesewas(sum(Payer.cash) - paid));
  }

  @override
  Future<Result<List<BillRow>>> today() async => Ok([
        for (final e in _encounters.values.toList().reversed) _row(e),
      ]);

  BillRow _row(_Enc e) {
    final b = _bill(e);
    return BillRow(e.enc.id, e.enc.patientId, e.name, e.mrn, e.enc.payer, b.patientTotal, b.paid, b.balance, e.enc.openedAt);
  }

  @override
  Future<Result<Bill>> bill(String id) async => switch (_get(id)) {
        Ok(value: final e) => Ok(_bill(e)),
        Err(:final failure) => Err(failure),
      };

  @override
  Future<Result<(PaymentRecord, String)>> pay(String id, Pesewas amount, PaymentMethod method,
      {String? phone, String? network}) async {
    final e = _encounters[id]!;
    if (amount.value <= 0 || amount.value > _bill(e).balance.value) {
      return const Err(ValidationFailure('Amount exceeds the balance'));
    }
    await Future<void>.delayed(const Duration(milliseconds: 600));
    final p = PaymentRecord('p${++_seq}', amount, method, PaymentStatus.succeeded,
        providerRef: method == PaymentMethod.cash ? null : 'NKW-DEMO$_seq');
    e.payments.add(p);
    return Ok((p, method == PaymentMethod.momo ? 'Sandbox: MoMo approved' : ''));
  }
}

class _Enc {
  _Enc(this.enc, this.name, this.mrn);
  final Encounter enc;
  final String name, mrn;
  final vitals = <Vitals>[];
  final notes = <ClinicalNote>[];
  final diagnoses = <Diagnosis>[];
  final orders = <ClinicalOrder>[];
  final charges = <Charge>[];
  final payments = <PaymentRecord>[];
  bool closed = false;
}
