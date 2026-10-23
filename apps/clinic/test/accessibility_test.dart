// WCAG checks on every role's main screens, light and dark, desktop and phone:
// text contrast (rendered pixels), 44 px tap targets, labelled controls.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/app/session.dart';
import 'package:nkwa_clinic/app/sign_in_view.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';
import 'package:nkwa_ui/testing.dart';

import 'support.dart';

void main() {
  setUpAll(loadRealFonts);

  const sizes = {'desk': Size(1366, 900), 'phone': Size(390, 844)};

  Future<void> check(WidgetTester tester, Widget Function() build) async {
    final handle = tester.ensureSemantics();
    for (final dark in [false, true]) {
      for (final MapEntry(key: name, value: size) in sizes.entries) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light;
        await tester.pumpWidget(ThemeModeScope(controller: ThemeModeController(), child: build()));
        await tester.pumpAndSettle();
        final where = '${dark ? 'dark' : 'light'} $name';
        await expectLater(tester, meetsGuideline(textContrastGuideline), reason: where);
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline), reason: where);
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline), reason: where);
        // Fresh tree per variant so state (scroll, selection) does not leak.
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }
    tester.view.reset();
    tester.platformDispatcher.clearPlatformBrightnessTestValue();
    handle.dispose();
  }

  testWidgets('sign-in', (tester) async {
    await check(
        tester,
        () => MaterialApp(
              theme: NkwaTheme.light(),
              darkTheme: NkwaTheme.dark(),
              home: StaffSignInView(session: StaffSession(fetchProfile: (_) async => const Err(AuthFailure())), devHint: true),
            ));
  });

  final screens = {
    'front desk': ('front-desk-1', (String enc, String adm) => '/front-desk'),
    'queue board': ('front-desk-1', (String enc, String adm) => '/queue'),
    'consult': ('doctor-1', (String enc, String adm) => '/consult/$enc'),
    'worklist': ('doctor-1', (String enc, String adm) => '/worklist'),
    'ward chart': ('nurse-1', (String enc, String adm) => '/ward/$adm'),
    'bed board': ('nurse-1', (String enc, String adm) => '/beds'),
    'laboratory': ('lab-1', (String enc, String adm) => '/lab'),
    'pharmacy': ('pharmacist-1', (String enc, String adm) => '/pharmacy'),
    'billing': ('billing-1', (String enc, String adm) => '/billing'),
    'claims': ('billing-1', (String enc, String adm) => '/claims'),
    'dashboard': ('admin-1', (String enc, String adm) => '/dashboard'),
    'privacy review': ('admin-1', (String enc, String adm) => '/privacy'),
  };

  for (final MapEntry(key: name, value: (user, path)) in screens.entries) {
    testWidgets('$name as $user', (tester) async {
      final (w, enc, adm) = await seeded();
      await check(tester, () => w.routed(user, path(enc, adm)));
    });
  }
}
