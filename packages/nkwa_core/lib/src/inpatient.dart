import 'package:meta/meta.dart';

import 'api_client.dart';
import 'result.dart';

/// Inpatient (IPD) models + repository. Mirrors apps/api/internal/ipd.

enum BedStatus { available, occupied, cleaning, maintenance }

@immutable
class Occupant {
  const Occupant(this.admissionId, this.patientId, this.patientName, this.mrn, this.sex, this.reason, this.status, this.admittedAt);
  final String admissionId, patientId, patientName, mrn, sex, reason, status;
  final DateTime admittedAt;

  bool get dischargePending => status == 'discharge_pending';
  int dayOfStay(DateTime now) => now.difference(admittedAt).inDays + 1;

  factory Occupant.fromJson(Map<String, dynamic> j) => Occupant(j['admissionId'] as String, j['patientId'] as String,
      j['patientName'] as String, j['mrn'] as String, j['sex'] as String, j['reason'] as String, j['status'] as String,
      DateTime.parse(j['admittedAt'] as String));
}

@immutable
class BedView {
  const BedView(this.id, this.label, this.status, this.since, {this.occupant});
  final String id, label;
  final BedStatus status;
  final DateTime since;
  final Occupant? occupant;

  factory BedView.fromJson(Map<String, dynamic> j) => BedView(j['id'] as String, j['label'] as String,
      BedStatus.values.byName(j['status'] as String), DateTime.parse(j['since'] as String),
      occupant: j['occupant'] == null ? null : Occupant.fromJson(j['occupant'] as Map<String, dynamic>));
}

@immutable
class WardView {
  const WardView(this.id, this.name, this.bedClass, this.available, this.occupied, this.beds);
  final String id, name, bedClass;
  final int available, occupied;
  final List<BedView> beds;

  factory WardView.fromJson(Map<String, dynamic> j) => WardView(j['id'] as String, j['name'] as String,
      j['bedClass'] as String, j['available'] as int, j['occupied'] as int,
      [for (final b in j['beds'] as List) BedView.fromJson(b as Map<String, dynamic>)]);
}

@immutable
class BedBoard {
  const BedBoard(this.wards, this.occupancyPercent, this.occupied, this.inService);
  final List<WardView> wards;
  final int occupancyPercent, occupied, inService;

  int count(BedStatus s) => wards.fold(0, (t, w) => t + w.beds.where((b) => b.status == s).length);

  factory BedBoard.fromJson(Map<String, dynamic> j) => BedBoard(
      [for (final w in j['wards'] as List) WardView.fromJson(w as Map<String, dynamic>)],
      j['occupancyPercent'] as int, j['occupied'] as int, j['inService'] as int);
}

@immutable
class RoundPatient {
  const RoundPatient(this.admissionId, this.patientName, this.mrn, this.ward, this.bed, this.reason, this.status,
      this.admittedAt, this.dueNow, this.overdue);
  final String admissionId, patientName, mrn, ward, bed, reason, status;
  final DateTime admittedAt;
  final int dueNow, overdue;

  factory RoundPatient.fromJson(Map<String, dynamic> j) => RoundPatient(j['admissionId'] as String,
      j['patientName'] as String, j['mrn'] as String, j['ward'] as String, j['bed'] as String, j['reason'] as String,
      j['status'] as String, DateTime.parse(j['admittedAt'] as String), j['dueNow'] as int, j['overdue'] as int);
}

enum DoseStatus { due, given, held, refused, missed }

@immutable
class Dose {
  const Dose(this.id, this.drug, this.frequency, this.status, this.dueAt, {this.instructions, this.note, this.overdue = false});
  final String id, drug, frequency;
  final String? instructions, note;
  final DoseStatus status;
  final DateTime dueAt;
  final bool overdue;

  factory Dose.fromJson(Map<String, dynamic> j) => Dose(j['id'] as String, j['drug'] as String, j['frequency'] as String,
      DoseStatus.values.byName(j['status'] as String), DateTime.parse(j['dueAt'] as String),
      instructions: j['instructions'] as String?, note: j['note'] as String?, overdue: j['overdue'] as bool);
}

@immutable
class Chart {
  const Chart(this.admissionId, this.encounterId, this.patientId, this.patientName, this.mrn, this.ward, this.bed,
      this.reason, this.status, this.admittedAt, this.doses);
  final String admissionId, encounterId, patientId, patientName, mrn, ward, bed, reason, status;
  final DateTime admittedAt;
  final List<Dose> doses;

  factory Chart.fromJson(Map<String, dynamic> j) => Chart(j['admissionId'] as String, j['encounterId'] as String,
      j['patientId'] as String, j['patientName'] as String, j['mrn'] as String, j['ward'] as String, j['bed'] as String,
      j['reason'] as String, j['status'] as String, DateTime.parse(j['admittedAt'] as String),
      [for (final d in j['doses'] as List) Dose.fromJson(d as Map<String, dynamic>)]);
}

@immutable
class DischargeState {
  const DischargeState(this.admissionId, this.status, this.summary, this.signed, this.takeHomeDone, this.diagnosed,
      this.billSettled, this.balancePesewas, this.missing, {this.startedAt});
  final String admissionId, status;
  final Map<String, String> summary;
  final bool signed, takeHomeDone, diagnosed, billSettled;
  final int balancePesewas;
  final List<String> missing;
  final DateTime? startedAt;

