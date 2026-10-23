import 'package:flutter/material.dart';
import 'package:nkwa_clinic/app/app_scope.dart';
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
}
