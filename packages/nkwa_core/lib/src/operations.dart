import 'package:meta/meta.dart';

import 'api_client.dart';
import 'clinical.dart';
import 'result.dart';

/// Lab, pharmacy, claims and staff-profile models + repositories.
/// Mirrors apps/api/internal/{lab,pharmacy,claims,staff}.

// ── Staff profile ────────────────────────────────────────────────────────

@immutable
class StaffProfile {
  const StaffProfile(this.name, this.role, this.facility, this.permissions);
  final String name, role, facility;
  final Set<String> permissions;

  bool can(String p) => permissions.contains(p);
  /// "Dr. Kwame Mensah" → "KM" (titles ending in "." are skipped).
  String get initials => name.split(' ').where((w) => w.isNotEmpty && !w.endsWith('.')).take(2).map((w) => w[0]).join();

  factory StaffProfile.fromJson(Map<String, dynamic> j) => StaffProfile(j['name'] as String, j['role'] as String,
      j['facility'] as String, ((j['permissions'] as List).cast<String>()).toSet());

  /// Demo mode: everything visible.
  static const demo = StaffProfile('Demo User', 'admin', 'Asafo Hospital (demo)', {
    'patient:read', 'patient:write', 'queue:manage', 'encounter:read', 'encounter:write', 'billing:manage',
    'lab:read', 'lab:work', 'lab:verify', 'pharmacy:dispense', 'pharmacy:stock', 'claims:manage',
    'ipd:admit', 'ipd:discharge', 'ipd:ward', 'ipd:mar', 'ipd:beds', 'reports:view',
    'security:review', 'consent:manage',
  });
}

// ── Lab ──────────────────────────────────────────────────────────────────

enum LabFlag {
  normal('normal'),
  low('low'),
  high('high'),
  criticalLow('critical_low'),
  criticalHigh('critical_high'),
  abnormal('abnormal');

  const LabFlag(this.wire);
  final String wire;
  static LabFlag fromWire(String s) => values.firstWhere((v) => v.wire == s);
}

extension LabFlagX on LabFlag {
  bool get critical => this == LabFlag.criticalLow || this == LabFlag.criticalHigh;
  bool get abnormal => this != LabFlag.normal;
  String get label => switch (this) {
        LabFlag.normal => 'Normal',
        LabFlag.low => 'Low',
        LabFlag.high => 'High',
        LabFlag.criticalLow => 'Critical low',
        LabFlag.criticalHigh => 'Critical high',
        LabFlag.abnormal => 'Abnormal',
      };
}

LabFlag? _flag(Object? s) => s == null || s == '' ? null : LabFlag.fromWire(s as String);

@immutable
class LabWorkItem {
  const LabWorkItem(this.orderId, this.test, this.status, this.patientName, this.mrn, this.orderedAt,
      {this.accession, this.analytes = 0, this.resulted = 0, this.critical = false});
  final String orderId, test, status, patientName, mrn;
  final String? accession;
  final DateTime orderedAt;
  final int analytes, resulted;
  final bool critical;

  factory LabWorkItem.fromJson(Map<String, dynamic> j) => LabWorkItem(j['orderId'] as String, j['test'] as String,
      j['status'] as String, j['patientName'] as String, j['mrn'] as String, DateTime.parse(j['orderedAt'] as String),
      accession: j['accession'] as String?, analytes: j['analytes'] as int, resulted: j['resulted'] as int,
      critical: j['critical'] as bool);
}

@immutable
class LabLine {
  const LabLine(this.analyteId, this.name, this.type,
      {this.unit, this.choices = const [], this.refRange, this.value, this.flag});
  final String analyteId, name, type;
  final String? unit, refRange, value;
  final List<String> choices;
  final LabFlag? flag;

  bool get isChoice => type == 'choice';

  factory LabLine.fromJson(Map<String, dynamic> j) => LabLine(j['analyteId'] as String, j['name'] as String,
      j['type'] as String, unit: j['unit'] as String?, choices: ((j['choices'] as List?) ?? const []).cast<String>(),
      refRange: j['refRange'] as String?, value: j['value'] as String?, flag: _flag(j['flag']));
}

@immutable
class LabReport {
  const LabReport(this.orderId, this.test, this.status, this.lines, {this.accession, this.verified = false});
  final String orderId, test, status;
  final String? accession;
  final List<LabLine> lines;
  final bool verified;

  factory LabReport.fromJson(Map<String, dynamic> j) => LabReport(j['orderId'] as String, j['test'] as String,
      j['status'] as String, [for (final l in j['lines'] as List) LabLine.fromJson(l as Map<String, dynamic>)],
      accession: (j['accession'] as String?)?.isEmpty ?? true ? null : j['accession'] as String,
      verified: ((j['verifiedAt'] as String?) ?? '').isNotEmpty);
}

