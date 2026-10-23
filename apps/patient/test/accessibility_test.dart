// WCAG checks on the patient app, light and dark, phone and tablet:
// text contrast (rendered pixels), 44 px tap targets, labelled controls.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_patient/data/demo_portal.dart';
import 'package:nkwa_patient/features/session_view_model.dart';
import 'package:nkwa_patient/main.dart';
import 'package:nkwa_ui/nkwa_ui.dart';
import 'package:nkwa_ui/testing.dart';

import 'support.dart';

void main() {
  setUpAll(loadRealFonts);

  const sizes = {'phone': Size(390, 844), 'tablet': Size(1024, 768)};

  /// Pumps [app] in every variant, runs [open] to reach the screen, then checks it.
  Future<void> check(WidgetTester tester, Future<Widget> Function() app, {Finder? open}) async {
    final handle = tester.ensureSemantics();
    for (final dark in [false, true]) {
      for (final MapEntry(key: name, value: size) in sizes.entries) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        tester.platformDispatcher.platformBrightnessTestValue = dark ? Brightness.dark : Brightness.light;
        await tester.pumpWidget(ThemeModeScope(controller: ThemeModeController(), child: await app()));
        await tester.pumpAndSettle();
        if (open != null) {
          await tester.tap(open);
          await tester.pumpAndSettle();
        }
        final where = '${dark ? 'dark' : 'light'} $name';
        await expectLater(tester, meetsGuideline(textContrastGuideline), reason: where);
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline), reason: where);
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline), reason: where);
        await tester.pumpWidget(const SizedBox.shrink());
      }
    }
    tester.view.reset();
    tester.platformDispatcher.clearPlatformBrightnessTestValue();
    handle.dispose();
  }

  testWidgets('sign-in', (tester) async {
    await check(tester, () async => NkwaPatientApp(session: SessionViewModel(connect: (_) => DemoPortal()), demo: true));
  });

  for (final tab in ['Queue', 'Results', 'Medicines', 'Bills']) {
    testWidgets('$tab tab (child with a live token)', (tester) async {
      await check(tester, () async => NkwaPatientApp(session: await signedIn(child: true), demo: true), open: find.text(tab).last);
    });
  }

  testWidgets('privacy', (tester) async {
    await check(tester, () async => NkwaPatientApp(session: await signedIn(), demo: true), open: find.byTooltip('Privacy'));
  });
}
