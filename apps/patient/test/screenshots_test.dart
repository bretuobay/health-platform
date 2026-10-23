// Visual review harness, not a regression test. Run:
//   NKWA_SCREENSHOTS=1 flutter test test/screenshots_test.dart --update-goldens
// PNGs land in test/screenshots/ (gitignored).
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_patient/data/demo_portal.dart';
import 'package:nkwa_patient/features/session_view_model.dart';
import 'package:nkwa_patient/main.dart';
import 'package:nkwa_ui/nkwa_ui.dart';
import 'package:nkwa_ui/testing.dart';

import 'support.dart';

final _enabled = Platform.environment['NKWA_SCREENSHOTS'] == '1';

void main() {
  setUpAll(loadRealFonts);

  Future<void> shot(WidgetTester tester, String name, Widget app, {bool dark = false, Finder? open}) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
    await tester.pumpWidget(RepaintBoundary(key: const ValueKey('shot'), child: ThemeModeScope(controller: ThemeModeController(), child: app)));
    await tester.pumpAndSettle();
    if (open != null) {
      await tester.tap(open);
      await tester.pumpAndSettle();
    }
    await expectLater(find.byKey(const ValueKey('shot')), matchesGoldenFile('screenshots/$name.png'));
  }

  testWidgets('patient app', (tester) async {
    await shot(tester, '01-sign-in', NkwaPatientApp(session: SessionViewModel(connect: (_) => DemoPortal()), demo: true));
    await shot(tester, '02-queue', NkwaPatientApp(session: await signedIn(child: true), demo: true));
    await shot(tester, '02-queue-dark', NkwaPatientApp(session: await signedIn(child: true), demo: true), dark: true);
    await shot(tester, '03-results', NkwaPatientApp(session: await signedIn(), demo: true), open: find.text('Results').last);
    await shot(tester, '04-medicines', NkwaPatientApp(session: await signedIn(child: true), demo: true), open: find.text('Medicines').last);
    await shot(tester, '05-bills', NkwaPatientApp(session: await signedIn(child: true), demo: true), open: find.text('Bills').last);
    await shot(tester, '05-bills-dark', NkwaPatientApp(session: await signedIn(child: true), demo: true),
        dark: true, open: find.text('Bills').last);
    await shot(tester, '06-privacy', NkwaPatientApp(session: await signedIn(), demo: true), open: find.byTooltip('Privacy'));
  }, skip: !_enabled);
}
