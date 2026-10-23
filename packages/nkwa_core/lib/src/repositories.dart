import 'api_client.dart';
import 'offline.dart';
import 'validators.dart';
import 'models.dart';
import 'result.dart';

/// Registration outcome: either created, or the server found likely duplicates.
sealed class RegisterOutcome {
  const RegisterOutcome();
}

final class Registered extends RegisterOutcome {
  const Registered(this.patient);
  final Patient patient;
}

final class PossibleDuplicates extends RegisterOutcome {
  const PossibleDuplicates(this.matches);
  final List<DuplicateMatch> matches;

  /// A Ghana Card / NHIS match cannot be overridden by "register anyway".
  bool get blocking => matches.any((m) => m.strength == MatchStrength.definite);
}

abstract interface class PatientRepository {
  Future<Result<List<Patient>>> search(String query);
  Future<Result<Patient>> get(String id);
  Future<Result<RegisterOutcome>> register(Registration r, {bool confirmNew = false});
}

abstract interface class QueueRepository {
  Future<Result<QueueToken>> issue({
    required Patient patient,
    required String servicePoint,
    TokenPriority priority = TokenPriority.normal,
  });
  Future<Result<QueueToken>> transition(String tokenId, TokenStatus next, {String? room});
  Stream<QueueBoard> watchBoard(String servicePoint);
}

class HttpPatientRepository implements PatientRepository {
  HttpPatientRepository(this._api, {this.outbox});
  final ApiClient _api;
  final OfflineOutbox? outbox;

  @override
  Future<Result<List<Patient>>> search(String query) async => switch (await _api.get('v1/patients', {'q': query})) {
        Ok(:final value) => Ok([
            for (final p in value.body['patients'] as List) Patient.fromJson(p as Map<String, dynamic>),
          ]),
        Err(:final failure) => Err(failure),
      };

  @override
  Future<Result<Patient>> get(String id) async => switch (await _api.get('v1/patients/$id')) {
        Ok(:final value) => Ok(Patient.fromJson(value.body)),
        Err(:final failure) => Err(failure),
      };

  @override
  Future<Result<RegisterOutcome>> register(Registration r, {bool confirmNew = false}) async {
    final id = uuidV7(); // same id on every retry → the server registers once
    final body = r.toJson(confirmNew: confirmNew, id: id);
    switch (await _api.post('v1/patients', body)) {
      case Ok(:final value) when value.status == 409:
        return Ok(PossibleDuplicates([
          for (final m in value.body['matches'] as List) DuplicateMatch.fromJson(m as Map<String, dynamic>),
        ]));
      case Ok(:final value):
        return Ok(Registered(Patient.fromJson(value.body)));
      case Err(failure: NetworkFailure()) when outbox != null:
        await outbox!.enqueue(PendingWrite(id: id, label: 'New patient: ${r.givenName} ${r.familyName}',
            path: 'v1/patients', body: body, createdAt: DateTime.now()));
        return Ok(Registered(Patient(
          id: id, mrn: 'Pending sync', fullName: '${r.givenName} ${r.otherNames} ${r.familyName}'.replaceAll(RegExp(r'\s+'), ' ').trim(),
          givenName: r.givenName, otherNames: r.otherNames, familyName: r.familyName, sex: r.sex, birthDate: r.birthDate,
          birthDateEstimated: r.birthDateEstimated, phone: normalizeGhanaPhone(r.phone) ?? r.phone,
          ghanaCard: r.ghanaCard.isEmpty ? null : r.ghanaCard, nhisNumber: r.nhisNumber.isEmpty ? null : r.nhisNumber,
          pendingSync: true,
        )));
      case Err(:final failure):
        return Err(failure);
    }
  }
}

class HttpQueueRepository implements QueueRepository {
  HttpQueueRepository(this._api);
  final ApiClient _api;

  @override
  Future<Result<QueueToken>> issue({
    required Patient patient,
    required String servicePoint,
    TokenPriority priority = TokenPriority.normal,
  }) async =>
      _token(await _api.post('v1/queue/tokens', {
        'patientId': patient.id,
        'patientName': patient.displayName,
        'servicePoint': servicePoint,
        'priority': priority.name,
      }));

  @override
  Future<Result<QueueToken>> transition(String tokenId, TokenStatus next, {String? room}) async =>
      _token(await _api.post('v1/queue/tokens/$tokenId/${next.wire}${room == null ? '' : '?room=${Uri.encodeQueryComponent(room)}'}'));

  @override
  Stream<QueueBoard> watchBoard(String servicePoint) =>
      _api.sse('v1/queue/boards/$servicePoint/stream').map(QueueBoard.fromJson);

  Result<QueueToken> _token(Result<ApiResponse> r) => switch (r) {
        Ok(:final value) => Ok(QueueToken.fromJson(value.body)),
        Err(:final failure) => Err(failure),
      };
}
