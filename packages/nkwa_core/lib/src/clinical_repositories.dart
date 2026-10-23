import 'api_client.dart';
import 'offline.dart';
import 'clinical.dart';
import 'result.dart';

sealed class OrderOutcome {
  const OrderOutcome();
}

/// Known interactions with drugs already prescribed; re-submit with an acknowledgement.
final class InteractionBlocked extends OrderOutcome {
  const InteractionBlocked(this.interactions);
  final List<({String withDrug, String severity, String note})> interactions;
}

final class OrderPlaced extends OrderOutcome {
  const OrderPlaced(this.order);
  final ClinicalOrder order;
}

/// The drug matches a recorded allergy; re-submit with an override reason to proceed.
final class AllergyBlocked extends OrderOutcome {
  const AllergyBlocked(this.substance, this.message);
  final String substance, message;
}

abstract interface class EncounterRepository {
  Future<Result<Encounter>> open({required String patientId, String? tokenId});
  Future<Result<EncounterSummary>> summary(String encounterId);
  Future<Result<List<VitalsFlag>>> recordVitals(String encounterId, Vitals v);
  Future<Result<void>> addNote(String encounterId, Map<String, String> body);
  Future<Result<void>> addDiagnosis(String encounterId, String code, {bool primary = false});
  Future<Result<OrderOutcome>> placeOrder(String encounterId, String itemId,
      {int quantity = 1, String? instructions, String? overrideReason, String? interactionOverride,
      String? frequency, int? durationDays});
  Future<Result<List<Diagnosis>>> searchIcd10(String q);
  Future<Result<List<CatalogItem>>> catalog({OrderKind? kind, String q = ''});
  Future<Result<void>> close(String encounterId);
}

abstract interface class BillingRepository {
  Future<Result<List<BillRow>>> today();
  Future<Result<Bill>> bill(String encounterId);
  Future<Result<(PaymentRecord, String)>> pay(String encounterId, Pesewas amount, PaymentMethod method,
      {String? phone, String? network});
}

Result<T> _map<T>(Result<ApiResponse> r, T Function(Map<String, dynamic>) f) => switch (r) {
      Ok(:final value) => Ok(f(value.body)),
      Err(:final failure) => Err(failure),
    };

class HttpEncounterRepository implements EncounterRepository {
  HttpEncounterRepository(this._api, {this.outbox});
  final ApiClient _api;
  final OfflineOutbox? outbox;

  @override
  Future<Result<Encounter>> open({required String patientId, String? tokenId}) async =>
      _map(await _api.post('v1/encounters', {'patientId': patientId, 'tokenId': ?tokenId}), Encounter.fromJson);

  @override
  Future<Result<EncounterSummary>> summary(String id) async =>
      _map(await _api.get('v1/encounters/$id'), EncounterSummary.fromJson);

  /// Bedside charting must work offline: vitals carry a device id and queue on failure.
  @override
  Future<Result<List<VitalsFlag>>> recordVitals(String id, Vitals v) async {
    final body = {...v.toJson(), 'id': uuidV7()};
    final path = 'v1/encounters/$id/vitals';
    return switch (await _api.post(path, body)) {
      Err(failure: NetworkFailure()) when outbox != null => await outbox!
          .enqueue(PendingWrite(id: body['id']! as String, label: 'Vitals', path: path, body: body, createdAt: DateTime.now()))
          .then((_) => const Err<List<VitalsFlag>>(QueuedOffline())),
      final r => _map(r, (b) => [for (final f in b['flags'] as List) VitalsFlag.fromJson(f as Map<String, dynamic>)]),
    };
  }

  @override
  Future<Result<void>> addNote(String id, Map<String, String> body) async =>
      _map(await _api.post('v1/encounters/$id/notes', {'template': 'soap', 'body': body}), (_) {});

  @override
  Future<Result<void>> addDiagnosis(String id, String code, {bool primary = false}) async =>
      _map(await _api.post('v1/encounters/$id/diagnoses', {'code': code, 'primary': primary}), (_) {});

  @override
  Future<Result<OrderOutcome>> placeOrder(String id, String itemId,
          {int quantity = 1, String? instructions, String? overrideReason, String? interactionOverride,
          String? frequency, int? durationDays}) async =>
      switch (await _api.post('v1/encounters/$id/orders', {
        'frequency': ?frequency,
        'durationDays': ?durationDays,
        'itemId': itemId,
        'quantity': quantity,
        'instructions': ?instructions,
        'overrideReason': ?overrideReason,
        'interactionOverride': ?interactionOverride,
      })) {
        Ok(:final value) when value.status == 409 && value.body['interactions'] != null => Ok(InteractionBlocked([
            for (final i in value.body['interactions'] as List)
              (withDrug: (i as Map)['with'] as String, severity: i['severity'] as String, note: i['note'] as String),
          ])),
        Ok(:final value) when value.status == 409 && value.body['allergy'] != null =>
          Ok(AllergyBlocked(value.body['allergy'] as String, value.body['error'] as String)),
        Ok(:final value) => Ok(OrderPlaced(ClinicalOrder.fromJson(value.body))),
        Err(:final failure) => Err(failure),
      };

  @override
  Future<Result<void>> close(String id) async => _map(await _api.post('v1/encounters/$id/close'), (_) {});

  @override
  Future<Result<List<Diagnosis>>> searchIcd10(String q) async => _map(await _api.get('v1/reference/icd10', {'q': q}),
      (b) => [for (final d in b['codes'] as List) Diagnosis.fromJson(d as Map<String, dynamic>)]);

  @override
  Future<Result<List<CatalogItem>>> catalog({OrderKind? kind, String q = ''}) async =>
      _map(await _api.get('v1/reference/catalog', {'kind': kind?.name ?? '', 'q': q}),
          (b) => [for (final i in b['items'] as List) CatalogItem.fromJson(i as Map<String, dynamic>)]);
}

class HttpBillingRepository implements BillingRepository {
  HttpBillingRepository(this._api);
  final ApiClient _api;

  @override
  Future<Result<List<BillRow>>> today() async => _map(await _api.get('v1/billing/encounters'),
      (b) => [for (final r in b['bills'] as List) BillRow.fromJson(r as Map<String, dynamic>)]);

  @override
  Future<Result<Bill>> bill(String id) async => _map(await _api.get('v1/billing/encounters/$id'), Bill.fromJson);

  @override
  Future<Result<(PaymentRecord, String)>> pay(String id, Pesewas amount, PaymentMethod method,
          {String? phone, String? network}) async =>
      _map(
        await _api.post('v1/billing/encounters/$id/payments', {
          'amountPesewas': amount.value,
          'method': method.name,
          'phone': ?phone,
          'network': ?network,
        }),
        (b) => (PaymentRecord.fromJson(b['payment'] as Map<String, dynamic>), (b['message'] as String?) ?? ''),
      );
}
