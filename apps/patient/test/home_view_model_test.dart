import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_patient/data/demo_portal.dart';
import 'package:nkwa_patient/features/home_view_model.dart';

void main() {
  test('load starts one poller, payment returns its message and dispose cancels', () async {
    final portal = DemoPortal();
    final child = (await portal.profiles() as Ok<List<Profile>>).value[1];
    _Ticker? timer;
    void Function()? poll;
    int timers = 0;
    await runZoned(() async {
      final vm = HomeViewModel(portal, child);
      final initial = vm.state;
      expect(timer, isNull);
      expect(initial.loaded, isFalse);
      await vm.load();
      expect(timers, 1);
      expect(initial.loaded, isFalse);
      expect(vm.state.loaded, isTrue);
      expect(() => vm.state.bills.clear(), throwsUnsupportedError);
      final before = vm.state;
      final changed = Completer<void>();
      void onChange() {
        vm.removeListener(onChange);
        changed.complete();
      }
      vm.addListener(onChange);
      poll!();
      await changed.future;
      expect(vm.state.queue!.position!, lessThan(before.queue!.position!));
      await vm.load();
      expect(timers, 1);
      expect(await vm.pay(vm.state.bills.single, '123'), isNull);
      expect(vm.state.failure, isA<ValidationFailure>());
      expect(await vm.pay(vm.state.bills.single, '0201234567'), contains('Paid'));
      expect(vm.owed.value, 0);
      expect(vm.state.paying, isNull);
      vm.dispose();
      expect(timer!.isActive, isFalse);
    }, zoneSpecification: ZoneSpecification(createPeriodicTimer: (self, parent, zone, duration, callback) {
      timers++;
      timer = _Ticker();
      poll = () => zone.runUnaryGuarded(callback, timer!);
      return timer!;
    }));
  });
}

class _Ticker implements Timer {
  bool _active = true;
  @override
  bool get isActive => _active;
  @override
  int get tick => 0;
  @override
  void cancel() { _active = false; }
}
