import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

class PharmacyViewModel extends ChangeNotifier {
  PharmacyViewModel(this._pharmacy) {
    refresh();
  }

  final PharmacyRepository _pharmacy;
  List<Prescription> queue = const [];
  List<StockItem> stock = const [];
  Failure? failure;
  String? busyOrder;
  String? toast;
  final dispensed = <String, List<(String, int)>>{}; // orderId → batches, for the label

  int get alertCount => stock.where((s) => s.alerts.isNotEmpty).length;

  Future<void> refresh() async {
    final (q, s) = (await _pharmacy.queue(), await _pharmacy.stock());
    if (q case Ok(:final value)) queue = value;
    if (s case Ok(:final value)) stock = value;
    failure = switch ((q, s)) { (Err(failure: final f), _) || (_, Err(failure: final f)) => f, _ => null };
    notifyListeners();
  }

  Future<void> dispense(Prescription rx) async {
    busyOrder = rx.orderId;
    failure = null;
    notifyListeners();
    switch (await _pharmacy.dispense(rx.orderId)) {
      case Ok(:final value):
        dispensed[rx.orderId] = value;
        toast = 'Dispensed ${rx.quantity} × ${rx.drug} from ${value.map((b) => '${b.$1} (${b.$2})').join(', ')}';
      case Err(failure: final f):
        failure = f;
    }
    busyOrder = null;
    await refresh();
  }

  Future<bool> receive(StockItem item, String batch, DateTime expires, int qty) async {
    final r = await _pharmacy.receive(item.itemId, batch, expires, qty);
    if (r case Err(failure: final f)) {
      failure = f;
      notifyListeners();
      return false;
    }
    toast = 'Received $qty × ${item.name} (batch $batch)';
    await refresh();
    return true;
  }

  String? takeToast() {
    final t = toast;
    toast = null;
    return t;
  }
}
