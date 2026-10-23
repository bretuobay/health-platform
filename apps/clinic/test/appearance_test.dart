import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/app/session.dart';
import 'package:nkwa_clinic/main.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import 'support.dart';

void main() {
  testWidgets('account menu → Dark: app repaints, choice is saved and survives sign-out', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final saved = <String, String>{};
    final mode = await ThemeModeController.restore(read: (k) async => saved[k], write: (k, v) async => saved[k] = v);
    final w = World();
    final session = StaffSession(fetchProfile: (t) async => Ok(demoProfiles[t.replaceFirst('dev:', '')]!));
    await tester.pumpWidget(ThemeModeScope(
      controller: mode,
      child: ClinicRoot(
        session: session,
        demo: true,
        signedIn: (p) => w.scope(NkwaClinicApp(router: buildRouter(p)), profile: p).signOutWith(session.signOut),
      ),
    ));
    session.submitCredentials('doctor-1', 'dev');
    await session.submitCode('123456');
    await tester.pumpAndSettle();
    Brightness brightness() => Theme.of(tester.element(find.text('Nkwa Health').first)).brightness;
    expect(brightness(), Brightness.light); // test platform is light; default follows it

    await tester.tap(find.byTooltip('Account: Dr. Kwame Mensah'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(brightness(), Brightness.dark);
    expect(saved[ThemeModeController.storageKey], 'dark');

    session.signOut();
    await tester.pumpAndSettle();
    expect(Theme.of(tester.element(find.text('Staff sign in'))).brightness, Brightness.dark);
  });
}
