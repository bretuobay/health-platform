import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/features/dashboard/dashboard_view.dart';

import 'support.dart';

void main() {
  for (final size in [const Size(1366, 900), const Size(390, 844)]) {
    testWidgets('dashboard renders targets, charts and table view at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final w = World();
      await tester.pumpWidget(w.screen(const DashboardView()));
      await tester.pumpAndSettle();
      expect(find.text('Median OPD wait'), findsOneWidget);
      expect(find.text('Met'), findsWidgets);
      expect(find.text('Missed'), findsWidgets); // demo: denial rate and active staff miss their targets
      expect(find.text('No data yet'), findsOneWidget);
      expect(find.byType(DataTable), findsNothing);
      final card = find.ancestor(of: find.text('Billed per day'), matching: find.byType(Card));
      final toggle = find.descendant(of: card, matching: find.text('Table'));
      await tester.scrollUntilVisible(toggle, 200);
      await tester.ensureVisible(toggle);
      await tester.pumpAndSettle();
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(find.byType(DataTable), findsOneWidget);
      expect(find.text('Cash / MoMo'), findsWidgets); // column header doubles as the legend
    });
  }
}
