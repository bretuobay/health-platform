import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/app/app_scope.dart';
import 'package:nkwa_clinic/data/demo_clinic.dart';
import 'package:nkwa_clinic/data/demo_repositories.dart';
import 'package:nkwa_clinic/features/billing/billing_view.dart';
import 'package:nkwa_clinic/features/consult/consult_view.dart';
import 'package:nkwa_clinic/features/consult/consult_view_model.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

void main() {
  test('consult → orders → bill: NHIS split, allergy block, payment', () async {
    final patients = DemoPatientRepository();
    final clinic = DemoClinic(patients);
    // Patient 1 (Ama) has NHIS and an amoxicillin allergy.
    final enc = (await clinic.open(patientId: '1', tokenId: 't9') as Ok<Encounter>).value;
    final vm = ConsultViewModel(enc.id, clinic, patients);
    await vm.load();
    expect(vm.summary!.allergies, ['amoxicillin']);

    expect(await vm.saveVitals(const Vitals(systolic: 185, diastolic: 110, tempC: 38.6)), isTrue);
    expect(vm.lastFlags.map((f) => f.level), [FlagLevel.critical, FlagLevel.warning]);

    final items = (await clinic.catalog() as Ok<List<CatalogItem>>).value;
    CatalogItem byCode(String c) => items.firstWhere((i) => i.code == c);
    await vm.order(byCode('LAB-WIDAL'));
    await vm.order(byCode('DRG-AMX'), quantity: 15);
    expect(vm.pendingAllergy?.item.code, 'DRG-AMX');
    vm.cancelAllergy();

    expect(vm.canFinish, isFalse, reason: 'no diagnosis yet');
    await vm.addDiagnosis(const Diagnosis('A01.0', 'Typhoid fever'));
    expect(vm.canFinish, isTrue);
    expect(await vm.finish(), isTrue);
    expect(vm.summary!.encounter.isOpen, isFalse);

    final bill = (await clinic.bill(enc.id) as Ok<Bill>).value;
    expect(bill.charges.map((c) => c.description), ['GP consultation', 'Widal test']);
    expect(bill.nhisTotal.value, 4500); // consultation via NHIS
    expect(bill.patientTotal.value, 4000); // Widal not covered → cash
    final paid = await clinic.pay(enc.id, const Pesewas(4000), PaymentMethod.momo, phone: '+233244123456', network: 'mtn');
    expect(paid, isA<Ok<(PaymentRecord, String)>>());
    expect((await clinic.bill(enc.id) as Ok<Bill>).value.balance.value, 0);
  });

  for (final size in [const Size(1366, 900), const Size(390, 844)]) {
    testWidgets('consult and billing screens render at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final patients = DemoPatientRepository();
      final clinic = DemoClinic(patients);
      final enc = (await clinic.open(patientId: '1') as Ok<Encounter>).value;
      Widget host(Widget child) => AppScope(
            patients: patients,
            queue: DemoQueueRepository(),
            encounters: clinic,
            billing: clinic,
            facilityName: 'Test',
            demo: true,
            child: MaterialApp(theme: NkwaTheme.light(), home: Scaffold(body: child)),
          );

      await tester.pumpWidget(host(ConsultView(encounterId: enc.id)));
      await tester.pumpAndSettle();
      expect(find.text('Ama Serwaa Mensah'), findsOneWidget);
      expect(find.textContaining('Allergies: amoxicillin'), findsOneWidget);
      expect(find.text('Clinical note (SOAP)'), findsOneWidget);

      await tester.pumpWidget(host(const BillingView()));
      await tester.pumpAndSettle();
      expect(find.text('No outstanding bills'), findsOneWidget); // fully NHIS-covered: nothing for the cashier
      await tester.tap(find.byType(Switch)); // show paid
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ama Serwaa Mensah').first);
      await tester.pumpAndSettle();
      expect(find.text('Covered by NHIS (claimed)'), findsOneWidget);
      expect(find.text('Take payment'), findsNothing); // NHIS covers the consult: nothing to pay
    });
  }
}
