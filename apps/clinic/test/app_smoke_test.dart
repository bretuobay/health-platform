import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_core/nkwa_core.dart';

import 'support.dart';

const doctor = StaffProfile('Dr. Kwame Mensah', 'doctor', 'Asafo Hospital', {
  'patient:read', 'queue:manage', 'encounter:read', 'encounter:write', 'lab:read', 'lab:verify',
});

void main() {
  for (final size in [const Size(1280, 800), const Size(390, 844)]) {
    testWidgets('app boots and renders the shell at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(World().app(StaffProfile.demo));
      await tester.pumpAndSettle();
      expect(find.text('Hospital dashboard'), findsOneWidget); // demo admin lands on the first permitted module
    });
  }

  testWidgets('a doctor sees only clinical modules and lands on Consult', (tester) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(World().app(doctor));
    await tester.pumpAndSettle();
    expect(find.text('My consultations'), findsOneWidget); // landed on Consult
    for (final hidden in ['Front desk', 'Billing', 'Pharmacy', 'NHIS claims', 'Laboratory']) {
      expect(find.text(hidden), findsNothing, reason: '$hidden must be hidden from doctors');
    }
    expect(find.text('KM'), findsOneWidget); // initials, title skipped
  });
}
