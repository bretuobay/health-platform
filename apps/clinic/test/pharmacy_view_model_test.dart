import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/features/pharmacy/pharmacy_view_model.dart';

import 'support.dart';

void main() {
  test('load, FEFO outcome, receipt and immutable snapshots', () async {
    final (w, _, _) = await seeded();
    final vm = PharmacyViewModel(w.ops);
    addTearDown(vm.dispose);
    final initial = vm.state;
    expect(initial.queue, isEmpty);
    await vm.load();
    final loaded = vm.state;
    expect(loaded.queue, isNotEmpty);
    expect(initial.queue, isEmpty);
    expect(() => loaded.queue.clear(), throwsUnsupportedError);
    final rx = loaded.queue.first;
    final busy = <String?>[];
    vm.addListener(() => busy.add(vm.state.busyOrder));
    expect(await vm.dispense(rx), startsWith('Dispensed'));
    expect(busy, contains(rx.orderId));
    expect(vm.state.busyOrder, isNull);
    expect(vm.state.queue.any((r) => r.orderId == rx.orderId), isFalse);
    expect(loaded.dispensed, isEmpty);
    expect(() => vm.state.dispensed[rx.orderId]!.clear(), throwsUnsupportedError);
    final item = vm.state.stock.first;
    expect(await vm.receive(item, 'TEST-1', DateTime(2030), 10), contains('Received 10'));
    expect(vm.state.stock.firstWhere((s) => s.itemId == item.itemId).batches.any((b) => b.batchNo == 'TEST-1'), isTrue);
  });
}
