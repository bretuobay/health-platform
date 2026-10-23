import 'package:meta/meta.dart';

import 'api_client.dart';
import 'result.dart';

/// Break-the-glass, privacy review, consent and access log (apps/api/internal/access).

enum ConsentPurpose {
  sms('sms'),
  recordSharing('record_sharing');

  const ConsentPurpose(this.wire);
  final String wire;
  static ConsentPurpose fromWire(String s) => values.firstWhere((v) => v.wire == s);
}

extension ConsentPurposeX on ConsentPurpose {
  String get label => switch (this) {
        ConsentPurpose.sms => 'SMS updates (queue, results, receipts)',
        ConsentPurpose.recordSharing => 'Share my record with other hospitals (national health exchange)',
      };
}

@immutable
class ConsentState {
  const ConsentState(this.purpose, this.granted, this.channel, {this.recordedAt});
  final ConsentPurpose purpose;
  final bool granted;
  final String channel;
  final DateTime? recordedAt;

  factory ConsentState.fromJson(Map<String, dynamic> j) => ConsentState(ConsentPurpose.fromWire(j['purpose'] as String),
      j['granted'] as bool, j['channel'] as String,
      recordedAt: j['recordedAt'] == null ? null : DateTime.parse(j['recordedAt'] as String));
}

@immutable
class AccessEntry {
  const AccessEntry(this.at, this.who, this.role, this.what, this.facility, this.emergency);
  final DateTime at;
  final String who, role, what, facility;
  final bool emergency;

  factory AccessEntry.fromJson(Map<String, dynamic> j) => AccessEntry(DateTime.parse(j['at'] as String), j['who'] as String,
      j['role'] as String, j['what'] as String, j['facility'] as String, j['emergency'] as bool);
}

@immutable
class AccessGrant {
  const AccessGrant(this.id, this.patientName, this.mrn, this.staffName, this.role, this.reason, this.grantedAt, this.expiresAt, this.views);
  final String id, patientName, mrn, staffName, role, reason;
  final DateTime grantedAt, expiresAt;
  final int views;

  factory AccessGrant.fromJson(Map<String, dynamic> j) => AccessGrant(j['id'] as String, j['patientName'] as String,
      j['mrn'] as String, j['staffName'] as String, j['role'] as String, j['reason'] as String,
      DateTime.parse(j['grantedAt'] as String), DateTime.parse(j['expiresAt'] as String), j['viewsDuringGrant'] as int);
}

/// Shared by staff (/v1/patients/{id}/…) and patient-app (/portal/v1/profiles/{id}/…) paths.
abstract interface class PrivacyRepository {
  Future<Result<List<ConsentState>>> consents(String patientId);
  Future<Result<void>> setConsent(String patientId, ConsentPurpose purpose, bool granted);
  Future<Result<List<AccessEntry>>> accessLog(String patientId);
}

abstract interface class SecurityRepository implements PrivacyRepository {
  Future<Result<DateTime>> breakGlass(String patientId, String reason);
  Future<Result<List<AccessGrant>>> pendingReviews();
  Future<Result<void>> review(String grantId, {required bool appropriate, String? note});
}

Result<T> _map<T>(Result<ApiResponse> r, T Function(Map<String, dynamic>) f) => switch (r) {
      Ok(:final value) when value.status >= 400 =>
        Err(ValidationFailure((value.body['error'] as String?) ?? 'Request failed (${value.status})')),
      Ok(:final value) => Ok(f(value.body)),
      Err(:final failure) => Err(failure),
    };

class HttpPrivacyRepository implements PrivacyRepository {
  HttpPrivacyRepository(this.api, {required this.base});
  final ApiClient api;
  final String base; // 'v1/patients' (staff) or 'portal/v1/profiles' (patient)

  @override
  Future<Result<List<ConsentState>>> consents(String id) async => _map(await api.get('$base/$id/consents'),
      (b) => [for (final c in b['consents'] as List) ConsentState.fromJson(c as Map<String, dynamic>)]);

  @override
  Future<Result<void>> setConsent(String id, ConsentPurpose p, bool granted) async =>
      _map(await api.post('$base/$id/consents', {'purpose': p.wire, 'granted': granted}), (_) {});

  @override
  Future<Result<List<AccessEntry>>> accessLog(String id) async => _map(await api.get('$base/$id/access-log'),
      (b) => [for (final e in b['entries'] as List) AccessEntry.fromJson(e as Map<String, dynamic>)]);
}

class HttpSecurityRepository extends HttpPrivacyRepository implements SecurityRepository {
  HttpSecurityRepository(super.api) : super(base: 'v1/patients');

  @override
  Future<Result<DateTime>> breakGlass(String patientId, String reason) async =>
      _map(await api.post('v1/access/break-glass', {'patientId': patientId, 'reason': reason}),
          (b) => DateTime.parse(b['expiresAt'] as String));

  @override
  Future<Result<List<AccessGrant>>> pendingReviews() async => _map(await api.get('v1/access/reviews'),
      (b) => [for (final g in b['grants'] as List) AccessGrant.fromJson(g as Map<String, dynamic>)]);

  @override
  Future<Result<void>> review(String id, {required bool appropriate, String? note}) async => _map(
      await api.post('v1/access/reviews/$id', {'outcome': appropriate ? 'appropriate' : 'inappropriate', 'note': ?note}),
      (_) {});
}
