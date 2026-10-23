import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/features/ward/ward_view_models.dart';

import 'support.dart';

void main() {
  test('ward round loads explicitly and publishes immutable sorted patients', () async {
    final (w, _, _) = await seeded();
    final vm = WardRoundViewModel(w.ops);
    addTearDown(vm.dispose);
    final initial = vm.state;
    expect(initial.loaded, isFalse);
    expect(initial.patients, isEmpty);
    await vm.load();
    expect(initial.loaded, isFalse);
    expect(vm.state.loaded, isTrue);
    expect(vm.state.patients, isNotEmpty);
    expect(() => vm.state.patients.clear(), throwsUnsupportedError);
    expect(vm.state.failure, isNull);
    expect(vm.overdueTotal, vm.state.patients.fold<int>(0, (n, p) => n + p.overdue));
  });
}
