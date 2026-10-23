import 'dart:async';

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

  void _order(_Enc e, CatalogItem item, int qty, {String? instructions, String? override, String? frequency, int? days}) {
    final o = ClinicalOrder('o${++_seq}', item, qty, 'ordered',
        instructions: instructions, overrideReason: override, frequency: frequency, durationDays: days);
    e.orders.add(o);
    final (_, cash, nhis) = _catalog.firstWhere((c) => c.$1.id == item.id);
    final useNhis = e.enc.payer == Payer.nhis && nhis != null;
    final unit = useNhis ? nhis : cash;
    e.charges.add(Charge('ch${o.id}', item.name, qty, Pesewas(unit), Pesewas(unit * qty), useNhis ? Payer.nhis : Payer.cash));
  }

  /// Opens an inpatient encounter (demo admission). No consultation fee: IPD bills by the night.
  Encounter _openIpd(String patientId) {
    final p = _patients.byId(patientId);
    final enc = Encounter('e${++_seq}', patientId, p?.nhisNumber != null ? Payer.nhis : Payer.cash, 'open', DateTime.now(),
        kind: 'ipd');
    _encounters[enc.id] = _Enc(enc, p?.fullName ?? 'Patient', p?.mrn ?? '');
    return enc;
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

  static const _interactions = {
    ('ibuprofen', 'amlodipine'): 'NSAIDs can blunt the antihypertensive effect.',
    ('ibuprofen', 'artemether'): 'Demo pair: monitor for adverse effects.',
  };

  @override
  Future<Result<OrderOutcome>> placeOrder(String id, String itemId,
      {int quantity = 1, String? instructions, String? overrideReason, String? interactionOverride,
      String? frequency, int? durationDays}) async {
    final e = _encounters[id]!;
    if (e.enc.inpatient && _catalog.firstWhere((c) => c.$1.id == itemId).$1.kind == OrderKind.drug && frequency == null) {
      return const Err(ValidationFailure('Inpatient prescriptions need a frequency (od, bd, tds, qds, stat or prn)'));
    }
    final item = _catalog.firstWhere((c) => c.$1.id == itemId).$1;
    final allergic = (_allergies[e.enc.patientId] ?? const []).where((a) => item.ingredient == a).firstOrNull;
    if (allergic != null && (overrideReason == null || overrideReason.trim().isEmpty)) {
      return Ok(AllergyBlocked(allergic, 'Patient is allergic to $allergic (ordered ${item.name})'));
    }
    final hits = [
      for (final o in e.orders.where((o) => o.item.kind == OrderKind.drug))
        for (final MapEntry(key: (a, b), :value) in _interactions.entries)
          if ((a == item.ingredient && b == o.item.ingredient) || (b == item.ingredient && a == o.item.ingredient))
            (withDrug: o.item.name, severity: 'moderate', note: value),
    ];
    if (hits.isNotEmpty && (interactionOverride == null || interactionOverride.trim().isEmpty)) {
      return Ok(InteractionBlocked(hits));
    }
    _order(e, item, quantity, instructions: instructions, override: overrideReason, frequency: frequency, days: durationDays);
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
  Encounter enc;
  final String name, mrn;
  final vitals = <Vitals>[];
  final notes = <ClinicalNote>[];
  final diagnoses = <Diagnosis>[];
  final orders = <ClinicalOrder>[];
  final charges = <Charge>[];
  final payments = <PaymentRecord>[];
  bool closed = false;
}

// ── Demo lab / pharmacy / claims (same library: shares DemoClinic state) ──

typedef _Analyte = ({String id, String name, String? unit, List<String> choices, List<String> abnormal,
    double? lo, double? hi, double? critLo, double? critHi});

class DemoOps implements LabRepository, PharmacyRepository, ClaimsRepository, IpdRepository, ReportsRepository, SecurityRepository {
  DemoOps(this._clinic);
  final DemoClinic _clinic;

  static final Map<String, List<_Analyte>> _analytes = {
    'l1': [(id: 'a1', name: 'Malaria antigen (RDT)', unit: null, choices: ['negative', 'positive'], abnormal: ['positive'], lo: null, hi: null, critLo: null, critHi: null)],
    'l2': [
      (id: 'a2', name: 'Haemoglobin', unit: 'g/dL', choices: <String>[], abnormal: <String>[], lo: 12.0, hi: 17.5, critLo: 7.0, critHi: 20.0),
      (id: 'a3', name: 'White cell count', unit: '×10⁹/L', choices: <String>[], abnormal: <String>[], lo: 4.0, hi: 11.0, critLo: 2.0, critHi: 30.0),
      (id: 'a4', name: 'Platelets', unit: '×10⁹/L', choices: <String>[], abnormal: <String>[], lo: 150.0, hi: 400.0, critLo: 50.0, critHi: 1000.0),
    ],
    'l3': [(id: 'a5', name: 'Widal (S. Typhi O)', unit: 'titre', choices: ['<1:80', '1:80', '1:160', '>=1:320'], abnormal: ['1:160', '>=1:320'], lo: null, hi: null, critLo: null, critHi: null)],
    'l4': [(id: 'a6', name: 'Fasting glucose', unit: 'mmol/L', choices: <String>[], abnormal: <String>[], lo: 3.9, hi: 5.5, critLo: 2.5, critHi: 25.0)],
  };
  final _acc = <String, String>{};
  final _values = <String, Map<String, (String, LabFlag)>>{};
  final _status = <String, String>{}; // orderId → lab/pharmacy status override
  var _seq = 0;

  Iterable<(_Enc, ClinicalOrder)> _orders(OrderKind k) sync* {
    for (final e in _clinic._encounters.values) {
      for (final o in e.orders.where((o) => o.item.kind == k)) {
        yield (e, o);
      }
    }
  }

  String _st(ClinicalOrder o) => _status[o.id] ?? o.status;

  // Lab
  @override
  Future<Result<List<LabWorkItem>>> worklist() async => Ok([
        for (final (e, o) in _orders(OrderKind.lab))
          LabWorkItem(o.id, o.item.name, _st(o), e.name, e.mrn, e.enc.openedAt,
              accession: _acc[o.id], analytes: _analytes[o.item.id]?.length ?? 0,
              resulted: _values[o.id]?.length ?? 0,
              critical: (_values[o.id]?.values ?? const []).any((v) => v.$2.critical)),
      ]);

  @override
  Future<Result<LabReport>> report(String id) async {
    final (_, o) = _orders(OrderKind.lab).firstWhere((x) => x.$2.id == id);
    return Ok(LabReport(o.id, o.item.name, _st(o), [
      for (final a in _analytes[o.item.id] ?? const <_Analyte>[])
        LabLine(a.id, a.name, a.choices.isEmpty ? 'numeric' : 'choice', unit: a.unit, choices: a.choices,
            refRange: a.lo == null ? null : '${a.lo}–${a.hi}', value: _values[id]?[a.id]?.$1, flag: _values[id]?[a.id]?.$2),
    ], accession: _acc[id], verified: _st(o) == 'completed'));
  }

  @override
  Future<Result<String>> collect(String id, {String specimen = 'blood'}) async {
    _status[id] = 'in_progress';
    return Ok(_acc[id] = 'L261023-${(++_seq).toString().padLeft(4, '0')}');
  }

  LabFlag _interpret(_Analyte a, String raw) {
    if (a.choices.isNotEmpty) return a.abnormal.contains(raw) ? LabFlag.abnormal : LabFlag.normal;
    final n = double.parse(raw);
    if (a.critLo != null && n < a.critLo!) return LabFlag.criticalLow;
    if (a.critHi != null && n > a.critHi!) return LabFlag.criticalHigh;
    if (a.lo != null && n < a.lo!) return LabFlag.low;
    if (a.hi != null && n > a.hi!) return LabFlag.high;
    return LabFlag.normal;
  }

  @override
  Future<Result<List<LabLine>>> enter(String id, Map<String, String> values) async {
    final (_, o) = _orders(OrderKind.lab).firstWhere((x) => x.$2.id == id);
    final out = <LabLine>[];
    for (final a in _analytes[o.item.id] ?? const <_Analyte>[]) {
      final raw = values[a.id]?.trim();
      if (raw == null || raw.isEmpty) continue;
      if (a.choices.isEmpty && double.tryParse(raw) == null) return Err(ValidationFailure('${a.name} must be a number'));
      final f = _interpret(a, raw);
      (_values[id] ??= {})[a.id] = (raw, f);
      out.add(LabLine(a.id, a.name, 'numeric', unit: a.unit, value: raw, flag: f));
    }
    return Ok(out);
  }

  @override
  Future<Result<void>> verify(String id) async {
    final (e, o) = _orders(OrderKind.lab).firstWhere((x) => x.$2.id == id);
    final as = _analytes[o.item.id] ?? const <_Analyte>[];
    if ((_values[id]?.length ?? 0) < as.length) return const Err(ValidationFailure('Enter all results before verifying'));
    _status[id] = 'completed';
    final i = e.orders.indexOf(o);
    e.orders[i] = ClinicalOrder(o.id, o.item, o.quantity, 'completed', instructions: o.instructions, results: [
      for (final a in as)
        ResultValue(a.name, _values[id]![a.id]!.$1, _values[id]![a.id]!.$2.wire, unit: a.unit,
            refRange: a.lo == null ? null : '${a.lo}–${a.hi}'),
    ]);
    return const Ok(null);
  }

  // Pharmacy
  final _stock = <String, List<(String batch, DateTime exp, int qty)>>{
    'd1': [('AL-2407', DateTime.now().add(const Duration(days: 20)), 30), ('AL-2502', DateTime.now().add(const Duration(days: 400)), 500),
      ('AL-2311', DateTime.now().subtract(const Duration(days: 10)), 48)],
    'd2': [('PC-2501', DateTime.now().add(const Duration(days: 300)), 2000)],
    'd3': [('AM-2412', DateTime.now().add(const Duration(days: 150)), 300)],
    'd4': [('AD-2505', DateTime.now().add(const Duration(days: 500)), 80)],
    'd5': [('IB-2502', DateTime.now().add(const Duration(days: 380)), 400)],
  };
  static const _reorder = {'d1': 200, 'd2': 500, 'd3': 100, 'd4': 100, 'd5': 100};

  int _usable(String itemId) =>
      (_stock[itemId] ?? const []).where((b) => b.$2.isAfter(DateTime.now())).fold(0, (t, b) => t + b.$3);

  @override
  Future<Result<List<Prescription>>> queue() async => Ok([
        for (final (e, o) in _orders(OrderKind.drug))
          if (_st(o) == 'ordered')
            Prescription(o.id, e.enc.id, e.name, e.mrn, o.item.name, o.quantity, e.enc.payer,
                _clinic._bill(e).balance, _usable(o.item.id), unit: o.item.unit, instructions: o.instructions),
      ]);

  @override
  Future<Result<List<(String, int)>>> dispense(String id) async {
    final (_, o) = _orders(OrderKind.drug).firstWhere((x) => x.$2.id == id);
    final batches = (_stock[o.item.id] ?? [])..sort((a, b) => a.$2.compareTo(b.$2));
    var left = o.quantity;
    final used = <(String, int)>[];
    if (_usable(o.item.id) < left) return Err(ValidationFailure('Need $left, ${_usable(o.item.id)} usable in stock'));
    for (var i = 0; i < batches.length && left > 0; i++) {
      final b = batches[i];
      if (!b.$2.isAfter(DateTime.now()) || b.$3 == 0) continue;
      final take = b.$3 < left ? b.$3 : left;
      batches[i] = (b.$1, b.$2, b.$3 - take);
      used.add((b.$1, take));
      left -= take;
    }
    _status[id] = 'completed';
    return Ok(used);
  }

  @override
  Future<Result<List<StockItem>>> stock() async => Ok([
        for (final (item, _, _) in DemoClinic._catalog.where((c) => c.$1.kind == OrderKind.drug))
          () {
            final bs = _stock[item.id] ?? const [];
            final now = DateTime.now();
            final usable = _usable(item.id);
            final expired = bs.where((b) => !b.$2.isAfter(now)).fold(0, (t, b) => t + b.$3);
            final soon = bs.where((b) => b.$2.isAfter(now) && b.$2.difference(now).inDays <= 60).fold(0, (t, b) => t + b.$3);
            final reorder = _reorder[item.id] ?? 0;
            return StockItem(item.id, item.code, item.name, usable, soon, expired, reorder, [
              if (reorder > 0 && usable <= reorder) StockAlert.lowStock,
              if (soon > 0) StockAlert.expiringSoon,
              if (expired > 0) StockAlert.expiredOnShelf,
            ], [for (final b in bs) if (b.$3 > 0) StockBatch(b.$1, b.$2, b.$3)], unit: item.unit);
          }(),
      ]);

  @override
  Future<Result<void>> receive(String itemId, String batchNo, DateTime expiresOn, int quantity) async {
    if (quantity <= 0 || !expiresOn.isAfter(DateTime.now())) return const Err(ValidationFailure('Check quantity and expiry'));
    (_stock[itemId] ??= []).add((batchNo, expiresOn, quantity));
    return const Ok(null);
  }

  // Inpatient
  final _beds = <String, (String ward, String cls, String label, BedStatus st)>{
    for (final (w, cls, n) in [('Female Medical', 'general', 8), ('Male Medical', 'general', 8), ('Private Wing', 'private', 4)])
      for (var i = 1; i <= n; i++)
        '$w/$i': (w, cls, 'B-${i.toString().padLeft(2, '0')}',
            w == 'Female Medical' && i == 3 ? BedStatus.cleaning : w == 'Male Medical' && i == 6 ? BedStatus.maintenance : BedStatus.available),
  };
  final _adm = <String, ({String patientId, String encId, String bed, String reason, DateTime at, String status, bool signed, bool takeHome, Map<String, String> summary, DateTime? started})>{};
  final _doses = <String, (DoseStatus, String?)>{}; // '$orderId@$due' → status
  final _boardChanges = StreamController<void>.broadcast();

  String? _occupantOf(String bed) =>
      _adm.entries.where((e) => e.value.bed == bed && e.value.status != 'discharged').map((e) => e.key).firstOrNull;

  BedBoard _board() {
    final wards = <String, List<BedView>>{};
    final cls = <String, String>{};
    _beds.forEach((id, b) {
      final aid = _occupantOf(id);
      final a = aid == null ? null : _adm[aid]!;
      final p = a == null ? null : _clinic._patients.byId(a.patientId);
      (wards[b.$1] ??= []).add(BedView(id, b.$3, b.$4, DateTime.now(),
          occupant: a == null ? null : Occupant(aid!, a.patientId, p?.fullName ?? 'Patient', p?.mrn ?? '', p?.sex.name ?? '', a.reason, a.status, a.at)));
      cls[b.$1] = b.$2;
    });
    final ws = [
      for (final MapEntry(:key, :value) in wards.entries)
        WardView(key, key, cls[key]!, value.where((b) => b.status == BedStatus.available).length,
            value.where((b) => b.status == BedStatus.occupied).length, value),
    ];
    final inService = _beds.values.where((b) => b.$4 != BedStatus.maintenance).length;
    final occ = _beds.values.where((b) => b.$4 == BedStatus.occupied).length;
    return BedBoard(ws, inService == 0 ? 0 : occ * 100 ~/ inService, occ, inService);
  }

  void _setBed(String id, BedStatus st) {
    final b = _beds[id]!;
    _beds[id] = (b.$1, b.$2, b.$3, st);
    _boardChanges.add(null);
  }

  @override
  Future<Result<BedBoard>> board() async => Ok(_board());

  @override
  Stream<BedBoard> watchBoard() async* {
    yield _board();
    yield* _boardChanges.stream.map((_) => _board());
  }

  @override
  Future<Result<void>> setBedStatus(String bedId, BedStatus status) async {
    final cur = _beds[bedId]!.$4;
    final ok = switch ((cur, status)) {
      (BedStatus.cleaning, BedStatus.available) || (BedStatus.available, BedStatus.maintenance) ||
      (BedStatus.maintenance, BedStatus.available) || (BedStatus.cleaning, BedStatus.maintenance) => true,
      _ => false,
    };
    if (!ok) return Err(ValidationFailure('Bed cannot go from ${cur.name} to ${status.name}'));
    _setBed(bedId, status);
    return const Ok(null);
  }

  @override
  Future<Result<(String, String)>> admit(
      {required String patientId, required String bedId, required String reason, String? sourceEncounterId}) async {
    if (_beds[bedId]!.$4 != BedStatus.available) return const Err(ValidationFailure('That bed is not available'));
    if (_adm.values.any((a) => a.patientId == patientId && a.status != 'discharged')) {
      return const Err(ValidationFailure('Patient is already admitted'));
    }
    final enc = _clinic._openIpd(patientId);
    final id = 'adm${++_seq}';
    _adm[id] = (patientId: patientId, encId: enc.id, bed: bedId, reason: reason, at: DateTime.now(), status: 'admitted',
        signed: false, takeHome: false, summary: const {}, started: null);
    _setBed(bedId, BedStatus.occupied);
    return Ok((id, enc.id));
  }

  @override
  Future<Result<void>> transfer(String admissionId, String bedId) async {
    final a = _adm[admissionId]!;
    if (_beds[bedId]!.$4 != BedStatus.available) return const Err(ValidationFailure('That bed is not available'));
    _setBed(a.bed, BedStatus.cleaning);
    _adm[admissionId] = (patientId: a.patientId, encId: a.encId, bed: bedId, reason: a.reason, at: a.at, status: a.status,
        signed: a.signed, takeHome: a.takeHome, summary: a.summary, started: a.started);
    _setBed(bedId, BedStatus.occupied);
    return const Ok(null);
  }

  static const _rounds = {'od': [8], 'bd': [8, 20], 'tds': [6, 14, 22], 'qds': [0, 6, 12, 18]};

  List<Dose> _dosesFor(String admissionId) {
    final a = _adm[admissionId]!;
    final e = _clinic._encounters[a.encId]!;
    final now = DateTime.now();
    final out = <Dose>[];
    for (final o in e.orders.where((o) => o.item.kind == OrderKind.drug && o.frequency != null)) {
      final hours = _rounds[o.frequency];
      final times = <DateTime>[];
      if (o.frequency == 'stat') times.add(a.at);
      if (hours != null) {
        final total = hours.length * (o.durationDays ?? 1);
        final start = DateTime(a.at.year, a.at.month, a.at.day);
        for (var d = 0; times.length < total; d++) {
          for (final h in hours) {
            final t = start.add(Duration(days: d, hours: h));
            if (!t.isBefore(a.at.subtract(const Duration(minutes: 1))) && times.length < total) times.add(t);
          }
        }
      }
      for (final t in times) {
        if (t.isBefore(now.subtract(const Duration(hours: 24))) || t.isAfter(now.add(const Duration(hours: 24)))) continue;
        final rec = _doses['${o.id}@$t'];
        final st = rec?.$1 ?? DoseStatus.due;
        out.add(Dose('${o.id}@$t', o.item.name, o.frequency!, st, t, instructions: o.instructions, note: rec?.$2,
            overdue: st == DoseStatus.due && now.isAfter(t.add(const Duration(hours: 1)))));
      }
    }
    return out..sort((x, y) => x.dueAt.compareTo(y.dueAt));
  }

  @override
  Future<Result<List<RoundPatient>>> round() async => Ok([
        for (final MapEntry(:key, :value) in _adm.entries)
          if (value.status != 'discharged')
            () {
              final ds = _dosesFor(key);
              final b = _beds[value.bed]!;
              final p = _clinic._patients.byId(value.patientId);
              final now = DateTime.now();
              return RoundPatient(key, p?.fullName ?? 'Patient', p?.mrn ?? '', b.$1, b.$3, value.reason, value.status, value.at,
                  ds.where((d) => d.status == DoseStatus.due && !d.overdue && d.dueAt.isBefore(now.add(const Duration(hours: 1)))).length,
                  ds.where((d) => d.overdue).length);
            }(),
      ]);

  @override
  Future<Result<Chart>> chart(String admissionId) async {
    final a = _adm[admissionId]!;
    final b = _beds[a.bed]!;
    final p = _clinic._patients.byId(a.patientId);
    return Ok(Chart(admissionId, a.encId, a.patientId, p?.fullName ?? 'Patient', p?.mrn ?? '', b.$1, b.$3, a.reason,
        a.status, a.at, _dosesFor(admissionId)));
  }

  @override
  Future<Result<void>> recordDose(String doseId, DoseStatus status, {String? note}) async {
    if (status != DoseStatus.given && (note == null || note.trim().isEmpty)) {
      return Err(ValidationFailure('Say why the dose was ${status.name}'));
    }
    if (_doses.containsKey(doseId)) return const Err(ValidationFailure('Dose already recorded'));
    _doses[doseId] = (status, note);
    return const Ok(null);
  }

  DischargeState _discharge(String id) {
    final a = _adm[id]!;
    final e = _clinic._encounters[a.encId]!;
    final bal = _clinic._bill(e).balance.value;
    final missing = [
      if (e.diagnoses.isEmpty) 'Diagnosis on the admission record',
      if (!a.signed) 'Discharge summary signed by the doctor',
      if (!a.takeHome) 'Take-home medicines handed over',
      if (bal > 0) 'Final bill settled at billing',
    ];
    return DischargeState(id, a.status, a.summary, a.signed, a.takeHome, e.diagnoses.isNotEmpty, bal <= 0, bal, missing,
        startedAt: a.started);
  }

  void _updateAdm(String id, {String? status, bool? signed, bool? takeHome, Map<String, String>? summary, DateTime? started}) {
    final a = _adm[id]!;
    _adm[id] = (patientId: a.patientId, encId: a.encId, bed: a.bed, reason: a.reason, at: a.at, status: status ?? a.status,
        signed: signed ?? a.signed, takeHome: takeHome ?? a.takeHome, summary: summary ?? a.summary, started: started ?? a.started);
    _boardChanges.add(null);
  }

  @override
  Future<Result<DischargeState>> discharge(String admissionId) async => Ok(_discharge(admissionId));

  @override
  Future<Result<DischargeState>> startDischarge(String admissionId) async {
    final a = _adm[admissionId]!;
    final e = _clinic._encounters[a.encId]!;
    if (a.status == 'admitted') {
      // One bed night per started day so the final bill is realistic in demo mode.
      final nights = DateTime.now().difference(a.at).inDays.clamp(1, 60);
      for (var i = 0; i < nights; i++) {
        e.charges.add(Charge('night$admissionId$i', 'General ward · night ${i + 1}', 1,
            Pesewas(e.enc.payer == Payer.nhis ? 9000 : 15000), Pesewas(e.enc.payer == Payer.nhis ? 9000 : 15000),
            e.enc.payer));
      }
      _updateAdm(admissionId, status: 'discharge_pending', started: DateTime.now(), summary: {
        'reason': a.reason,
        'diagnoses': e.diagnoses.map((d) => '${d.code} ${d.title}').join('; '),
        'keyResults': [for (final o in e.orders) for (final r in o.results) if (r.abnormal) '${r.name} ${r.value} (${r.flag})'].join('; '),
        'treatment': [for (final o in e.orders.where((o) => o.item.kind == OrderKind.drug)) '${o.item.name} ${o.frequency ?? ''}'].join('; '),
        'dischargeMedication': '',
        'followUp': 'Review at OPD in 1 week',
      });
    }
    return Ok(_discharge(admissionId));
  }

  @override
  Future<Result<void>> signSummary(String admissionId, Map<String, String> summary) async {
    if ((summary['diagnoses'] ?? '').isEmpty || (summary['followUp'] ?? '').isEmpty) {
      return const Err(ValidationFailure('Summary needs diagnoses and follow-up'));
    }
    _updateAdm(admissionId, signed: true, summary: summary);
    return const Ok(null);
  }

  @override
  Future<Result<void>> takeHomeDone(String admissionId) async {
    _updateAdm(admissionId, takeHome: true);
    return const Ok(null);
  }

  @override
  Future<Result<CompleteOutcome>> complete(String admissionId) async {
    final d = _discharge(admissionId);
    if (d.missing.isNotEmpty) return Ok(DischargeBlocked(d.missing));
    final a = _adm[admissionId]!;
    _clinic._encounters[a.encId]!.closed = true;
    _updateAdm(admissionId, status: 'discharged');
    _setBed(a.bed, BedStatus.cleaning);
    return Ok(Discharged(DateTime.now().difference(a.started ?? DateTime.now()).inMinutes));
  }

  // Reports: deterministic history + today's live demo activity.
  @override
  Future<Result<DashboardData>> dashboard({int days = 7}) async {
    final today = DateTime.now();
    final start = DateTime(today.year, today.month, today.day).subtract(Duration(days: days - 1));
    final encs = _clinic._encounters.values.toList();
    int cashToday() => encs.fold(0, (t, e) => t + e.charges.where((c) => c.payer == Payer.cash).fold(0, (a, c) => a + c.amount.value));
    int nhisToday() => encs.fold(0, (t, e) => t + e.charges.where((c) => c.payer == Payer.nhis).fold(0, (a, c) => a + c.amount.value));
    int paidToday() => encs.fold(0, (t, e) => t + e.payments.fold(0, (a, p) => a + p.amount.value));
    final ds = [
      for (var i = 0; i < days; i++)
        if (i == days - 1)
          DayStat(start.add(Duration(days: i)), encs.where((e) => !e.enc.inpatient).length, _adm.length,
              Pesewas(cashToday()), Pesewas(nhisToday()), Pesewas(paidToday()), medianWaitMin: 21)
        else
          DayStat(start.add(Duration(days: i)), 38 + (i * 7) % 19, 2 + i % 3, Pesewas(180000 + (i * 37000) % 90000),
              Pesewas(240000 + (i * 53000) % 120000), Pesewas(160000 + (i * 29000) % 80000),
              medianWaitMin: (start.add(Duration(days: i)).weekday == DateTime.sunday) ? null : 34.0 - i * 1.6),
    ];
    final b = _board();
    int sumCash() => ds.fold(0, (t, d) => t + d.cash.value);
    return Ok(DashboardData(start, today, const [
      KpiTarget('opd_wait', 'Median OPD wait', 'min', 25, true, value: 23.5, met: true),
      KpiTarget('discharge_time', 'Median discharge time', 'min', 90, true, value: 74, met: true),
      KpiTarget('claim_denial', 'Claim denial rate', '%', 5, true, value: 6.8, met: false),
      KpiTarget('leakage', 'Unbilled orders', '%', 1, true, value: 0, met: true),
      KpiTarget('active_staff', 'Weekly active staff', '%', 90, false, value: 83.3, met: false),
      KpiTarget('lab_tat', 'Median lab turnaround', 'min', 120, true, value: 96, met: true),
      KpiTarget('alos', 'Average length of stay', 'days', 5, true),
    ], b.occupied, b.inService, {
      'registrations': 41, 'opdVisits': ds.fold(0, (t, d) => t + d.visits), 'admissions': ds.fold(0, (t, d) => t + d.admissions),
      'labOrders': 118, 'criticalResults': 3, 'smsSent': 312,
    }, Pesewas(sumCash()), Pesewas(ds.fold(0, (t, d) => t + d.nhis.value)), Pesewas(ds.fold(0, (t, d) => t + d.paid.value)),
        const {'draft': 4, 'ready': 9, 'submitted': 22, 'accepted': 15, 'rejected': 2, 'paid': 11}, ds));
  }

  @override
  Future<Result<String>> morbidityCsv(String period) async => Ok('facility,period,icd10,diagnosis,20-34 F,total\n'
      'DEMO,$period,B54,Unspecified malaria,12,31\nDEMO,$period,J06.9,Acute upper respiratory infection,7,19\n');

  // Security / privacy
  final _consents = <(String, ConsentPurpose), (bool, DateTime)>{};
  final _grants = <AccessGrant>[];

  @override
  Future<Result<List<ConsentState>>> consents(String patientId) async => Ok([
        for (final p in ConsentPurpose.values)
          if (_consents[(patientId, p)] case final c?)
            ConsentState(p, c.$1, 'front_desk', recordedAt: c.$2)
          else
            ConsentState(p, true, 'default'),
      ]);

  @override
  Future<Result<void>> setConsent(String patientId, ConsentPurpose purpose, bool granted) async {
    _consents[(patientId, purpose)] = (granted, DateTime.now());
    return const Ok(null);
  }

  @override
  Future<Result<List<AccessEntry>>> accessLog(String patientId) async => Ok([
        AccessEntry(DateTime.now().subtract(const Duration(minutes: 20)), 'Dr. Kwame Mensah', 'doctor', 'Viewed your visit record', 'Asafo Hospital (Main)', false),
        AccessEntry(DateTime.now().subtract(const Duration(hours: 2)), 'Abena Front Desk', 'front_desk', 'Registered you', 'Asafo Hospital (Main)', false),
      ]);

  @override
  Future<Result<DateTime>> breakGlass(String patientId, String reason) async {
    final p = _clinic._patients.byId(patientId);
    final exp = DateTime.now().add(const Duration(hours: 12));
    _grants.add(AccessGrant('g${++_seq}', p?.fullName ?? 'Patient', p?.mrn ?? '', 'Demo User', 'admin', reason, DateTime.now(), exp, 1));
    return Ok(exp);
  }

  @override
  Future<Result<List<AccessGrant>>> pendingReviews() async => Ok(_grants.isEmpty
      ? [AccessGrant('g0', 'Yaw Asante', 'NKW-2026-000004', 'Nurse Efua Owusu', 'nurse', 'Patient collapsed at the gate, unconscious',
          DateTime.now().subtract(const Duration(hours: 5)), DateTime.now().add(const Duration(hours: 7)), 6)]
      : List.of(_grants));

  @override
  Future<Result<void>> review(String grantId, {required bool appropriate, String? note}) async {
    if (!appropriate && (note == null || note.isEmpty)) return const Err(ValidationFailure('Explain the finding'));
    _grants.removeWhere((g) => g.id == grantId);
    return const Ok(null);
  }

  // Claims
  final _claimStatus = <String, ClaimStatus>{};
  final _rejections = <String, (String, String?)>{};
  static const _reasons = {'R01': 'Membership expired or not found', 'R02': 'Diagnosis not covered', 'R03': 'Missing or wrong tariff code', 'R99': 'Other (see note)'};
  static const _codes = {'c1': 'OPDC01A', 'd1': 'ARTLUM1', 'd2': 'PARACE1', 'd3': 'AMOXYC1', 'd4': 'AMLODI1'};

  Claim _claim(_Enc e) {
    final lines = [
      for (final c in e.charges.where((c) => c.payer == Payer.nhis))
        ClaimLine(c.description, c.quantity, c.amount,
            nhisCode: _codes[e.orders.firstWhere((o) => 'ch${o.id}' == c.id).item.id]),
    ];
    final issues = [
      if (e.diagnoses.isEmpty) 'No diagnosis recorded',
      for (final l in lines) if (l.nhisCode == null) '"${l.description}" has no G-DRG / NHIS medicine code in the tariff',
    ];
    final status = _claimStatus[e.enc.id] ?? (issues.isEmpty ? ClaimStatus.ready : ClaimStatus.draft);
    final p = _clinic._patients.byId(e.enc.patientId);
    return Claim(e.enc.id, e.name, p?.nhisNumber ?? '', status, e.enc.openedAt, [for (final d in e.diagnoses) d.code],
        lines, issues, Pesewas(lines.fold(0, (t, l) => t + l.amount.value)),
        rejectionCode: _rejections[e.enc.id]?.$1, rejectionNote: _rejections[e.enc.id]?.$2);
  }

  @override
  Future<Result<(List<Claim>, Map<String, String>)>> list({ClaimStatus? status}) async => Ok((
        [
          for (final e in _clinic._encounters.values)
            if (e.closed && e.enc.payer == Payer.nhis)
              if (_claim(e) case final c when status == null || c.status == status) c,
        ],
        _reasons,
      ));

  @override
  Future<Result<Claim>> revalidate(String id) async => Ok(_claim(_clinic._encounters[id]!));

  @override
  Future<Result<(String, int)>> exportBatch(String period) async {
    final ready = [for (final e in _clinic._encounters.values) if (e.closed && e.enc.payer == Payer.nhis) _claim(e)]
        .where((c) => c.status == ClaimStatus.ready)
        .toList();
    if (ready.isEmpty) return Err(ValidationFailure('No ready claims for $period'));
    final rows = ['facility_code,period,claim_id,nhis_number,patient_name,attendance_date,diagnoses,line_code,description,quantity,amount_ghs'];
    for (final c in ready) {
      _claimStatus[c.id] = ClaimStatus.submitted;
      for (final l in c.lines) {
        rows.add('DEMO,$period,${c.id},${c.nhisNumber},${c.patientName},${c.attendedOn.toIso8601String().substring(0, 10)},'
            '${c.diagnoses.join(';')},${l.nhisCode},${l.description},${l.quantity},${(l.amount.value / 100).toStringAsFixed(2)}');
      }
    }
    return Ok((rows.join('\n'), ready.length));
  }

  @override
  Future<Result<void>> recordOutcome(String id, ClaimStatus outcome, {String? code, String? note}) async {
    _claimStatus[id] = outcome;
    if (outcome == ClaimStatus.rejected) _rejections[id] = (code ?? 'R99', note);
    return const Ok(null);
  }
}
