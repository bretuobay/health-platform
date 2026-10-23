import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

/// Live board for one service point. Shared by the TV display and the
/// consult worklist, so both always show the same order.
class QueueBoardViewModel extends ChangeNotifier {
  QueueBoardViewModel(this._queue, {this.servicePoint = 'OPD-GEN'}) {
    _watch();
  }

  final QueueRepository _queue;
  String servicePoint;
  QueueBoard? board;
  String? lastCalled; // drives the "now calling" flash on the TV
  StreamSubscription<QueueBoard>? _sub;

  bool get loading => board == null;

  void _watch() {
    _sub?.cancel();
    board = null;
    _sub = _queue.watchBoard(servicePoint).listen((b) {
      final called = b.nowServing.where((t) => t.status == TokenStatus.called).firstOrNull;
      if (called != null && called.number != lastCalled) lastCalled = called.number;
      board = b;
      notifyListeners();
    });
  }

  void selectServicePoint(String sp) {
    if (sp == servicePoint) return;
    servicePoint = sp;
    _watch();
    notifyListeners();
  }

  Future<Result<QueueToken>> callNext(String room) async {
    final next = board?.waiting.firstOrNull;
    if (next == null) return const Err(ValidationFailure('Nobody is waiting.'));
    return _queue.transition(next.id, TokenStatus.called, room: room);
  }

  Future<Result<QueueToken>> move(QueueToken t, TokenStatus next) => _queue.transition(t.id, next);

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