abstract interface class LabRepository {
  Future<Result<List<LabWorkItem>>> worklist();
  Future<Result<LabReport>> report(String orderId);
  Future<Result<String>> collect(String orderId, {String specimen = 'blood'});
  Future<Result<List<LabLine>>> enter(String orderId, Map<String, String> values);
  Future<Result<void>> verify(String orderId);
}

// ── Pharmacy ─────────────────────────────────────────────────────────────

@immutable
class Prescription {
  const Prescription(this.orderId, this.encounterId, this.patientName, this.mrn, this.drug, this.quantity, this.payer,
      this.balance, this.available, {this.unit, this.instructions});
  final String orderId, encounterId, patientName, mrn, drug;
  final String? unit, instructions;
  final int quantity, available;
  final Payer payer;
  final Pesewas balance;

  bool get inStock => available >= quantity;

  factory Prescription.fromJson(Map<String, dynamic> j) => Prescription(j['orderId'] as String,
      j['encounterId'] as String, j['patientName'] as String, j['mrn'] as String, j['drug'] as String,
      j['quantity'] as int, Payer.values.byName(j['payer'] as String), Pesewas(j['balancePesewas'] as int),
      j['available'] as int, unit: j['unit'] as String?, instructions: j['instructions'] as String?);
}

@immutable
class StockBatch {
  const StockBatch(this.batchNo, this.expiresOn, this.quantity);
  final String batchNo;
  final DateTime expiresOn;
  final int quantity;

  factory StockBatch.fromJson(Map<String, dynamic> j) =>
      StockBatch(j['batchNo'] as String, DateTime.parse(j['expiresOn'] as String), j['quantity'] as int);
}

enum StockAlert {
  lowStock('low_stock'),
  expiringSoon('expiring_soon'),
  expiredOnShelf('expired_on_shelf');

  const StockAlert(this.wire);
  final String wire;
  static StockAlert fromWire(String s) => values.firstWhere((v) => v.wire == s);
}

@immutable
class StockItem {
  const StockItem(this.itemId, this.code, this.name, this.usable, this.expiringSoon, this.expired, this.reorderLevel,
      this.alerts, this.batches, {this.unit});
  final String itemId, code, name;
  final String? unit;
  final int usable, expiringSoon, expired, reorderLevel;
  final List<StockAlert> alerts;
  final List<StockBatch> batches;

  factory StockItem.fromJson(Map<String, dynamic> j) => StockItem(
        j['itemId'] as String, j['code'] as String, j['name'] as String, j['usable'] as int, j['expiringSoon'] as int,
        j['expired'] as int, j['reorderLevel'] as int,
        [for (final a in j['alerts'] as List) StockAlert.fromWire(a as String)],
        [for (final b in j['batches'] as List) StockBatch.fromJson(b as Map<String, dynamic>)],
        unit: j['unit'] as String?,
      );
}

abstract interface class PharmacyRepository {
  Future<Result<List<Prescription>>> queue();
  /// Returns the batches used, e.g. [("AL-2407", 24)].
  Future<Result<List<(String, int)>>> dispense(String orderId);
  Future<Result<List<StockItem>>> stock();
  Future<Result<void>> receive(String itemId, String batchNo, DateTime expiresOn, int quantity);
}

// ── Claims ───────────────────────────────────────────────────────────────

enum ClaimStatus { draft, ready, submitted, accepted, rejected, paid }

@immutable
class ClaimLine {
  const ClaimLine(this.description, this.quantity, this.amount, {this.nhisCode});
  final String description;
  final String? nhisCode;
  final int quantity;
  final Pesewas amount;

  factory ClaimLine.fromJson(Map<String, dynamic> j) => ClaimLine(j['description'] as String, j['quantity'] as int,
      Pesewas(j['amountPesewas'] as int), nhisCode: j['nhisCode'] as String?);
}

@immutable
class Claim {
  const Claim(this.id, this.patientName, this.nhisNumber, this.status, this.attendedOn, this.diagnoses, this.lines,
      this.issues, this.total, {this.rejectionCode, this.rejectionNote});
  final String id, patientName, nhisNumber;
  final ClaimStatus status;
  final DateTime attendedOn;
  final List<String> diagnoses, issues;
  final List<ClaimLine> lines;
  final Pesewas total;
  final String? rejectionCode, rejectionNote;

  factory Claim.fromJson(Map<String, dynamic> j) => Claim(
        j['id'] as String, j['patientName'] as String, j['nhisNumber'] as String,
        ClaimStatus.values.byName(j['status'] as String), DateTime.parse(j['attendedOn'] as String),
        (j['diagnoses'] as List).cast<String>(),
        [for (final l in j['lines'] as List) ClaimLine.fromJson(l as Map<String, dynamic>)],
        (j['issues'] as List).cast<String>(), Pesewas(j['totalPesewas'] as int),
        rejectionCode: j['rejectionCode'] as String?, rejectionNote: j['rejectionNote'] as String?,
      );
}

