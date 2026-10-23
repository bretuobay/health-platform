import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

/// Everything for one profile. The queue polls every 15 s while open: cheap
/// on mobile data, and fast enough for a waiting hall.
class HomeViewModel extends ChangeNotifier {
  HomeViewModel(this._portal, this.profile, {this.pollEvery = const Duration(seconds: 15)}) {
    refresh();
    _timer = Timer.periodic(pollEvery, (_) => _pollQueue());
  }

  final PortalRepository _portal;
  final Profile profile;
  final Duration pollEvery;
  Timer? _timer;

  QueueStatus? queue;
  List<LabResultView> results = const [];
  List<MedicineView> medicines = const [];
  List<BillView> bills = const [];
  Failure? failure;
  bool loaded = false;
  String? paying;
  String? toast;

  Pesewas get owed => Pesewas(bills.fold(0, (t, b) => t + b.balance.value));

  Future<void> refresh() async {
    final r = await (_portal.queue(profile.id), _portal.results(profile.id), _portal.medicines(profile.id), _portal.bills(profile.id)).wait;
    if (r.$1 case Ok(:final value)) queue = value;
    if (r.$2 case Ok(:final value)) results = value;
    if (r.$3 case Ok(:final value)) medicines = value;
    if (r.$4 case Ok(:final value)) bills = value;
    failure = [r.$1, r.$2, r.$3, r.$4].whereType<Err<Object?>>().firstOrNull?.failure;
    loaded = true;
    notifyListeners();
  }

  Future<void> _pollQueue() async {
    if (await _portal.queue(profile.id) case Ok(:final value)) {
      queue = value;
      notifyListeners();
    }
  }

  Future<void> pay(BillView b, String phone) async {
    final e164 = normalizeGhanaPhone(phone);
    final net = e164 == null ? null : momoNetworkFor(e164);
    if (e164 == null || net == null) {
      failure = const ValidationFailure('Enter a Ghana mobile money number');
      notifyListeners();
      return;
    }
    paying = b.encounterId;
    failure = null;
    notifyListeners();
    switch (await _portal.pay(profile.id, b.encounterId, b.balance, phone: e164, network: net.name)) {
      case Ok(value: (final status, final msg)):
        toast = status == 'succeeded' ? 'Paid ${b.balance.cedis}. Thank you!' : msg;
      case Err(failure: final f):
        failure = f;
    }
    paying = null;
    await refresh();
  }

  String? takeToast() {
    final t = toast;
    toast = null;
    return t;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
