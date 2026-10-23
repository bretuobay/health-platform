import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

final class QueueBoardState {
  QueueBoardState({
    this.servicePoint = 'OPD-GEN',
    this.board,
    this.lastCalled,
  });

  final String servicePoint;
  final QueueBoard? board;
  final String? lastCalled;

  QueueBoardState copyWith({
    String? servicePoint,
    QueueBoard? board,
    String? lastCalled,
    bool clearBoard = false,
    bool clearLastCalled = false,
  }) => QueueBoardState(
    servicePoint: servicePoint ?? this.servicePoint,
    board: clearBoard ? null : board ?? this.board,
    lastCalled: clearLastCalled ? null : lastCalled ?? this.lastCalled,
  );
}

/// Live board for one service point. Shared by the TV display and the
/// consult worklist, so both always show the same order.
class QueueBoardViewModel extends ChangeNotifier {
  QueueBoardViewModel(this._queue, {String servicePoint = 'OPD-GEN'})
      : _state = QueueBoardState(servicePoint: servicePoint);

  final QueueRepository _queue;
  QueueBoardState _state;
  QueueBoardState get state => _state;
  void _emit(QueueBoardState state) { _state = state; notifyListeners(); }
  StreamSubscription<QueueBoard>? _sub;

  bool get loading => state.board == null;

  void load() {
    if (_sub == null) _watch();
  }

  void _watch() {
    _sub?.cancel();
    _emit(state.copyWith(clearBoard: true));
    _sub = _queue.watchBoard(state.servicePoint).listen((b) {
      final called = b.nowServing.where((t) => t.status == TokenStatus.called).firstOrNull;
      _emit(state.copyWith(board: b, lastCalled: called?.number));
    });
  }

  void selectServicePoint(String sp) {
    if (sp == state.servicePoint) return;
    _emit(state.copyWith(servicePoint: sp));
    _watch();
  }

  Future<Result<QueueToken>> callNext(String room) async {
    final next = state.board?.waiting.firstOrNull;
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
