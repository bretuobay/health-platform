import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

/// Live bed board (SSE): every admission, transfer, discharge and cleaning
/// shows up on every screen within a second.
class BedBoardViewModel extends ChangeNotifier {
  BedBoardViewModel(this._ipd) {
    _sub = _ipd.watchBoard().listen((b) {
      board = b;
      notifyListeners();
    });
  }

  final IpdRepository _ipd;
  StreamSubscription<BedBoard>? _sub;
  BedBoard? board;
  String? wardFilter;
  Failure? failure;

  List<WardView> get wards => [for (final w in board?.wards ?? const <WardView>[]) if (wardFilter == null || w.id == wardFilter) w];

  void setWard(String? id) {
    wardFilter = id;
    notifyListeners();
  }

  Future<void> setStatus(BedView bed, BedStatus s) async {
    if (await _ipd.setBedStatus(bed.id, s) case Err(failure: final f)) {
      failure = f;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}
