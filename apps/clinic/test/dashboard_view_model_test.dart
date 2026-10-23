import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/features/dashboard/dashboard_view_model.dart';

import 'support.dart';

void main() {
  test('explicit load, immutable chart preferences and range reload', () async {
    final vm = DashboardViewModel(World().ops);
    addTearDown(vm.dispose);
    expect(vm.state.data, isNull);
    await vm.load();
    expect(vm.state.data, isNotNull);
    final before = vm.state;
    vm.toggleTable('revenue');
    expect(before.tables, isEmpty);
    expect(vm.state.tables, contains('revenue'));
    expect(() => vm.state.tables.clear(), throwsUnsupportedError);
    vm.toggleTable('revenue');
    expect(vm.state.tables, isEmpty);
    final loaded = Completer<void>();
    vm.addListener(() {
      if (vm.state.days == 30 && vm.state.data != null && !loaded.isCompleted) loaded.complete();
    });
    vm.setDays(30);
    expect(vm.state.days, 30);
    expect(vm.state.data, isNull);
    await loaded.future;
    expect(vm.state.failure, isNull);
  });
}
