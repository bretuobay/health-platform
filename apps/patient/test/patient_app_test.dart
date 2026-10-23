import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_patient/data/demo_portal.dart';
import 'package:nkwa_patient/features/home_view_model.dart';
import 'package:nkwa_patient/main.dart';
import 'package:nkwa_patient/features/session_view_model.dart';

void main() {
  test('sign-in validates phone and code, then loads family profiles', () async {
    final s = SessionViewModel(connect: (_) => DemoPortal());
    s.submitPhone('12345');
    expect(s.state.failure, isNotNull);
    s.submitPhone('0244 123 456');
    expect(s.state.step, SignInStep.code);
    expect(s.state.phone, '+233244123456');
    await s.submitCode('12');
    expect(s.state.step, SignInStep.code);
    await s.submitCode('123456');
    expect(s.state.step, SignInStep.signedIn);
    expect(s.state.profiles.length, 2);
  });

  test('queue updates while polling; bill paid via MoMo', () async {
    final portal = DemoPortal();
    final child = (await portal.profiles() as Ok<List<Profile>>).value[1];
    final vm = HomeViewModel(portal, child, pollEvery: const Duration(hours: 1));
    await vm.refresh();
    final before = vm.state.queue!.position!;
    await vm.refresh();
    expect(vm.state.queue!.position!, lessThan(before));
    expect(vm.owed.value, 12000);
    final message = await vm.pay(vm.state.bills.single, '0201234567');
    expect(vm.owed.value, 0);
    expect(message, contains('Paid'));
    vm.dispose();
  });

  for (final size in [const Size(390, 844), const Size(1024, 768)]) {
    testWidgets('sign in → tabs render at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final s = SessionViewModel(connect: (_) => DemoPortal());
      await tester.pumpWidget(NkwaPatientApp(session: s, demo: true));
      await tester.enterText(find.byType(TextField), '0244123456');
      await tester.tap(find.text('Send code'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '123456');
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      expect(find.text('Not in a queue today'), findsOneWidget); // Ama: no token
      for (final tab in ['Results', 'Medicines', 'Bills']) {
        await tester.tap(find.text(tab).last);
        await tester.pumpAndSettle();
      }
      expect(find.text('Nothing to pay'), findsOneWidget); // NHIS covered Ama's visit
      // Switch to the child: she has a token and a bill.
      await tester.tap(find.text('Ama'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Akosua').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('with MoMo'), findsOneWidget);
      await tester.tap(find.byTooltip('Privacy'));
      await tester.pumpAndSettle();
      expect(find.textContaining(RegExp('who looked at your record', caseSensitive: false)), findsOneWidget); // eyebrow: shown in caps
      expect(find.text('Viewed your visit record'), findsOneWidget);
      await tester.tap(find.byType(Switch).last); // withdraw record sharing
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(find.byType(Switch).last).value, isFalse);
    });
  }
}
