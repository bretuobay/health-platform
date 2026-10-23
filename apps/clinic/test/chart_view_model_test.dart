import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/features/ward/ward_view_models.dart';
import 'package:nkwa_core/nkwa_core.dart';

import 'support.dart';

void main() {
  test('chart actions return outcomes and preserve failures through refresh', () async {
    final (w, _, admissionId) = await seeded();
    final vm = ChartViewModel(admissionId, w.ops);
    addTearDown(vm.dispose);
    final initial = vm.state;
    expect(initial.chart, isNull);
    await vm.load();
    expect(initial.chart, isNull);
    expect(vm.state.chart!.doses, isNotEmpty);
    final dose = vm.state.chart!.doses.first;
    expect((await vm.record(dose, DoseStatus.held)).ok, isFalse);
    expect(vm.state.failure, isA<ValidationFailure>());
    expect(vm.state.busy, isFalse);
    final result = await vm.record(dose, DoseStatus.given);
    expect(result.ok, isTrue);
    expect(result.message, '${dose.drug}: given');
    expect(vm.state.failure, isNull);
    expect(vm.state.chart!.doses.first.status, DoseStatus.given);
    expect(() => vm.rounds.clear(), throwsUnsupportedError);
    expect(() => vm.rounds.values.first.clear(), throwsUnsupportedError);
    expect((await vm.startDischarge()).ok, isTrue);
    expect(vm.state.discharge!.started, isTrue);
    final blocked = await vm.complete();
    expect(blocked.message, isNull);
    expect(vm.state.failure!.message, startsWith('Still needed:'));
  });
}
