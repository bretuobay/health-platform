import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

/// Billing desk: today's encounters → one bill → take payment (cash or MoMo).
class BillingViewModel extends ChangeNotifier {
  BillingViewModel(this._billing, this._patients) {
    refresh();
  }

  final BillingRepository _billing;
  final PatientRepository _patients;

  List<BillRow> rows = const [];
  bool showSettled = false;
  BillRow? selected;
  Bill? bill;
  Patient? patient;
  Failure? failure;
  bool busy = false;

  PaymentMethod method = PaymentMethod.cash;
  String momoPhone = '';
  PaymentRecord? lastPayment;
  String lastMessage = '';

  List<BillRow> get visibleRows => showSettled ? rows : rows.where((r) => r.balance.value > 0).toList();

  /// MoMo network inferred from the number, so the cashier never picks it.
  MomoNetwork? get network {
    final p = normalizeGhanaPhone(momoPhone);
    return p == null ? null : momoNetworkFor(p);
  }

  void clearSelection() {
    selected = null;
    bill = null;
    lastPayment = null;
    notifyListeners();
  }

  Future<void> refresh() async {
    switch (await _billing.today()) {
      case Ok(:final value):
        rows = value;
        failure = null;
      case Err(failure: final f):
        failure = f;
    }
    notifyListeners();
  }

  void toggleSettled(bool v) {
    showSettled = v;
    notifyListeners();
  }

  Future<void> select(BillRow r) async {
    selected = r;
    bill = null;
    lastPayment = null;
    method = PaymentMethod.cash;
    notifyListeners();
    final (b, p) = (await _billing.bill(r.encounterId), await _patients.get(r.patientId));
    if (b case Ok(:final value)) bill = value;
    if (p case Ok(:final value)) {
      patient = value;
      momoPhone = value.phone;
    }
    notifyListeners();
  }

  void setMethod(PaymentMethod m) {
    method = m;
    notifyListeners();
  }

  void setMomoPhone(String v) {
    momoPhone = v;
    notifyListeners();
  }

  Future<void> pay(Pesewas amount) async {
    final r = selected;
    if (r == null) return;
    busy = true;
    failure = null;
    notifyListeners();
    final phone = normalizeGhanaPhone(momoPhone);
    final result = await _billing.pay(r.encounterId, amount, method,
        phone: method == PaymentMethod.momo ? phone : null,
        network: method == PaymentMethod.momo ? network?.name : null);
    switch (result) {
      case Ok(value: (final p, final msg)):
        lastPayment = p;
        lastMessage = msg;
        if (await _billing.bill(r.encounterId) case Ok(:final value)) bill = value;
        await refresh();
      case Err(failure: final f):
        failure = f;
    }
    busy = false;
    notifyListeners();
  }
}
