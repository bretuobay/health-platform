import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/features/privacy/privacy_review_view_model.dart';
import 'package:nkwa_core/nkwa_core.dart';

import 'support.dart';

void main() {
  test('privacy review loads explicitly and publishes immutable snapshots', () async {
    final vm = PrivacyReviewViewModel(World().ops);
    addTearDown(vm.dispose);
    final initial = vm.state;
    expect(initial.loaded, isFalse);
    expect(initial.grants, isEmpty);
    await vm.load();
    expect(initial.loaded, isFalse);
    expect(vm.state.loaded, isTrue);
    expect(() => vm.state.grants.clear(), throwsUnsupportedError);
    final grant = vm.state.grants.first;
    expect(await vm.review(grant, appropriate: false), isFalse);
    expect(vm.state.failure, isA<ValidationFailure>());
    expect(await vm.review(grant, appropriate: false, note: 'Reviewed finding'), isTrue);
    expect(vm.state.failure, isNull);
  });
}
