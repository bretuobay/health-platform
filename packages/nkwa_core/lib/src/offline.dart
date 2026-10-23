import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'api_client.dart';
import 'result.dart';

/// UUIDv7: time-ordered, generated on the device so an offline write keeps
/// the same identity when it is replayed (the API treats a known id as a no-op).
String uuidV7([DateTime? now, Random? random]) {
  final r = random ?? Random.secure();
  final ms = (now ?? DateTime.now()).millisecondsSinceEpoch;
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  for (var i = 0; i < 6; i++) {
    b[i] = (ms >> (8 * (5 - i))) & 0xff;
  }
  b[6] = (b[6] & 0x0f) | 0x70; // version 7
  b[8] = (b[8] & 0x3f) | 0x80; // RFC 4122 variant
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

/// Minimal persistence port; the app backs it with shared_preferences.
abstract interface class KeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

class MemoryStore implements KeyValueStore {
  final _m = <String, String>{};
  @override
  Future<String?> read(String key) async => _m[key];
  @override
  Future<void> write(String key, String value) async => _m[key] = value;
}

enum PendingState { queued, needsAttention }

/// A write made while offline. Only append-only, idempotent writes go here
/// (new patient, vitals), so replay never needs merge logic.
class PendingWrite {
  PendingWrite({required this.id, required this.label, required this.path, required this.body,
      required this.createdAt, this.state = PendingState.queued, this.error});

  final String id, label, path;
  final Map<String, dynamic> body;
  final DateTime createdAt;
  PendingState state;
  String? error;

  Map<String, dynamic> toJson() => {
        'id': id, 'label': label, 'path': path, 'body': body,
        'createdAt': createdAt.toIso8601String(), 'state': state.name, 'error': error,
      };

  factory PendingWrite.fromJson(Map<String, dynamic> j) => PendingWrite(
        id: j['id'] as String,
        label: j['label'] as String,
        path: j['path'] as String,
        body: (j['body'] as Map).cast<String, dynamic>(),
        createdAt: DateTime.parse(j['createdAt'] as String),
        state: PendingState.values.byName(j['state'] as String),
        error: j['error'] as String?,
      );
}

/// Durable queue of offline writes, flushed in order when the API is reachable.
class OfflineOutbox {
  OfflineOutbox(this._store, this._api);

  static const _key = 'nkwa.outbox.v1';
  final KeyValueStore _store;
  final ApiClient _api;
  final _changes = StreamController<List<PendingWrite>>.broadcast();
  List<PendingWrite> _items = [];
  bool _flushing = false;
  bool online = true;

  List<PendingWrite> get items => List.unmodifiable(_items);
  Stream<List<PendingWrite>> get changes => _changes.stream;
  int get queued => _items.where((w) => w.state == PendingState.queued).length;

  Future<void> load() async {
    final raw = await _store.read(_key);
    _items = raw == null
        ? []
        : [for (final j in jsonDecode(raw) as List) PendingWrite.fromJson(j as Map<String, dynamic>)];
    _emit();
  }

  Future<void> enqueue(PendingWrite w) async {
    if (_items.any((x) => x.id == w.id)) return;
    _items.add(w);
    online = false;
    await _persist();
  }

  /// Sends queued writes oldest-first. Stops at the first network failure (still
  /// offline). A server rejection (duplicate patient, invalid data) is parked as
  /// needsAttention for a human, never silently dropped.
  Future<void> flush() async {
    if (_flushing) return;
    _flushing = true;
    try {
      for (final w in _items.where((w) => w.state == PendingState.queued).toList()) {
        switch (await _api.post(w.path, w.body)) {
          case Ok(:final value) when value.status < 300:
            _items.remove(w);
            online = true;
          case Ok(:final value):
            w
              ..state = PendingState.needsAttention
              ..error = value.status == 409 ? 'Possible duplicate patient: review at the front desk' : 'Rejected (${value.status})';
            online = true;
          case Err(failure: NetworkFailure()):
            online = false;
            return;
          case Err(:final failure):
            w
              ..state = PendingState.needsAttention
              ..error = failure.message;
        }
        await _persist();
      }
    } finally {
      _flushing = false;
      await _persist();
    }
  }

  Future<void> discard(String id) async {
    _items.removeWhere((w) => w.id == id);
    await _persist();
  }

  Future<void> _persist() async {
    await _store.write(_key, jsonEncode([for (final w in _items) w.toJson()]));
    _emit();
  }

  void _emit() => _changes.add(items);
}
