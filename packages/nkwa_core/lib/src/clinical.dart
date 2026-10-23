import 'package:meta/meta.dart';

/// Clinical + billing models. Mirrors apps/api/internal/{encounter,billing} DTOs.

enum Payer { cash, nhis }

enum FlagLevel { warning, critical }

@immutable
class VitalsFlag {
  const VitalsFlag(this.field, this.level, this.message);
  final String field, message;
  final FlagLevel level;

  factory VitalsFlag.fromJson(Map<String, dynamic> j) =>
      VitalsFlag(j['field'] as String, FlagLevel.values.byName(j['level'] as String), j['message'] as String);
}

@immutable
class Vitals {
  const Vitals({this.systolic, this.diastolic, this.pulse, this.tempC, this.respRate, this.spo2, this.weightKg,
      this.recordedAt, this.flags = const []});
  final int? systolic, diastolic, pulse, respRate, spo2;
  final double? tempC, weightKg;
  final DateTime? recordedAt;
  final List<VitalsFlag> flags;

  bool get isEmpty => [systolic, diastolic, pulse, respRate, spo2, tempC, weightKg].every((v) => v == null);

  Map<String, Object> toJson() => {
        if (systolic != null) 'systolic': systolic!,
        if (diastolic != null) 'diastolic': diastolic!,
        if (pulse != null) 'pulse': pulse!,
        if (tempC != null) 'tempC': tempC!,
        if (respRate != null) 'respRate': respRate!,
        if (spo2 != null) 'spo2': spo2!,
        if (weightKg != null) 'weightKg': weightKg!,
      };

  factory Vitals.fromJson(Map<String, dynamic> j) => Vitals(
        systolic: j['systolic'] as int?,
        diastolic: j['diastolic'] as int?,
        pulse: j['pulse'] as int?,
        tempC: (j['tempC'] as num?)?.toDouble(),
        respRate: j['respRate'] as int?,
        spo2: j['spo2'] as int?,
        weightKg: (j['weightKg'] as num?)?.toDouble(),
        recordedAt: j['recordedAt'] == null ? null : DateTime.parse(j['recordedAt'] as String),
        flags: [for (final f in (j['flags'] as List?) ?? const []) VitalsFlag.fromJson(f as Map<String, dynamic>)],
      );
}

enum OrderKind { consultation, lab, imaging, drug, procedure }

@immutable
class CatalogItem {
  const CatalogItem(this.id, this.kind, this.code, this.name, {this.ingredient, this.unit});
  final String id, code, name;
  final OrderKind kind;
  final String? ingredient, unit;

  factory CatalogItem.fromJson(Map<String, dynamic> j) => CatalogItem(j['id'] as String,
      OrderKind.values.byName(j['kind'] as String), j['code'] as String, j['name'] as String,
      ingredient: j['ingredient'] as String?, unit: j['unit'] as String?);
}

/// A verified lab value shown to the clinician.
@immutable
class ResultValue {
  const ResultValue(this.name, this.value, this.flag, {this.unit, this.refRange});
  final String name, value, flag;
  final String? unit, refRange;

  bool get abnormal => flag != 'normal';
  bool get critical => flag.startsWith('critical');

  factory ResultValue.fromJson(Map<String, dynamic> j) => ResultValue(j['name'] as String, j['value'] as String,
      j['flag'] as String, unit: j['unit'] as String?, refRange: j['refRange'] as String?);
}

@immutable
class ClinicalOrder {
  const ClinicalOrder(this.id, this.item, this.quantity, this.status,
      {this.instructions, this.overrideReason, this.results = const [], this.frequency, this.durationDays});
  final String id, status;
  final String? frequency;
  final int? durationDays;
  final CatalogItem item;
  final int quantity;
  final String? instructions, overrideReason;
  final List<ResultValue> results;

  factory ClinicalOrder.fromJson(Map<String, dynamic> j) => ClinicalOrder(j['id'] as String,
      CatalogItem.fromJson(j['item'] as Map<String, dynamic>), j['quantity'] as int, j['status'] as String,
      instructions: j['instructions'] as String?, overrideReason: j['overrideReason'] as String?,
      results: [for (final r in (j['results'] as List?) ?? const []) ResultValue.fromJson(r as Map<String, dynamic>)],
      frequency: j['frequency'] as String?, durationDays: j['durationDays'] as int?);
}

@immutable
class Diagnosis {
  const Diagnosis(this.code, this.title, {this.primary = false});
  final String code, title;
  final bool primary;

  factory Diagnosis.fromJson(Map<String, dynamic> j) =>
      Diagnosis(j['code'] as String, j['title'] as String, primary: (j['primary'] as bool?) ?? false);
}

@immutable
class ClinicalNote {
  const ClinicalNote(this.id, this.template, this.body, this.createdAt);
  final String id, template;
  final Map<String, String> body;
  final DateTime createdAt;

  factory ClinicalNote.fromJson(Map<String, dynamic> j) => ClinicalNote(j['id'] as String, j['template'] as String,
      (j['body'] as Map).cast<String, String>(), DateTime.parse(j['createdAt'] as String));
}