abstract interface class ClaimsRepository {
  Future<Result<(List<Claim>, Map<String, String>)>> list({ClaimStatus? status});
  Future<Result<Claim>> revalidate(String claimId);
  Future<Result<(String csv, int count)>> exportBatch(String period);
  Future<Result<void>> recordOutcome(String claimId, ClaimStatus outcome, {String? code, String? note});
}

// ── HTTP implementations ─────────────────────────────────────────────────

Result<T> _map<T>(Result<ApiResponse> r, T Function(Map<String, dynamic>) f) => switch (r) {
      Ok(:final value) when value.status >= 400 =>
        Err(ValidationFailure((value.body['error'] as String?) ?? 'Request failed (${value.status})')),
      Ok(:final value) => Ok(f(value.body)),
      Err(:final failure) => Err(failure),
    };

class HttpStaffRepository {
  HttpStaffRepository(this._api);
  final ApiClient _api;
  Future<Result<StaffProfile>> me() async => _map(await _api.get('v1/me'), StaffProfile.fromJson);
}

class HttpLabRepository implements LabRepository {
  HttpLabRepository(this._api);
  final ApiClient _api;

  @override
  Future<Result<List<LabWorkItem>>> worklist() async => _map(await _api.get('v1/lab/worklist'),
      (b) => [for (final i in b['items'] as List) LabWorkItem.fromJson(i as Map<String, dynamic>)]);

  @override
  Future<Result<LabReport>> report(String id) async => _map(await _api.get('v1/lab/orders/$id'), LabReport.fromJson);

  @override
  Future<Result<String>> collect(String id, {String specimen = 'blood'}) async =>
      _map(await _api.post('v1/lab/orders/$id/collect', {'specimen': specimen}), (b) => b['accession'] as String);

  @override
  Future<Result<List<LabLine>>> enter(String id, Map<String, String> values) async =>
      _map(await _api.post('v1/lab/orders/$id/results', {'values': values}),
          (b) => [for (final l in b['lines'] as List) LabLine.fromJson(l as Map<String, dynamic>)]);

  @override
  Future<Result<void>> verify(String id) async => _map(await _api.post('v1/lab/orders/$id/verify'), (_) {});
}

class HttpPharmacyRepository implements PharmacyRepository {
  HttpPharmacyRepository(this._api);
  final ApiClient _api;

  @override
  Future<Result<List<Prescription>>> queue() async => _map(await _api.get('v1/pharmacy/queue'),
      (b) => [for (final p in b['prescriptions'] as List) Prescription.fromJson(p as Map<String, dynamic>)]);

  @override
  Future<Result<List<(String, int)>>> dispense(String id) async => _map(await _api.post('v1/pharmacy/orders/$id/dispense'),
      (b) => [for (final x in b['batches'] as List) ((x as Map)['batchNo'] as String, x['quantity'] as int)]);

  @override
  Future<Result<List<StockItem>>> stock() async => _map(await _api.get('v1/pharmacy/stock'),
      (b) => [for (final i in b['items'] as List) StockItem.fromJson(i as Map<String, dynamic>)]);

  @override
  Future<Result<void>> receive(String itemId, String batchNo, DateTime expiresOn, int quantity) async =>
      _map(await _api.post('v1/pharmacy/stock/receive', {
        'itemId': itemId, 'batchNo': batchNo, 'expiresOn': expiresOn.toIso8601String().substring(0, 10),
        'quantity': quantity,
      }), (_) {});
}

class HttpClaimsRepository implements ClaimsRepository {
  HttpClaimsRepository(this._api);
  final ApiClient _api;

  @override
  Future<Result<(List<Claim>, Map<String, String>)>> list({ClaimStatus? status}) async =>
      _map(await _api.get('v1/claims', {'status': status?.name ?? ''}), (b) => (
            [for (final c in b['claims'] as List) Claim.fromJson(c as Map<String, dynamic>)],
            (b['rejectionReasons'] as Map).cast<String, String>(),
          ));

  @override
  Future<Result<Claim>> revalidate(String id) async => _map(await _api.post('v1/claims/$id/revalidate'), Claim.fromJson);

  @override
  Future<Result<(String, int)>> exportBatch(String period) => _api.postRaw('v1/claims/batches/$period/export');

  @override
  Future<Result<void>> recordOutcome(String id, ClaimStatus outcome, {String? code, String? note}) async => _map(
      await _api.post('v1/claims/$id/outcome', {'outcome': outcome.name, 'code': ?code, 'note': ?note}), (_) {});
}
