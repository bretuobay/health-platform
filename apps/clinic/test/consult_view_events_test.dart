import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/features/consult/consult_view.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/testing.dart';

import 'support.dart';

void main() {
  setUpAll(loadRealFonts);
  testWidgets('a prescription opens one safety dialog and returns a cancellation message', (tester) async {
    tester.view.physicalSize = const Size(1366, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final w = World();
    final enc = (await w.clinic.open(patientId: '1') as Ok<Encounter>).value;
    await tester.pumpWidget(w.screen(ConsultView(encounterId: enc.id)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Drugs'));
    await tester.tap(find.text('Drugs'));
    await tester.pumpAndSettle();
    // Choose the amoxicillin row, whose ingredient matches Ama's allergy.
    final row = find.ancestor(of: find.text('Amoxicillin 500mg'), matching: find.byType(ListTile));
    await tester.ensureVisible(row);
    await tester.tap(find.descendant(of: row, matching: find.text('Prescribe')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Prescribe'));
    await tester.pumpAndSettle();
    expect(find.text('Allergy alert'), findsOneWidget);
    await tester.tap(find.text('Cancel order'));
    await tester.pumpAndSettle();
    expect(find.text('Allergy alert'), findsNothing);
    expect(find.text('Order cancelled'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Allergy alert'), findsNothing);
  });
}
