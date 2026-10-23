import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import 'app/app_scope.dart';
import 'app/idle_lock.dart';
import 'app/shell.dart';
import 'data/demo_clinic.dart';
import 'data/demo_repositories.dart';
import 'data/prefs_store.dart';
import 'features/beds/bed_board_view.dart';
import 'features/billing/billing_view.dart';
import 'features/claims/claims_view.dart';
import 'features/dashboard/dashboard_view.dart';
import 'features/lab/lab_view.dart';
import 'features/pharmacy/pharmacy_view.dart';
import 'features/privacy/privacy_review_view.dart';
import 'features/consult/consult_view.dart';
import 'features/consult/worklist_view.dart';
import 'features/front_desk/front_desk_view.dart';
import 'features/queue/queue_board_view.dart';
import 'features/ward/chart_view.dart';
import 'features/ward/ward_round_view.dart';

/// `--dart-define=API_URL=https://api…` switches from demo data to the Go API.
const _apiUrl = String.fromEnvironment('API_URL');
const _devToken = String.fromEnvironment('DEV_TOKEN', defaultValue: 'dev:front-desk-1');
/// Shared-tablet idle lock; 0 disables. Defaults to 5 min when connected to the API.
const _idleMinutes = int.fromEnvironment('IDLE_LOCK_MINUTES', defaultValue: -1);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final demo = _apiUrl.isEmpty;
  final api = demo ? null : ApiClient(baseUrl: Uri.parse(_apiUrl), token: () async => _devToken);
  final demoPatients = DemoPatientRepository();
  final demoClinic = DemoClinic(demoPatients);

  // Offline outbox: queued registrations and vitals survive restarts and
  // retry every 15 s until the API is reachable.
  OfflineOutbox? outbox;
  if (api != null) {
    outbox = OfflineOutbox(PrefsStore(), api);
    await outbox.load();
    unawaited(outbox.flush());
    Timer.periodic(const Duration(seconds: 15), (_) => outbox!.flush());
  }

  // Who is signed in decides which modules show. If the API is unreachable at
  // start-up, fall back to front-desk + consult so offline registration and
  // charting still work; the API enforces real permissions on every call.
  var profile = StaffProfile.demo;
  if (api != null) {
    profile = switch (await HttpStaffRepository(api).me()) {
      Ok(:final value) => value,
      Err() => const StaffProfile('Offline', 'unknown', 'Not connected',
          {'patient:read', 'patient:write', 'encounter:read', 'encounter:write', 'queue:manage'}),
    };
  }
  final demoOps = DemoOps(demoClinic);

  runApp(AppScope(
    patients: api == null ? demoPatients : HttpPatientRepository(api, outbox: outbox),
    queue: api == null ? DemoQueueRepository() : HttpQueueRepository(api),
    encounters: api == null ? demoClinic : HttpEncounterRepository(api, outbox: outbox),
    outbox: outbox,
    billing: api == null ? demoClinic : HttpBillingRepository(api),
    lab: api == null ? demoOps : HttpLabRepository(api),
    pharmacy: api == null ? demoOps : HttpPharmacyRepository(api),
    claims: api == null ? demoOps : HttpClaimsRepository(api),
    ipd: api == null ? demoOps : HttpIpdRepository(api),
    reports: api == null ? demoOps : HttpReportsRepository(api),
    security: api == null ? demoOps : HttpSecurityRepository(api),
    profile: profile,
    facilityName: profile.facility,
    demo: demo,
    child: NkwaClinicApp(
      router: buildRouter(profile),
      idleLock: (child) => IdleLock(
        store: demo ? MemoryStore() : PrefsStore(),
        userKey: profile.name,
        timeout: Duration(minutes: _idleMinutes >= 0 ? _idleMinutes : (demo ? 0 : 5)),
        child: child,
      ),
    ),
  ));
}

GoRouter buildRouter(StaffProfile profile) {
  final allowed = destinationsFor(profile);
  final home = allowed.isEmpty ? '/front-desk' : allowed.first.path;
  return GoRouter(
    initialLocation: home,
    // Land each role on its first permitted module; deep links outside it bounce home.
    redirect: (_, state) {
      final path = state.uri.path;
      if (path.startsWith('/consult/')) return profile.can('encounter:write') ? null : home;
      return allowed.any((d) => path.startsWith(d.path)) ? null : home;
    },
    routes: [
      ShellRoute(
        builder: (context, state, child) => AppShell(location: state.uri.path, child: child),
        routes: [
          GoRoute(path: '/front-desk', pageBuilder: (_, __) => const NoTransitionPage(child: FrontDeskView())),
          GoRoute(path: '/worklist', pageBuilder: (_, __) => const NoTransitionPage(child: WorklistView())),
          GoRoute(path: '/dashboard', pageBuilder: (_, __) => const NoTransitionPage(child: DashboardView())),
          GoRoute(path: '/beds', pageBuilder: (_, __) => const NoTransitionPage(child: BedBoardView())),
          GoRoute(path: '/ward', pageBuilder: (_, __) => const NoTransitionPage(child: WardRoundView())),
          GoRoute(
            path: '/ward/:id',
            pageBuilder: (_, s) => NoTransitionPage(key: s.pageKey, child: ChartView(admissionId: s.pathParameters['id']!)),
          ),
          GoRoute(path: '/lab', pageBuilder: (_, __) => const NoTransitionPage(child: LabView())),
          GoRoute(path: '/pharmacy', pageBuilder: (_, __) => const NoTransitionPage(child: PharmacyView())),
          GoRoute(path: '/billing', pageBuilder: (_, __) => const NoTransitionPage(child: BillingView())),
          GoRoute(path: '/claims', pageBuilder: (_, __) => const NoTransitionPage(child: ClaimsView())),
          GoRoute(path: '/queue', pageBuilder: (_, __) => const NoTransitionPage(child: QueueBoardView())),
          GoRoute(path: '/privacy', pageBuilder: (_, __) => const NoTransitionPage(child: PrivacyReviewView())),
          GoRoute(
            path: '/consult/:id',
            pageBuilder: (_, s) => NoTransitionPage(key: s.pageKey, child: ConsultView(encounterId: s.pathParameters['id']!)),
          ),
        ],
      ),
    ],
  );
}

class NkwaClinicApp extends StatelessWidget {
  const NkwaClinicApp({super.key, required this.router, this.idleLock});
  final GoRouter router;
  final Widget Function(Widget child)? idleLock;

  @override
  Widget build(BuildContext context) => MaterialApp.router(
        title: 'Nkwa Health',
        theme: NkwaTheme.light(),
        darkTheme: NkwaTheme.dark(),
        routerConfig: router,
        debugShowCheckedModeBanner: false,
        builder: (context, child) => idleLock == null ? child! : idleLock!(child!),
      );
}
