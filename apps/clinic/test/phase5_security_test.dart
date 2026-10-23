import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_clinic/app/idle_lock.dart';
import 'package:nkwa_clinic/data/demo_clinic.dart';
import 'package:nkwa_clinic/features/consult/consult_view.dart';
import 'package:nkwa_clinic/features/privacy/consent_switches.dart';
import 'package:nkwa_clinic/features/privacy/privacy_review_view.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import 'support.dart';

void main() {
  testWidgets('restricted record → emergency access with a real reason → record opens', (tester) async {
    tester.view.physicalSize = const Size(1366, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final w = World();
    final enc = (await w.clinic.open(patientId: '1') as Ok<Encounter>).value;
    final gated = _Gated(w.clinic);
    await tester.pumpWidget(w.scope(
      MaterialApp(theme: NkwaTheme.light(), home: Scaffold(body: ConsultView(encounterId: enc.id))),
    ).copyWith(encounters: gated, security: _GrantingSecurity(w.ops, gated)));
    await tester.pumpAndSettle();
    expect(find.text('Restricted record'), findsOneWidget);
    await tester.tap(find.text('Emergency access'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'need it');
    await tester.tap(find.text('Open record'));
    await tester.pumpAndSettle();
    expect(find.textContaining('at least 10 characters'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Brought in unconscious to ER, no relative present');
    await tester.tap(find.text('Open record'));
    await tester.pumpAndSettle();
    expect(find.text('Ama Serwaa Mensah'), findsOneWidget);
  });

  testWidgets('idle lock: locks after inactivity, sets a PIN, rejects a wrong one', (tester) async {
    final store = MemoryStore();
    await tester.pumpWidget(MaterialApp(
      theme: NkwaTheme.light(),
      home: IdleLock(store: store, userKey: 'nurse', timeout: const Duration(seconds: 1),
          child: const Scaffold(body: Text('Chart'))),
    ));
    await tester.pump(const Duration(milliseconds: 1200));
    expect(find.text('Set a PIN for this tablet'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '2468');
    await tester.tap(find.text('Unlock'));
    await tester.pump();
    expect(find.text('Set a PIN for this tablet'), findsNothing);
    await tester.pump(const Duration(milliseconds: 1200));
    expect(find.text('Locked for privacy'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '1111');
    await tester.tap(find.text('Unlock'));
    await tester.pump();
    expect(find.text('Wrong PIN'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '2468');
    await tester.tap(find.text('Unlock'));
    await tester.pump();
    expect(find.text('Locked for privacy'), findsNothing);
    expect((await store.read('nkwa.pin.nurse'))!.contains('2468'), isFalse, reason: 'PIN is stored hashed');
    await tester.pumpWidget(const SizedBox()); // dispose → cancel timer
  });

  testWidgets('privacy review and consent switches', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final w = World();
    await tester.pumpWidget(w.screen(const PrivacyReviewView()));
    await tester.pumpAndSettle();
    expect(find.textContaining('collapsed at the gate'), findsOneWidget);
    await tester.tap(find.text('Inappropriate'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Explain the finding'), findsOneWidget); // finding needs a note

    await tester.pumpWidget(w.screen(ConsentSwitches(repo: w.ops, patientId: '1')));
    await tester.pumpAndSettle();
    expect(find.text('Default (not yet asked)'), findsNWidgets(2));
    await tester.tap(find.byType(Switch).last);
    await tester.pumpAndSettle();
    final c = (await w.ops.consents('1') as Ok<List<ConsentState>>).value;
    expect(c.firstWhere((x) => x.purpose == ConsentPurpose.recordSharing).granted, isFalse);
  });
}

class _Gated implements EncounterRepository {
  _Gated(this.inner);
  final DemoClinic inner;
  bool granted = false;

  @override
  Future<Result<EncounterSummary>> summary(String id) async =>
      granted ? inner.summary(id) : const Err(BreakGlassRequired('1'));
  @override
  Future<Result<Encounter>> open({required String patientId, String? tokenId}) => inner.open(patientId: patientId, tokenId: tokenId);
  @override
  Future<Result<List<VitalsFlag>>> recordVitals(String e, Vitals v) => inner.recordVitals(e, v);
  @override
  Future<Result<void>> addNote(String e, Map<String, String> b) => inner.addNote(e, b);
  @override
  Future<Result<void>> addDiagnosis(String e, String c, {bool primary = false}) => inner.addDiagnosis(e, c, primary: primary);
  @override
  Future<Result<OrderOutcome>> placeOrder(String e, String i,
          {int quantity = 1, String? instructions, String? overrideReason, String? interactionOverride, String? frequency, int? durationDays}) =>
      inner.placeOrder(e, i, quantity: quantity, instructions: instructions, overrideReason: overrideReason,
          interactionOverride: interactionOverride, frequency: frequency, durationDays: durationDays);
  @override
  Future<Result<List<Diagnosis>>> searchIcd10(String q) => inner.searchIcd10(q);
  @override
  Future<Result<List<CatalogItem>>> catalog({OrderKind? kind, String q = ''}) => inner.catalog(kind: kind, q: q);
  @override
  Future<Result<void>> close(String e) => inner.close(e);
}

class _GrantingSecurity implements SecurityRepository {
  _GrantingSecurity(this.inner, this.gated);
  final DemoOps inner;
  final _Gated gated;

  @override
  Future<Result<DateTime>> breakGlass(String p, String r) async {
    gated.granted = true;
    return inner.breakGlass(p, r);
  }

  @override
  Future<Result<List<AccessGrant>>> pendingReviews() => inner.pendingReviews();
  @override
  Future<Result<void>> review(String id, {required bool appropriate, String? note}) => inner.review(id, appropriate: appropriate, note: note);
  @override
  Future<Result<List<ConsentState>>> consents(String id) => inner.consents(id);
  @override
  Future<Result<void>> setConsent(String id, ConsentPurpose p, bool g) => inner.setConsent(id, p, g);
  @override
  Future<Result<List<AccessEntry>>> accessLog(String id) => inner.accessLog(id);
}
