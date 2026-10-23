import 'package:meta/meta.dart';

import 'api_client.dart';
import 'clinical.dart';
import 'result.dart';
import 'security.dart';

/// Patient-app models + repository (apps/api/internal/portal).

@immutable
class Profile {
  const Profile(this.id, this.mrn, this.name, this.sex, this.birthDate, this.nhis);
  final String id, mrn, name, sex;
  final DateTime birthDate;
  final bool nhis;

  String get firstName => name.split(' ').first;
  int ageAt(DateTime now) => now.year - birthDate.year - (DateTime(now.year, birthDate.month, birthDate.day).isAfter(now) ? 1 : 0);

  factory Profile.fromJson(Map<String, dynamic> j) => Profile(j['id'] as String, j['mrn'] as String, j['name'] as String,
      j['sex'] as String, DateTime.parse(j['birthDate'] as String), j['nhis'] as bool);
}

@immutable
class QueueStatus {
  const QueueStatus({required this.active, this.number, this.servicePoint, this.status, this.room, this.position, this.etaMinutes, this.nowServing});
  final bool active;
  final String? number, servicePoint, status, room, nowServing;
  final int? position, etaMinutes;

  bool get called => status == 'called';

  factory QueueStatus.fromJson(Map<String, dynamic> j) => QueueStatus(
        active: j['active'] as bool, number: j['number'] as String?, servicePoint: j['servicePoint'] as String?,
        status: j['status'] as String?, room: j['room'] as String?, position: j['position'] as int?,
        etaMinutes: j['etaMinutes'] as int?, nowServing: j['nowServing'] as String?);
}

@immutable
class ResultLineView {
  const ResultLineView(this.name, this.value, this.flag, {this.unit, this.refRange});
  final String name, value, flag;
  final String? unit, refRange;

  bool get abnormal => flag != 'normal';
  bool get critical => flag.startsWith('critical');
}

@immutable
class LabResultView {
  const LabResultView(this.orderId, this.test, this.verifiedAt, this.lines);
  final String orderId, test;
  final DateTime verifiedAt;
  final List<ResultLineView> lines;

  bool get anyAbnormal => lines.any((l) => l.abnormal);

  factory LabResultView.fromJson(Map<String, dynamic> j) => LabResultView(j['orderId'] as String, j['test'] as String,
      DateTime.parse(j['verifiedAt'] as String), [
        for (final l in j['lines'] as List)
          ResultLineView((l as Map)['name'] as String, l['value'] as String, l['flag'] as String,
              unit: (l['unit'] as String?)?.isEmpty ?? true ? null : l['unit'] as String,
              refRange: (l['refRange'] as String?)?.isEmpty ?? true ? null : l['refRange'] as String),
      ]);
}

@immutable
class MedicineView {
  const MedicineView(this.drug, this.quantity, this.status, this.date, {this.instructions, this.frequency});
  final String drug, status;
  final String? instructions, frequency;
  final int quantity;
  final DateTime date;

  factory MedicineView.fromJson(Map<String, dynamic> j) => MedicineView(j['drug'] as String, j['quantity'] as int,
      j['status'] as String, DateTime.parse(j['date'] as String),
      instructions: (j['instructions'] as String?)?.isEmpty ?? true ? null : j['instructions'] as String,
      frequency: (j['frequency'] as String?)?.isEmpty ?? true ? null : j['frequency'] as String);
}

@immutable
class BillView {
  const BillView(this.encounterId, this.date, this.lines, this.balance, this.nhis);
  final String encounterId;
  final DateTime date;
  final List<(String, Pesewas, Payer)> lines;
  final Pesewas balance, nhis;

  factory BillView.fromJson(Map<String, dynamic> j) => BillView(j['encounterId'] as String, DateTime.parse(j['date'] as String),
      [for (final l in (j['lines'] as List?) ?? const []) ((l as Map)['description'] as String, Pesewas(l['amountPesewas'] as int), Payer.values.byName(l['payer'] as String))],
      Pesewas(j['balancePesewas'] as int), Pesewas(j['nhisPesewas'] as int));
}

abstract interface class PortalRepository {
  /// Consent + "who viewed my record", scoped to the patient's own profiles.
  PrivacyRepository get privacy;
  Future<Result<List<Profile>>> profiles();
  Future<Result<QueueStatus>> queue(String profileId);
  Future<Result<List<LabResultView>>> results(String profileId);
  Future<Result<List<MedicineView>>> medicines(String profileId);
  Future<Result<List<BillView>>> bills(String profileId);
  Future<Result<(String status, String message)>> pay(String profileId, String encounterId, Pesewas amount,
      {required String phone, required String network});
}

class HttpPortalRepository implements PortalRepository {
  HttpPortalRepository(this._api) : privacy = HttpPrivacyRepository(_api, base: 'portal/v1/profiles');
  final ApiClient _api;
  @override
  final PrivacyRepository privacy;

  Result<T> _m<T>(Result<ApiResponse> r, T Function(Map<String, dynamic>) f) => switch (r) {
        Ok(:final value) when value.status >= 400 => Err(value.status == 403
            ? const AuthFailure('This record is not linked to your phone')
            : ValidationFailure(value.body['error'] as String? ?? 'Something went wrong')),
        Ok(:final value) => Ok(f(value.body)),
        Err(:final failure) => Err(failure),
      };

  @override
  Future<Result<List<Profile>>> profiles() async => _m(await _api.get('portal/v1/profiles'),
      (b) => [for (final p in b['profiles'] as List) Profile.fromJson(p as Map<String, dynamic>)]);

  @override
  Future<Result<QueueStatus>> queue(String id) async => _m(await _api.get('portal/v1/profiles/$id/queue'), QueueStatus.fromJson);

  @override
  Future<Result<List<LabResultView>>> results(String id) async => _m(await _api.get('portal/v1/profiles/$id/results'),
      (b) => [for (final r in b['results'] as List) LabResultView.fromJson(r as Map<String, dynamic>)]);

  @override
  Future<Result<List<MedicineView>>> medicines(String id) async => _m(await _api.get('portal/v1/profiles/$id/prescriptions'),
      (b) => [for (final m in b['prescriptions'] as List) MedicineView.fromJson(m as Map<String, dynamic>)]);

  @override
  Future<Result<List<BillView>>> bills(String id) async => _m(await _api.get('portal/v1/profiles/$id/bills'),
      (b) => [for (final x in b['bills'] as List) BillView.fromJson(x as Map<String, dynamic>)]);

  @override
  Future<Result<(String, String)>> pay(String id, String enc, Pesewas amount, {required String phone, required String network}) async =>
      _m(await _api.post('portal/v1/profiles/$id/bills/$enc/pay', {'amountPesewas': amount.value, 'phone': phone, 'network': network}),
          (b) => (b['status'] as String, (b['message'] as String?) ?? ''));
}
