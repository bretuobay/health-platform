import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/features/beds/bed_board_view.dart';
import 'package:nkwa_clinic/features/consult/consult_view_model.dart';
import 'package:nkwa_clinic/features/ward/chart_view.dart';
import 'package:nkwa_clinic/features/ward/ward_round_view.dart';
import 'package:nkwa_clinic/features/ward/ward_view_models.dart';
import 'package:nkwa_core/nkwa_core.dart';

import 'support.dart';

/// Ama (NHIS) seen in OPD, diagnosed, admitted from the consult screen.
Future<(World, String admissionId, String ipdEncounterId)> admitted() async {
  final w = World();
  final opd = (await w.clinic.open(patientId: '1') as Ok<Encounter>).value;
  await w.clinic.addDiagnosis(opd.id, 'B50.9', primary: true);
  final vm = ConsultViewModel(opd.id, w.clinic, w.patients, ipd: w.ops);
  await vm.load();
  final beds = await vm.freeBeds();
  final admissionId = await vm.admit(beds.first.$2.id, 'Severe malaria');
  final chart = (await w.ops.chart(admissionId!) as Ok<Chart>).value;
  return (w, admissionId, chart.encounterId);
}

void main() {
  test('admit from consult: bed occupied, OPD visit closed, IPD record opened', () async {
    final (w, admissionId, ipdEnc) = await admitted();
    final board = (await w.ops.board() as Ok<BedBoard>).value;
    final bed = board.wards.expand((x) => x.beds).firstWhere((b) => b.occupant?.admissionId == admissionId);
    expect(bed.status, BedStatus.occupied);
    expect(bed.occupant!.patientName, 'Ama Serwaa Mensah');
    final sum = (await w.clinic.summary(ipdEnc) as Ok<EncounterSummary>).value;
    expect(sum.encounter.inpatient, isTrue);
    // A second admission of the same patient is refused.
    final again = await w.ops.admit(patientId: '1', bedId: board.wards.first.beds.last.id, reason: 'x');
    expect(again, isA<Err<(String, String)>>());
  });

  test('inpatient prescribing needs a frequency and feeds the MAR', () async {
    final (w, admissionId, ipdEnc) = await admitted();
    final items = (await w.clinic.catalog(kind: OrderKind.drug) as Ok<List<CatalogItem>>).value;
    final al = items.firstWhere((i) => i.code == 'DRG-AL');
    final consult = ConsultViewModel(ipdEnc, w.clinic, w.patients, ipd: w.ops);
    await consult.load();
    expect(consult.inpatient, isTrue);
    await consult.order(al, quantity: 24); // no frequency
    expect(consult.state.failure?.message, contains('frequency'));
    await consult.order(al, quantity: 24, frequency: 'tds', durationDays: 3, instructions: '4 tabs');

    final chart = ChartViewModel(admissionId, w.ops);
    await chart.refresh();
    expect(chart.state.chart!.doses, isNotEmpty);
    final first = chart.state.chart!.doses.first;
    expect((await chart.record(first, DoseStatus.held)).ok, isFalse, reason: 'hold needs a reason');
    expect((await chart.record(first, DoseStatus.given)).ok, isTrue);
    expect(chart.state.chart!.doses.first.status, DoseStatus.given);
  });

  test('discharge checklist gates completion; bed goes to cleaning', () async {
    final (w, admissionId, ipdEnc) = await admitted();
    await w.clinic.addDiagnosis(ipdEnc, 'B50.9', primary: true);
    final vm = ChartViewModel(admissionId, w.ops);
    await vm.refresh();
    expect((await vm.startDischarge()).ok, isTrue);
    expect(vm.state.discharge!.started, isTrue);
    expect(vm.state.discharge!.summary['reason'], 'Severe malaria');
    expect(vm.state.discharge!.missing, ['Discharge summary signed by the doctor', 'Take-home medicines handed over']);
    expect((await vm.sign({...vm.state.discharge!.summary, 'dischargeMedication': 'Complete AL course'})).ok, isTrue);
    await vm.takeHome();
    expect(vm.state.discharge!.billSettled, isTrue, reason: 'NHIS covers the general ward nights');
    final outcome = await vm.complete();
    expect(outcome.ok, isTrue);
    expect(outcome.message, contains('within the 90-minute target'));
    final board = (await w.ops.board() as Ok<BedBoard>).value;
    expect(board.count(BedStatus.cleaning), 2); // the seeded one + this bed
  });

  for (final size in [const Size(1366, 900), const Size(390, 844)]) {
    testWidgets('bed board, ward round and chart render at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final (w, admissionId, _) = await admitted();

      await tester.pumpWidget(w.screen(const BedBoardView()));
      await tester.pumpAndSettle();
      expect(find.text('Bed board'), findsOneWidget);
      expect(find.text('Ama Serwaa Mensah'), findsOneWidget);

      await tester.pumpWidget(w.screen(const WardRoundView()));
      await tester.pumpAndSettle();
      expect(find.textContaining('Severe malaria'), findsOneWidget);

      await tester.pumpWidget(w.screen(ChartView(admissionId: admissionId)));
      await tester.pumpAndSettle();
      expect(find.text('Medication rounds (MAR)'), findsOneWidget);
      expect(find.text('Start discharge'), findsOneWidget);
    });
  }
}
