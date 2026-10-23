import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:test/test.dart';

void main() {
  test('uuidV7 is versioned and time-ordered', () {
    final a = uuidV7(DateTime.utc(2026, 10, 23, 9));
    final b = uuidV7(DateTime.utc(2026, 10, 23, 10));
    expect(a, matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
    expect(a.compareTo(b), lessThan(0));
  });

  test('offline registration queues, survives restart, then syncs once', () async {
    var online = false;
    final posted = <String>[];
    final client = MockClient((req) async {
      if (!online) throw http.ClientException('offline');
      final body = jsonDecode(req.body) as Map<String, dynamic>;
      posted.add(body['id'] as String);
      return http.Response(jsonEncode({
        'id': body['id'], 'mrn': 'NKW-2026-000042', 'fullName': 'Yaa Darko', 'givenName': 'Yaa', 'familyName': 'Darko',
        'sex': 'female', 'birthDate': '1950-01-01', 'birthDateEstimated': true, 'phone': '+233201112223',
      }), 201);
    });
    final api = ApiClient(baseUrl: Uri.parse('http://api/'), token: () async => 't', client: client);
    final store = MemoryStore();
    final outbox = OfflineOutbox(store, api);
    final repo = HttpPatientRepository(api, outbox: outbox);

    final r = await repo.register(Registration(givenName: 'Yaa', familyName: 'Darko', sex: Sex.female,
        birthDate: DateTime(1950), phone: '0201112223', birthDateEstimated: true));
    final p = ((r as Ok<RegisterOutcome>).value as Registered).patient;
    expect(p.pendingSync, isTrue);
    expect(p.phone, '+233201112223');
    expect(outbox.queued, 1);

    // App restarts: queue is reloaded from storage.
    final reloaded = OfflineOutbox(store, api);
    await reloaded.load();
    expect(reloaded.queued, 1);

    await reloaded.flush(); // still offline
    expect(reloaded.queued, 1);

    online = true;
    await reloaded.flush();
    expect(reloaded.queued, 0);
    expect(posted, [p.id], reason: 'replayed with the same client id');
  });

  test('a server rejection is parked for review, not dropped', () async {
    final client = MockClient((_) async => http.Response(jsonEncode({'error': 'possible duplicate', 'matches': []}), 409));
    final api = ApiClient(baseUrl: Uri.parse('http://api/'), token: () async => 't', client: client);
    final outbox = OfflineOutbox(MemoryStore(), api);
    await outbox.enqueue(PendingWrite(id: uuidV7(), label: 'New patient', path: 'v1/patients', body: {}, createdAt: DateTime.now()));
    await outbox.flush();
    expect(outbox.items.single.state, PendingState.needsAttention);
    expect(outbox.items.single.error, contains('duplicate'));
  });
}
