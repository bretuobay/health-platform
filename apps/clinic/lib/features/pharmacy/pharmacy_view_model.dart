import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

final class PharmacyState {
  PharmacyState({
    List<Prescription> queue = const [],
    List<StockItem> stock = const [],
    this.failure,
    this.busyOrder,
    Map<String, List<(String, int)>> dispensed = const {},
  }) : queue = List.unmodifiable(queue),
       stock = List.unmodifiable(stock),
       dispensed = Map.unmodifiable(dispensed.map((id, batches) =>
           MapEntry(id, List<(String, int)>.unmodifiable(batches))));

  final List<Prescription> queue;
  final List<StockItem> stock;
  final Failure? failure;
  final String? busyOrder;
  final Map<String, List<(String, int)>> dispensed;

  PharmacyState copyWith({
    List<Prescription>? queue,
    List<StockItem>? stock,
    Failure? failure,
    String? busyOrder,
    Map<String, List<(String, int)>>? dispensed,
    bool clearFailure = false,
    bool clearBusyOrder = false,
  }) => PharmacyState(
    queue: queue ?? this.queue,
    stock: stock ?? this.stock,
    failure: clearFailure ? null : failure ?? this.failure,
    busyOrder: clearBusyOrder ? null : busyOrder ?? this.busyOrder,
    dispensed: dispensed ?? this.dispensed,
  );
}

class PharmacyViewModel extends ChangeNotifier {
  PharmacyViewModel(this._pharmacy);

  final PharmacyRepository _pharmacy;
  PharmacyState _state = PharmacyState();
  PharmacyState get state => _state;
  void _emit(PharmacyState state) { _state = state; notifyListeners(); }

  int get alertCount => state.stock.where((s) => s.alerts.isNotEmpty).length;

  Future<void> load() => refresh();

  Future<void> refresh({bool finishDispense = false}) async {
    final (q, s) = (await _pharmacy.queue(), await _pharmacy.stock());
    final failure = switch ((q, s)) { (Err(failure: final f), _) || (_, Err(failure: final f)) => f, _ => null };
    _emit(state.copyWith(
      queue: switch (q) { Ok(:final value) => value, _ => null },
      stock: switch (s) { Ok(:final value) => value, _ => null },
      failure: failure, clearFailure: failure == null, clearBusyOrder: finishDispense));
  }

  Future<String?> dispense(Prescription rx) async {
    _emit(state.copyWith(busyOrder: rx.orderId, clearFailure: true));
    String? message;
    switch (await _pharmacy.dispense(rx.orderId)) {
      case Ok(:final value):
        _emit(state.copyWith(dispensed: {...state.dispensed, rx.orderId: List.unmodifiable(value)}));
        message = 'Dispensed ${rx.quantity} × ${rx.drug} from ${value.map((b) => '${b.$1} (${b.$2})').join(', ')}';
      case Err(failure: final f):
        _emit(state.copyWith(failure: f));
    }
    await refresh(finishDispense: true);
    return message;
  }

  Future<String?> receive(StockItem item, String batch, DateTime expires, int qty) async {
    final r = await _pharmacy.receive(item.itemId, batch, expires, qty);
    if (r case Err(failure: final f)) {
      _emit(state.copyWith(failure: f));
      return null;
    }
    await refresh();
    return 'Received $qty × ${item.name} (batch $batch)';
  }
}
