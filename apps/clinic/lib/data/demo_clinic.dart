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

  static const _interactions = {
    ('ibuprofen', 'amlodipine'): 'NSAIDs can blunt the antihypertensive effect.',
    ('ibuprofen', 'artemether'): 'Demo pair: monitor for adverse effects.',
  };

  @override
  Future<Result<OrderOutcome>> placeOrder(String id, String itemId,
      {int quantity = 1, String? instructions, String? overrideReason, String? interactionOverride}) async {
    final e = _encounters[id]!;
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

// ── Demo lab / pharmacy / claims (same library: shares DemoClinic state) ──

typedef _Analyte = ({String id, String name, String? unit, List<String> choices, List<String> abnormal,
    double? lo, double? hi, double? critLo, double? critHi});

class DemoOps implements LabRepository, PharmacyRepository, ClaimsRepository {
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
