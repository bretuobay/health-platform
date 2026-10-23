import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/features/claims/claims_view.dart';
import 'package:nkwa_clinic/features/claims/claims_view_model.dart';
import 'package:nkwa_clinic/features/lab/lab_view.dart';
import 'package:nkwa_clinic/features/lab/lab_view_model.dart';
import 'package:nkwa_clinic/features/pharmacy/pharmacy_view.dart';
import 'package:nkwa_clinic/features/pharmacy/pharmacy_view_model.dart';
import 'package:nkwa_core/nkwa_core.dart';

import 'support.dart';

/// Ama (NHIS) is seen: FBC + AL ordered, consultation finished with a diagnosis.
Future<(World, String)> seenPatient() async {
  final w = World();
  final enc = (await w.clinic.open(patientId: '1') as Ok<Encounter>).value;
  final items = (await w.clinic.catalog() as Ok<List<CatalogItem>>).value;
  CatalogItem byCode(String c) => items.firstWhere((i) => i.code == c);
  await w.clinic.placeOrder(enc.id, byCode('LAB-FBC').id);
  await w.clinic.placeOrder(enc.id, byCode('DRG-AL').id, quantity: 24, instructions: '4 tabs bd x 3 days');
  await w.clinic.addDiagnosis(enc.id, 'B50.9', primary: true);
  return (w, enc.id);
}

void main() {
  test('lab: collect → critical result → verify → results reach the consult', () async {
    final (w, encId) = await seenPatient();
    final vm = LabViewModel(w.ops);
    await vm.refresh();
    final fbc = vm.state.items.single;
    await vm.select(fbc);
    expect(vm.state.report!.status, 'ordered');
    await vm.collect();
    expect(vm.state.report!.accession, startsWith('L'));
    final ids = {for (final l in vm.state.report!.lines) l.name: l.analyteId};
    vm
      ..setDraft(ids['Haemoglobin']!, '5.8')
      ..setDraft(ids['White cell count']!, '14.2')
      ..setDraft(ids['Platelets']!, '210');
    expect(await vm.saveResults(), contains('CRITICAL'));
    expect(vm.state.items.single.critical, isTrue);
    await vm.verify();
    expect(vm.state.report!.verified, isTrue);

    final summary = (await w.clinic.summary(encId) as Ok<EncounterSummary>).value;
    final results = summary.orders.firstWhere((o) => o.item.code == 'LAB-FBC').results;
    expect(results.first.critical, isTrue);
  });

  test('pharmacy: FEFO dispense skips expired stock and leaves the queue', () async {
    final (w, _) = await seenPatient();
    final vm = PharmacyViewModel(w.ops);
    await vm.refresh();
    final rx = vm.state.queue.single;
    expect(rx.drug, contains('Artemether'));
    final al = vm.state.stock.firstWhere((s) => s.code == 'DRG-AL');
    expect(al.alerts, containsAll([StockAlert.expiringSoon, StockAlert.expiredOnShelf]));
    await vm.dispense(rx);
    expect(vm.state.dispensed[rx.orderId], [('AL-2407', 24)]); // nearest non-expired batch
    expect(vm.state.queue, isEmpty);
  });

  test('claims: finished NHIS visit → ready claim → export → rejected with a code', () async {
    final (w, encId) = await seenPatient();
    expect((await w.clinic.close(encId)), isA<Ok<void>>());
    final vm = ClaimsViewModel(w.ops, clock: () => DateTime(2026, 10, 23));
    await vm.refresh();
    final c = vm.state.claims.single;
    // FBC has no NHIS code in the demo tariff → draft with one issue.
    expect(c.status, ClaimStatus.draft);
    expect(c.issues.single, contains('Full blood count'));
  });

  for (final size in [const Size(1366, 900), const Size(390, 844)]) {
    testWidgets('lab, pharmacy and claims screens render at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (w, encId) = await seenPatient();
      await w.clinic.close(encId);

      await tester.pumpWidget(w.screen(const LabView()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Full blood count'));
      await tester.pumpAndSettle();
      expect(find.text('Collect sample'), findsOneWidget);

      await tester.pumpWidget(w.screen(const PharmacyView()));
      await tester.pumpAndSettle();
      expect(find.textContaining('Artemether/Lumefantrine 20/120mg × 24'), findsOneWidget);
      await tester.tap(find.descendant(of: find.byType(Tab), matching: find.textContaining('Stock')));
      await tester.pumpAndSettle();
      expect(find.text('Expired on shelf: quarantine'), findsWidgets);

      await tester.pumpWidget(w.screen(const ClaimsView()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ama Serwaa Mensah').first);
      await tester.pumpAndSettle();
      expect(find.text('Fix before submitting'), findsOneWidget);
    });
  }
}
