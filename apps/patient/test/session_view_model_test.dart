import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_patient/data/demo_portal.dart';
import 'package:nkwa_patient/features/session_view_model.dart';

void main() {
  test('sign-in transitions, family selection and sign-out use immutable state', () async {
    var connections = 0;
    final vm = SessionViewModel(connect: (_) { connections++; return DemoPortal(); });
    addTearDown(vm.dispose);
    final initial = vm.state;
    expect(connections, 0);
    vm.submitPhone('123');
    expect(vm.state.failure, isA<ValidationFailure>());
    vm.submitPhone('0244123456');
    expect(initial.step, SignInStep.phone);
    expect(vm.state.step, SignInStep.code);
    await vm.submitCode('12');
    expect(connections, 0);
    expect(vm.state.failure, isNotNull);
    await vm.submitCode('123456');
    expect(connections, 1);
    expect(vm.state.step, SignInStep.signedIn);
    expect(vm.state.busy, isFalse);
    expect(vm.state.failure, isNull);
    expect(() => vm.state.profiles.clear(), throwsUnsupportedError);
    final signedIn = vm.state;
    vm.select(vm.state.profiles.last);
    expect(signedIn.current!.id, isNot(vm.state.current!.id));
    vm.signOut();
    expect(vm.state.step, SignInStep.phone);
    expect(vm.state.profiles, isEmpty);
    expect(vm.state.current, isNull);
    expect(vm.state.portal, isNull);
    expect(signedIn.profiles, hasLength(2));
  });
}
