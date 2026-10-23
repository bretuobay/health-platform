import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import 'app/app_scope.dart';
import 'app/shell.dart';
import 'data/demo_clinic.dart';
import 'data/demo_repositories.dart';
import 'data/prefs_store.dart';
import 'features/billing/billing_view.dart';
import 'features/consult/consult_view.dart';
import 'features/consult/worklist_view.dart';
import 'features/front_desk/front_desk_view.dart';
import 'features/queue/queue_board_view.dart';

/// `--dart-define=API_URL=https://api…` switches from demo data to the Go API.
const _apiUrl = String.fromEnvironment('API_URL');
const _devToken = String.fromEnvironment('DEV_TOKEN', defaultValue: 'dev:front-desk-1');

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

  runApp(AppScope(
    patients: api == null ? demoPatients : HttpPatientRepository(api, outbox: outbox),
    queue: api == null ? DemoQueueRepository() : HttpQueueRepository(api),
    encounters: api == null ? demoClinic : HttpEncounterRepository(api, outbox: outbox),
    outbox: outbox,
    billing: api == null ? demoClinic : HttpBillingRepository(api),
    facilityName: 'Asafo Hospital (demo)',
    demo: demo,
    child: const NkwaClinicApp(),
  ));
}

final _router = GoRouter(
  initialLocation: '/front-desk',
  routes: [
    ShellRoute(
      builder: (context, state, child) => AppShell(location: state.uri.path, child: child),
      routes: [
        GoRoute(path: '/front-desk', pageBuilder: (_, __) => const NoTransitionPage(child: FrontDeskView())),
        GoRoute(path: '/worklist', pageBuilder: (_, __) => const NoTransitionPage(child: WorklistView())),
        GoRoute(path: '/queue', pageBuilder: (_, __) => const NoTransitionPage(child: QueueBoardView())),
        GoRoute(path: '/billing', pageBuilder: (_, __) => const NoTransitionPage(child: BillingView())),
        GoRoute(
          path: '/consult/:id',
          pageBuilder: (_, s) => NoTransitionPage(key: s.pageKey, child: ConsultView(encounterId: s.pathParameters['id']!)),
        ),
      ],
    ),
  ],
);

class NkwaClinicApp extends StatelessWidget {
  const NkwaClinicApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp.router(
        title: 'Nkwa Health',
        theme: NkwaTheme.light(),
        darkTheme: NkwaTheme.dark(),
        routerConfig: _router,
        debugShowCheckedModeBanner: false,
      );
}
