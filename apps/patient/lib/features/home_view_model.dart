import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

final class HomeState {
  HomeState({
    this.queue,
    List<LabResultView> results = const [],
    List<MedicineView> medicines = const [],
    List<BillView> bills = const [],
    this.failure,
    this.loaded = false,
    this.paying,
  }) : results = List.unmodifiable(results),
       medicines = List.unmodifiable(medicines),
       bills = List.unmodifiable(bills);

  final QueueStatus? queue;
  final List<LabResultView> results;
  final List<MedicineView> medicines;
  final List<BillView> bills;
  final Failure? failure;
  final bool loaded;
  final String? paying;

  HomeState copyWith({
    QueueStatus? queue,
    List<LabResultView>? results,
    List<MedicineView>? medicines,
    List<BillView>? bills,
    Failure? failure,
    bool? loaded,
    String? paying,
    bool clearQueue = false,
    bool clearFailure = false,
    bool clearPaying = false,
  }) => HomeState(
    queue: clearQueue ? null : queue ?? this.queue,
    results: results ?? this.results,
    medicines: medicines ?? this.medicines,
    bills: bills ?? this.bills,
    failure: clearFailure ? null : failure ?? this.failure,
    loaded: loaded ?? this.loaded,
    paying: clearPaying ? null : paying ?? this.paying,
  );
}

/// Everything for one profile. The queue polls every 15 s while open: cheap
/// on mobile data, and fast enough for a waiting hall.
class HomeViewModel extends ChangeNotifier {
  HomeViewModel(this._portal, this.profile, {this.pollEvery = const Duration(seconds: 15)});

  final PortalRepository _portal;
  final Profile profile;
  final Duration pollEvery;
  Timer? _timer;
  HomeState _state = HomeState();
  HomeState get state => _state;
  void _emit(HomeState state) { _state = state; notifyListeners(); }

  Pesewas get owed => Pesewas(state.bills.fold(0, (t, b) => t + b.balance.value));

  Future<void> load() {
    _timer ??= Timer.periodic(pollEvery, (_) => _pollQueue());
    return refresh();
  }

  Future<void> refresh({bool finishPayment = false}) async {
    final r = await (_portal.queue(profile.id), _portal.results(profile.id), _portal.medicines(profile.id), _portal.bills(profile.id)).wait;
    final failure = [r.$1, r.$2, r.$3, r.$4].whereType<Err<Object?>>().firstOrNull?.failure;
    _emit(state.copyWith(
      queue: switch (r.$1) { Ok(:final value) => value, _ => null },
      results: switch (r.$2) { Ok(:final value) => value, _ => null },
      medicines: switch (r.$3) { Ok(:final value) => value, _ => null },
      bills: switch (r.$4) { Ok(:final value) => value, _ => null },
      failure: failure, clearFailure: failure == null, loaded: true, clearPaying: finishPayment));
  }

  Future<void> _pollQueue() async {
    if (await _portal.queue(profile.id) case Ok(:final value)) {
      _emit(state.copyWith(queue: value));
    }
  }

  Future<String?> pay(BillView b, String phone) async {
    final e164 = normalizeGhanaPhone(phone);
    final net = e164 == null ? null : momoNetworkFor(e164);
    if (e164 == null || net == null) {
      _emit(state.copyWith(failure: const ValidationFailure('Enter a Ghana mobile money number')));
      return null;
    }
    _emit(state.copyWith(paying: b.encounterId, clearFailure: true));
    String? message;
    switch (await _portal.pay(profile.id, b.encounterId, b.balance, phone: e164, network: net.name)) {
      case Ok(value: (final status, final msg)):
        message = status == 'succeeded' ? 'Paid ${b.balance.cedis}. Thank you!' : msg;
      case Err(failure: final f):
        _emit(state.copyWith(failure: f));
    }
    await refresh(finishPayment: true);
    return message;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
