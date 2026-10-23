// Visual review harness, not a regression test. Run:
//   NKWA_SCREENSHOTS=1 flutter test test/screenshots_test.dart --update-goldens
// PNGs land in test/screenshots/ (gitignored).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/app/session.dart';
import 'package:nkwa_clinic/app/sign_in_view.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';
import 'package:nkwa_ui/testing.dart';

import 'support.dart';

final _enabled = Platform.environment['NKWA_SCREENSHOTS'] == '1';

void main() {
  setUpAll(loadRealFonts);

  Future<void> shot(WidgetTester tester, String name, Size size, Widget app, {bool dark = false, Future<void> Function()? then}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await tester.pumpWidget(RepaintBoundary(key: const ValueKey('shot'), child: ThemeModeScope(controller: ThemeModeController(), child: app)));
    await tester.pumpAndSettle();
    if (then != null) {
      await then();
      await tester.pumpAndSettle();
    }
    await expectLater(find.byKey(const ValueKey('shot')), matchesGoldenFile('screenshots/$name.png'));
  }

  const desk = Size(1366, 900), phone = Size(390, 844);

  testWidgets('sign-in', (tester) async {
    for (final (size, n) in [(desk, 'desk'), (phone, 'phone')]) {
      final s = StaffSession(fetchProfile: (_) async => const Err(AuthFailure()));
      await shot(tester, '01-sign-in-$n', size,
          MaterialApp(theme: NkwaTheme.light(), darkTheme: NkwaTheme.dark(), debugShowCheckedModeBanner: false,
              home: StaffSignInView(session: s, devHint: true)));
    }
  }, skip: !_enabled);

  testWidgets('front desk search', (tester) async {
    final (w, _, _) = await seeded();
    await shot(tester, '02-front-desk', desk, w.routed('front-desk-1', '/front-desk'), then: () async {
      await tester.enterText(find.byType(TextField).first, 'a');
      await tester.enterText(find.byType(TextField).first, 'ama');
      await tester.pump(const Duration(milliseconds: 400));
    });
  }, skip: !_enabled);

  testWidgets('consult', (tester) async {
    final (w, enc, _) = await seeded();
    await shot(tester, '03-consult-desk', desk, w.routed('doctor-1', '/consult/$enc'));
    await shot(tester, '03-consult-phone', phone, w.routed('doctor-1', '/consult/$enc'));
    await shot(tester, '03-consult-desk-dark', desk, w.routed('doctor-1', '/consult/$enc'), dark: true);
  }, skip: !_enabled);

  testWidgets('dashboard', (tester) async {
    final (w, _, _) = await seeded();
    await shot(tester, '04-dashboard', desk, w.routed('admin-1', '/dashboard'));
    await shot(tester, '04-dashboard-dark', desk, w.routed('admin-1', '/dashboard'), dark: true);
    await shot(tester, '04-dashboard-phone', phone, w.routed('admin-1', '/dashboard'));
  }, skip: !_enabled);

  testWidgets('wards', (tester) async {
    final (w, _, adm) = await seeded();
    await shot(tester, '05-bed-board', desk, w.routed('nurse-1', '/beds'));
    await shot(tester, '06-ward-chart', desk, w.routed('nurse-1', '/ward/$adm'));
    await shot(tester, '06-ward-chart-phone', phone, w.routed('nurse-1', '/ward/$adm'));
  }, skip: !_enabled);

  testWidgets('operations', (tester) async {
    final (w, _, _) = await seeded();
    await shot(tester, '07-billing', desk, w.routed('billing-1', '/billing'), then: () async {
      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ama Serwaa Mensah').first);
    });
    await shot(tester, '08-lab', desk, w.routed('lab-1', '/lab'), then: () async {
      await tester.tap(find.text('Full blood count').first);
    });
    await shot(tester, '09-pharmacy', desk, w.routed('pharmacist-1', '/pharmacy'));
    await shot(tester, '10-queue-board', desk, w.routed('front-desk-1', '/queue'));
    await shot(tester, '11-privacy', desk, w.routed('admin-1', '/privacy'));
    await shot(tester, '12-claims', desk, w.routed('billing-1', '/claims'));
    await shot(tester, '13-account-menu', desk, w.routed('doctor-1', '/worklist'), then: () async {
      await tester.tap(find.byTooltip('Account: Dr. Kwame Mensah'));
    });
  }, skip: !_enabled);
}
