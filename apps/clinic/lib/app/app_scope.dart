import 'package:flutter/widgets.dart';
import 'package:nkwa_core/nkwa_core.dart';

/// Composition root handed down the tree. Deliberately tiny: repositories
/// only. ViewModels are created per screen and own their own lifecycle.
class AppScope extends InheritedWidget {
  const AppScope({
    super.key,
    required this.patients,
    required this.queue,
    required this.encounters,
    required this.billing,
    required this.lab,
    required this.pharmacy,
    required this.claims,
    required this.ipd,
    required this.reports,
    required this.security,
    required this.profile,
    this.outbox,
    this.signOut,
    required this.facilityName,
    required this.demo,
    required super.child,
  });

  final PatientRepository patients;
  final QueueRepository queue;
  final EncounterRepository encounters;
  final BillingRepository billing;
  final LabRepository lab;
  final PharmacyRepository pharmacy;
  final ClaimsRepository claims;
  final IpdRepository ipd;
  final ReportsRepository reports;
  final SecurityRepository security;
  final StaffProfile profile;
  final OfflineOutbox? outbox; // null in demo mode
  final VoidCallback? signOut;
  final String facilityName;
  final bool demo;

  /// Swap repositories (tests, previews) while keeping the rest.
  AppScope copyWith({EncounterRepository? encounters, SecurityRepository? security}) => AppScope(
        patients: patients, queue: queue, encounters: encounters ?? this.encounters, billing: billing, lab: lab,
        pharmacy: pharmacy, claims: claims, ipd: ipd, reports: reports, security: security ?? this.security,
        profile: profile, outbox: outbox, signOut: signOut, facilityName: facilityName, demo: demo, child: child,
      );

  AppScope signOutWith(VoidCallback fn) => AppScope(
        patients: patients, queue: queue, encounters: encounters, billing: billing, lab: lab, pharmacy: pharmacy,
        claims: claims, ipd: ipd, reports: reports, security: security, profile: profile, outbox: outbox,
        signOut: fn, facilityName: facilityName, demo: demo, child: child,
      );

  static AppScope of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!;

  @override
  bool updateShouldNotify(AppScope old) => patients != old.patients || queue != old.queue;
}
