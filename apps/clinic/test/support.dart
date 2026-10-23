import 'package:flutter/material.dart';
import 'package:nkwa_clinic/app/app_scope.dart';
import 'package:nkwa_clinic/app/session.dart';
import 'package:nkwa_clinic/data/demo_clinic.dart';
import 'package:nkwa_clinic/data/demo_repositories.dart';
import 'package:nkwa_clinic/main.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

/// One demo world per test: patients, clinic (encounters + billing) and ops.
class World {
  World() : patients = DemoPatientRepository() {
    clinic = DemoClinic(patients);
    ops = DemoOps(clinic);
  }
  final DemoPatientRepository patients;
  late final DemoClinic clinic;
  late final DemoOps ops;

  AppScope scope(Widget child, {StaffProfile profile = StaffProfile.demo}) => AppScope(
        patients: patients,
        queue: DemoQueueRepository(),
        encounters: clinic,
        billing: clinic,
        lab: ops,
        pharmacy: ops,
        claims: ops,
        ipd: ops,
        reports: ops,
        security: ops,
        profile: profile,
        facilityName: profile.facility,
        demo: true,
        child: child,
      );

  /// A single screen inside a themed MaterialApp.
  Widget screen(Widget child) => scope(MaterialApp(theme: NkwaTheme.light(), home: Scaffold(body: child)));

  /// The whole app with routing, as a given role.
  Widget app(StaffProfile profile) => scope(NkwaClinicApp(router: buildRouter(profile)), profile: profile);

  /// The whole app as a demo user (docs/dev-logins.md), opened at [path].
  Widget routed(String user, String path) {
    final profile = demoProfiles[user]!;
    final router = buildRouter(profile)..go(path);
    return scope(NkwaClinicApp(router: router), profile: profile).signOutWith(() {});
  }
}

/// A demo world with a realistic morning: a consult in progress, an admission, a lab order.
Future<(World, String enc, String admission)> seeded() async {
  final w = World();
  final enc = (await w.clinic.open(patientId: '1', tokenId: 't2') as Ok<Encounter>).value;
  await w.clinic.recordVitals(enc.id, const Vitals(systolic: 148, diastolic: 94, pulse: 96, tempC: 38.4, spo2: 97, weightKg: 64));
  await w.clinic.addNote(enc.id, {
    'subjective': 'Fever and headache for 3 days, chills at night, reduced appetite.',
    'objective': 'Febrile, mild pallor, no neck stiffness, abdomen soft.',
    'assessment': 'Suspected uncomplicated malaria; anaemia to exclude.',
    'plan': 'Malaria RDT, FBC; artemether-lumefantrine if positive.',
  });
  await w.clinic.addDiagnosis(enc.id, 'B50.9', primary: true);
  final items = (await w.clinic.catalog() as Ok<List<CatalogItem>>).value;
  String id(String c) => items.firstWhere((i) => i.code == c).id;
  await w.clinic.placeOrder(enc.id, id('LAB-MRDT'));
  await w.clinic.placeOrder(enc.id, id('LAB-FBC'));
  await w.clinic.placeOrder(enc.id, id('DRG-AL'), quantity: 24, instructions: '4 tabs bd x 3 days');
  final board = (await w.ops.board() as Ok<BedBoard>).value;
  final bed = board.wards.firstWhere((x) => x.name == 'Female Medical').beds.firstWhere((b) => b.status == BedStatus.available);
  final (adm, ipdEnc) = (await w.ops.admit(patientId: '2', bedId: bed.id, reason: 'Severe malaria, vomiting') as Ok<(String, String)>).value;
  await w.clinic.placeOrder(ipdEnc, id('DRG-AL'), quantity: 24, frequency: 'tds', durationDays: 3, instructions: '4 tabs');
  await w.clinic.placeOrder(ipdEnc, id('DRG-PCM'), quantity: 16, frequency: 'qds', durationDays: 2, instructions: '1 g');
  return (w, enc.id, adm);
}
