import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/app/app_scope.dart';
import 'package:nkwa_clinic/data/demo_clinic.dart';
import 'package:nkwa_clinic/data/demo_repositories.dart';
import 'package:nkwa_clinic/main.dart';

final _patients = DemoPatientRepository();
final _clinic = DemoClinic(_patients);

Widget app() => AppScope(
      patients: _patients,
      queue: DemoQueueRepository(),
      encounters: _clinic,
      billing: _clinic,
      facilityName: 'Test Hospital',
      demo: true,
      child: const NkwaClinicApp(),
    );

void main() {
  for (final size in [const Size(1280, 800), const Size(390, 844)]) {
    testWidgets('app boots and renders the shell at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(find.text('Who is the patient?'), findsOneWidget);
    });
  }
}