@immutable
class Encounter {
  const Encounter(this.id, this.patientId, this.payer, this.status, this.openedAt, {this.tokenId, this.kind = 'opd'});
  final String id, patientId, status, kind;
  final String? tokenId;
  final Payer payer;
  final DateTime openedAt;

  bool get isOpen => status == 'open';
  bool get inpatient => kind == 'ipd';

  factory Encounter.fromJson(Map<String, dynamic> j) => Encounter(j['id'] as String, j['patientId'] as String,
      Payer.values.byName(j['payer'] as String), j['status'] as String, DateTime.parse(j['openedAt'] as String),
      tokenId: j['tokenId'] as String?, kind: (j['kind'] as String?) ?? 'opd');
}

@immutable
class EncounterSummary {
  const EncounterSummary(this.encounter, this.allergies, this.vitals, this.notes, this.diagnoses, this.orders);
  final Encounter encounter;
  final List<String> allergies;
  final List<Vitals> vitals;
  final List<ClinicalNote> notes;
  final List<Diagnosis> diagnoses;
  final List<ClinicalOrder> orders;

  Vitals? get latestVitals => vitals.isEmpty ? null : vitals.last;

  factory EncounterSummary.fromJson(Map<String, dynamic> j) {
    List<T> list<T>(String k, T Function(Map<String, dynamic>) f) =>
        [for (final x in (j[k] as List?) ?? const []) f(x as Map<String, dynamic>)];
    return EncounterSummary(
      Encounter.fromJson(j['encounter'] as Map<String, dynamic>),
      ((j['allergies'] as List?) ?? const []).cast<String>(),
      list('vitals', Vitals.fromJson),
      list('notes', ClinicalNote.fromJson),
      list('diagnoses', Diagnosis.fromJson),
      list('orders', ClinicalOrder.fromJson),
    );
  }
}

// ── Billing ──────────────────────────────────────────────────────────────

/// GHS × 100. Integer money end to end.
extension type const Pesewas(int value) {
  String get cedis => 'GH₵${(value ~/ 100)}.${(value % 100).toString().padLeft(2, '0')}';
}

@immutable
class Charge {
  const Charge(this.id, this.description, this.quantity, this.unit, this.amount, this.payer);
  final String id, description;
  final int quantity;
  final Pesewas unit, amount;
  final Payer payer;

  factory Charge.fromJson(Map<String, dynamic> j) => Charge(j['id'] as String, j['description'] as String,
      j['quantity'] as int, Pesewas(j['unitPesewas'] as int), Pesewas(j['amountPesewas'] as int),
      Payer.values.byName(j['payer'] as String));
}

enum PaymentMethod { cash, momo, card }

enum PaymentStatus { pending, succeeded, failed }

@immutable
class PaymentRecord {
  const PaymentRecord(this.id, this.amount, this.method, this.status, {this.providerRef});
  final String id;
  final Pesewas amount;
  final PaymentMethod method;
  final PaymentStatus status;
  final String? providerRef;

  factory PaymentRecord.fromJson(Map<String, dynamic> j) => PaymentRecord(j['id'] as String,
      Pesewas(j['amountPesewas'] as int), PaymentMethod.values.byName(j['method'] as String),
      PaymentStatus.values.byName(j['status'] as String), providerRef: j['providerRef'] as String?);
}

@immutable
class Bill {
  const Bill(this.encounterId, this.charges, this.payments, this.patientTotal, this.nhisTotal, this.paid, this.balance);
  final String encounterId;
  final List<Charge> charges;
  final List<PaymentRecord> payments;
  final Pesewas patientTotal, nhisTotal, paid, balance;

  factory Bill.fromJson(Map<String, dynamic> j) => Bill(
        j['encounterId'] as String,
        [for (final c in j['charges'] as List) Charge.fromJson(c as Map<String, dynamic>)],
        [for (final p in j['payments'] as List) PaymentRecord.fromJson(p as Map<String, dynamic>)],
        Pesewas(j['patientTotalPesewas'] as int),
        Pesewas(j['nhisTotalPesewas'] as int),
        Pesewas(j['paidPesewas'] as int),
        Pesewas(j['balancePesewas'] as int),
      );
}

@immutable
class BillRow {
  const BillRow(this.encounterId, this.patientId, this.patientName, this.mrn, this.payer, this.total, this.paid,
      this.balance, this.openedAt);
  final String encounterId, patientId, patientName, mrn;
  final Payer payer;
  final Pesewas total, paid, balance;
  final DateTime openedAt;

  factory BillRow.fromJson(Map<String, dynamic> j) => BillRow(
        j['encounterId'] as String,
        j['patientId'] as String,
        j['patientName'] as String,
        j['mrn'] as String,
        Payer.values.byName(j['payer'] as String),
        Pesewas(j['patientTotalPesewas'] as int),
        Pesewas(j['paidPesewas'] as int),
        Pesewas(j['balancePesewas'] as int),
        DateTime.parse(j['openedAt'] as String),
      );
}
