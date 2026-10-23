import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/app/session.dart';
import 'package:nkwa_clinic/main.dart';
import 'package:nkwa_core/nkwa_core.dart';

import 'support.dart';

void main() {
  testWidgets('sign in with two factors → role shell → sign out → sign in as someone else', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final w = World();
    final session = StaffSession(fetchProfile: (t) async => switch (demoProfiles[t.replaceFirst('dev:', '')]) {
          final p? => Ok(p),
          null => const Err(AuthFailure()),
        });
    await tester.pumpWidget(ClinicRoot(
      session: session,
      demo: true,
      signedIn: (p) => w.scope(NkwaClinicApp(router: buildRouter(p)), profile: p).copyWith().signOutWith(session.signOut),
    ));

    Future<void> signIn(String user) async {
      await tester.enterText(find.widgetWithText(TextField, 'Username'), user);
      await tester.enterText(find.widgetWithText(TextField, 'Password'), 'secret');
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Two-factor check'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '123');
      await tester.tap(find.text('Verify'));
      await tester.pumpAndSettle();
      expect(find.textContaining('6-digit code'), findsWidgets); // too short
      await tester.enterText(find.byType(TextField), '482913');
      await tester.tap(find.text('Verify'));
      await tester.pumpAndSettle();
    }

    expect(find.text('Staff sign in'), findsOneWidget);
    await signIn('doctor-1');
    expect(find.text('My consultations'), findsOneWidget);
    expect(find.text('Billing'), findsNothing);

    await tester.tap(find.text('KM'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(find.text('Staff sign in'), findsOneWidget);

    await signIn('billing-1');
    expect(find.text('Billing'), findsWidgets);
    expect(find.text('Consult'), findsNothing);

    await tester.tap(find.text('AB'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Username'), 'nobody');
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'x');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '111111');
    await tester.tap(find.text('Verify'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Unknown username'), findsOneWidget);
  });
}
