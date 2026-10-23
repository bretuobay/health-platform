import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/features/claims/claims_view_model.dart';
import 'package:nkwa_core/nkwa_core.dart';

import 'support.dart';

void main() {
  test('load, filtering, export and outcomes keep immutable snapshots', () async {
    final w = World();
    final enc = (await w.clinic.open(patientId: '1') as Ok<Encounter>).value;
    await w.clinic.addDiagnosis(enc.id, 'B50.9', primary: true);
    await w.clinic.close(enc.id);
    final vm = ClaimsViewModel(w.ops, clock: () => DateTime(2026, 10, 23));
    addTearDown(vm.dispose);
    final initial = vm.state;
    expect(initial.claims, isEmpty);
    await vm.load();
    expect(initial.claims, isEmpty);
    expect(vm.count(ClaimStatus.ready), 1);
    expect(() => vm.state.claims.clear(), throwsUnsupportedError);
    expect(() => vm.state.reasons.clear(), throwsUnsupportedError);
    vm.setFilter(ClaimStatus.rejected);
    expect(vm.visible, isEmpty);
    vm.setFilter(null);
    vm.select(vm.visible.single);
    expect(await vm.revalidate(), 'Claim is ready to submit');
    expect(await vm.export(), '1 claim(s) exported for 2026-10 and marked submitted');
    expect(vm.state.lastExport, contains('facility_code'));
    expect(vm.state.selected!.status, ClaimStatus.submitted);
    expect(await vm.outcome(ClaimStatus.rejected, code: 'R01'), 'Claim marked rejected');
    expect(vm.state.selected!.rejectionCode, 'R01');
    vm.clearSelection();
    expect(vm.state.selected, isNull);
    expect(vm.state.busy, isFalse);
  });
}
