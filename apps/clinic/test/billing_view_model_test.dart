import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/features/billing/billing_view_model.dart';
import 'package:nkwa_core/nkwa_core.dart';

import 'support.dart';

void main() {
  test('explicit load, settled filter, MoMo payment and clearing selection', () async {
    final w = World();
    final enc = (await w.clinic.open(patientId: '1') as Ok<Encounter>).value;
    final items = (await w.clinic.catalog() as Ok<List<CatalogItem>>).value;
    await w.clinic.placeOrder(enc.id, items.firstWhere((i) => i.code == 'LAB-WIDAL').id);
    final vm = BillingViewModel(w.clinic, w.patients);
    addTearDown(vm.dispose);
    final initial = vm.state;
    expect(initial.rows, isEmpty);
    await vm.load();
    expect(initial.rows, isEmpty);
    expect(() => vm.state.rows.clear(), throwsUnsupportedError);
    await vm.select(vm.visibleRows.single);
    expect(vm.state.patient!.id, '1');
    vm.setMethod(PaymentMethod.momo);
    vm.setMomoPhone('0244123456');
    expect(vm.network, MomoNetwork.mtn);
    final beforePay = vm.state;
    final busy = <bool>[];
    vm.addListener(() => busy.add(vm.state.busy));
    await vm.pay(vm.state.bill!.balance);
    expect(busy, contains(true));
    expect(vm.state.busy, isFalse);
    expect(vm.state.lastPayment, isNotNull);
    expect(beforePay.lastPayment, isNull);
    expect(vm.state.bill!.balance.value, 0);
    expect(vm.visibleRows, isEmpty);
    vm.toggleSettled(true);
    expect(vm.visibleRows, hasLength(1));
    vm.clearSelection();
    expect(vm.state.selected, isNull);
    expect(vm.state.bill, isNull);
    expect(vm.state.lastPayment, isNull);
  });
}
