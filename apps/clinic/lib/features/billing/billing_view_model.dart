import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

final class BillingState {
  BillingState({
    List<BillRow> rows = const [],
    this.showSettled = false,
    this.selected,
    this.bill,
    this.patient,
    this.failure,
    this.busy = false,
    this.method = PaymentMethod.cash,
    this.momoPhone = '',
    this.lastPayment,
    this.lastMessage = '',
  }) : rows = List.unmodifiable(rows);

  final List<BillRow> rows;
  final bool showSettled;
  final BillRow? selected;
  final Bill? bill;
  final Patient? patient;
  final Failure? failure;
  final bool busy;
  final PaymentMethod method;
  final String momoPhone;
  final PaymentRecord? lastPayment;
  final String lastMessage;

  BillingState copyWith({
    List<BillRow>? rows,
    bool? showSettled,
    BillRow? selected,
    Bill? bill,
    Patient? patient,
    Failure? failure,
    bool? busy,
    PaymentMethod? method,
    String? momoPhone,
    PaymentRecord? lastPayment,
    String? lastMessage,
    bool clearSelected = false,
    bool clearBill = false,
    bool clearPatient = false,
    bool clearFailure = false,
    bool clearLastPayment = false,
  }) => BillingState(
    rows: rows ?? this.rows,
    showSettled: showSettled ?? this.showSettled,
    selected: clearSelected ? null : selected ?? this.selected,
    bill: clearBill ? null : bill ?? this.bill,
    patient: clearPatient ? null : patient ?? this.patient,
    failure: clearFailure ? null : failure ?? this.failure,
    busy: busy ?? this.busy,
    method: method ?? this.method,
    momoPhone: momoPhone ?? this.momoPhone,
    lastPayment: clearLastPayment ? null : lastPayment ?? this.lastPayment,
    lastMessage: lastMessage ?? this.lastMessage,
  );
}

/// Billing desk: today's encounters → one bill → take payment (cash or MoMo).
class BillingViewModel extends ChangeNotifier {
  BillingViewModel(this._billing, this._patients);

  final BillingRepository _billing;
  final PatientRepository _patients;
  BillingState _state = BillingState();
  BillingState get state => _state;
  void _emit(BillingState state) { _state = state; notifyListeners(); }

  List<BillRow> get visibleRows => state.showSettled ? state.rows : state.rows.where((r) => r.balance.value > 0).toList();

  /// MoMo network inferred from the number, so the cashier never picks it.
  MomoNetwork? get network {
    final p = normalizeGhanaPhone(state.momoPhone);
    return p == null ? null : momoNetworkFor(p);
  }

  void clearSelection() => _emit(state.copyWith(clearSelected: true, clearBill: true, clearLastPayment: true));

  Future<void> load() => refresh();

  Future<void> refresh() async {
    switch (await _billing.today()) {
      case Ok(:final value):
        _emit(state.copyWith(rows: value, clearFailure: true));
      case Err(failure: final f):
        _emit(state.copyWith(failure: f));
    }
  }

  void toggleSettled(bool v) => _emit(state.copyWith(showSettled: v));

  Future<void> select(BillRow r) async {
    _emit(state.copyWith(selected: r, clearBill: true, clearLastPayment: true, method: PaymentMethod.cash));
    final (b, p) = (await _billing.bill(r.encounterId), await _patients.get(r.patientId));
    _emit(state.copyWith(
      bill: switch (b) { Ok(:final value) => value, _ => null },
      patient: switch (p) { Ok(:final value) => value, _ => null },
      momoPhone: switch (p) { Ok(:final value) => value.phone, _ => null }));
  }

  void setMethod(PaymentMethod m) => _emit(state.copyWith(method: m));

  void setMomoPhone(String v) => _emit(state.copyWith(momoPhone: v));

  Future<void> pay(Pesewas amount) async {
    final r = state.selected;
    if (r == null) return;
    _emit(state.copyWith(busy: true, clearFailure: true));
    final phone = normalizeGhanaPhone(state.momoPhone);
    final result = await _billing.pay(r.encounterId, amount, state.method,
        phone: state.method == PaymentMethod.momo ? phone : null,
        network: state.method == PaymentMethod.momo ? network?.name : null);
    switch (result) {
      case Ok(value: (final p, final msg)):
        _emit(state.copyWith(lastPayment: p, lastMessage: msg));
        if (await _billing.bill(r.encounterId) case Ok(:final value)) _emit(state.copyWith(bill: value));
        await refresh();
      case Err(failure: final f):
        _emit(state.copyWith(failure: f));
    }
    _emit(state.copyWith(busy: false));
  }
}
