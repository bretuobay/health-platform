import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

final class BedBoardState {
  BedBoardState({
    this.board,
    this.wardFilter,
    this.failure,
  });

  final BedBoard? board;
  final String? wardFilter;
  final Failure? failure;

  BedBoardState copyWith({
    BedBoard? board,
    String? wardFilter,
    Failure? failure,
    bool clearBoard = false,
    bool clearWardFilter = false,
    bool clearFailure = false,
  }) => BedBoardState(
    board: clearBoard ? null : board ?? this.board,
    wardFilter: clearWardFilter ? null : wardFilter ?? this.wardFilter,
    failure: clearFailure ? null : failure ?? this.failure,
  );
}

/// Live bed board (SSE): every admission, transfer, discharge and cleaning
/// shows up on every screen within a second.
class BedBoardViewModel extends ChangeNotifier {
  BedBoardViewModel(this._ipd);

  final IpdRepository _ipd;
  StreamSubscription<BedBoard>? _sub;
  BedBoardState _state = BedBoardState();
  BedBoardState get state => _state;
  void _emit(BedBoardState state) { _state = state; notifyListeners(); }

  void load() {
    _sub ??= _ipd.watchBoard().listen((b) => _emit(state.copyWith(board: b)));
  }

  List<WardView> get wards => [
    for (final w in state.board?.wards ?? const <WardView>[])
      if (state.wardFilter == null || w.id == state.wardFilter) w,
  ];

  void setWard(String? id) => _emit(state.copyWith(wardFilter: id, clearWardFilter: id == null));

  Future<void> setStatus(BedView bed, BedStatus s) async {
    if (await _ipd.setBedStatus(bed.id, s) case Err(failure: final f)) {
      _emit(state.copyWith(failure: f));
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