  bool get started => status == 'discharge_pending';
  bool get done => status == 'discharged';

  factory DischargeState.fromJson(Map<String, dynamic> j) => DischargeState(
        j['admissionId'] as String, j['status'] as String,
        ((j['summary'] as Map?) ?? const {}).map((k, v) => MapEntry(k as String, (v ?? '') as String)),
        j['signed'] as bool, j['takeHomeDone'] as bool, j['diagnosed'] as bool, j['billSettled'] as bool,
        j['balancePesewas'] as int, (j['missing'] as List).cast<String>(),
        startedAt: (j['startedAt'] as String?)?.isEmpty ?? true ? null : DateTime.parse(j['startedAt'] as String),
      );
}

sealed class CompleteOutcome {
  const CompleteOutcome();
}

final class Discharged extends CompleteOutcome {
  const Discharged(this.minutes);
  final int minutes;
}

final class DischargeBlocked extends CompleteOutcome {
  const DischargeBlocked(this.missing);
  final List<String> missing;
}

abstract interface class IpdRepository {
  Future<Result<BedBoard>> board();
  Stream<BedBoard> watchBoard();
  Future<Result<void>> setBedStatus(String bedId, BedStatus status);
  Future<Result<(String admissionId, String encounterId)>> admit(
      {required String patientId, required String bedId, required String reason, String? sourceEncounterId});
  Future<Result<void>> transfer(String admissionId, String bedId);
  Future<Result<List<RoundPatient>>> round();
  Future<Result<Chart>> chart(String admissionId);
  Future<Result<void>> recordDose(String doseId, DoseStatus status, {String? note});
  Future<Result<DischargeState>> discharge(String admissionId);
  Future<Result<DischargeState>> startDischarge(String admissionId);
  Future<Result<void>> signSummary(String admissionId, Map<String, String> summary);
  Future<Result<void>> takeHomeDone(String admissionId);
  Future<Result<CompleteOutcome>> complete(String admissionId);
}

Result<T> _map<T>(Result<ApiResponse> r, T Function(Map<String, dynamic>) f) => switch (r) {
      Ok(:final value) when value.status >= 400 =>
        Err(ValidationFailure((value.body['error'] as String?) ?? 'Request failed (${value.status})')),
      Ok(:final value) => Ok(f(value.body)),
      Err(:final failure) => Err(failure),
    };

class HttpIpdRepository implements IpdRepository {
  HttpIpdRepository(this._api);
  final ApiClient _api;

  @override
  Future<Result<BedBoard>> board() async => _map(await _api.get('v1/ipd/board'), BedBoard.fromJson);

  @override
  Stream<BedBoard> watchBoard() => _api.sse('v1/ipd/board/stream').map(BedBoard.fromJson);

  @override
  Future<Result<void>> setBedStatus(String id, BedStatus s) async =>
      _map(await _api.post('v1/ipd/beds/$id/status', {'status': s.name}), (_) {});

  @override
  Future<Result<(String, String)>> admit(
          {required String patientId, required String bedId, required String reason, String? sourceEncounterId}) async =>
      _map(
          await _api.post('v1/ipd/admissions',
              {'patientId': patientId, 'bedId': bedId, 'reason': reason, 'sourceEncounterId': ?sourceEncounterId}),
          (b) => (b['admissionId'] as String, b['encounterId'] as String));

  @override
  Future<Result<void>> transfer(String id, String bedId) async =>
      _map(await _api.post('v1/ipd/admissions/$id/transfer', {'bedId': bedId}), (_) {});

  @override
  Future<Result<List<RoundPatient>>> round() async => _map(await _api.get('v1/ipd/round'),
      (b) => [for (final p in b['patients'] as List) RoundPatient.fromJson(p as Map<String, dynamic>)]);

  @override
  Future<Result<Chart>> chart(String id) async => _map(await _api.get('v1/ipd/admissions/$id/chart'), Chart.fromJson);

  @override
  Future<Result<void>> recordDose(String id, DoseStatus s, {String? note}) async =>
      _map(await _api.post('v1/ipd/doses/$id', {'status': s.name, 'note': ?note}), (_) {});

  @override
  Future<Result<DischargeState>> discharge(String id) async =>
      _map(await _api.get('v1/ipd/admissions/$id/discharge'), DischargeState.fromJson);

  @override
  Future<Result<DischargeState>> startDischarge(String id) async =>
      _map(await _api.post('v1/ipd/admissions/$id/discharge'), DischargeState.fromJson);

  @override
  Future<Result<void>> signSummary(String id, Map<String, String> summary) async =>
      _map(await _api.post('v1/ipd/admissions/$id/discharge/summary', summary), (_) {});

  @override
  Future<Result<void>> takeHomeDone(String id) async =>
      _map(await _api.post('v1/ipd/admissions/$id/discharge/take-home'), (_) {});

  @override
  Future<Result<CompleteOutcome>> complete(String id) async =>
      switch (await _api.post('v1/ipd/admissions/$id/discharge/complete')) {
        Ok(:final value) when value.status == 409 && value.body['missing'] != null =>
          Ok(DischargeBlocked((value.body['missing'] as List).cast<String>())),
        Ok(:final value) when value.status >= 400 => Err(ValidationFailure(value.body['error'] as String? ?? 'Failed')),
        Ok(:final value) => Ok(Discharged(value.body['dischargeMinutes'] as int)),
        Err(:final failure) => Err(failure),
      };
}
