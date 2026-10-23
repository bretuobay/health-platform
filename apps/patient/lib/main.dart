import 'package:flutter/material.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/demo_portal.dart';
import 'features/home_view.dart';
import 'features/session_view_model.dart';
import 'features/sign_in_view.dart';

/// `--dart-define=API_URL=…` + `TENANT=<uuid>` connect to the API; otherwise demo data.
const _apiUrl = String.fromEnvironment('API_URL');
const _tenant = String.fromEnvironment('TENANT', defaultValue: '00000000-0000-0000-0000-0000000000a1');
const _hospital = String.fromEnvironment('HOSPITAL', defaultValue: 'Asafo Hospital');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = SharedPreferencesAsync();
  final themeMode = await ThemeModeController.restore(read: prefs.getString, write: prefs.setString);
  final demo = _apiUrl.isEmpty;
  final demoPortal = DemoPortal();
  final session = SessionViewModel(
    // Dev sessions: the API's dev verifier accepts "dev:patient:<phone>". With
    // Neon Auth / Better Auth phone OTP this becomes the IdP's verified token.
    connect: (phone) => demo
        ? demoPortal
        : HttpPortalRepository(ApiClient(
            baseUrl: Uri.parse(_apiUrl), token: () async => 'dev:patient:$phone', headers: const {'X-Nkwa-Tenant': _tenant})),
  );
  runApp(ThemeModeScope(controller: themeMode, child: NkwaPatientApp(session: session, demo: demo)));
}

class NkwaPatientApp extends StatelessWidget {
  const NkwaPatientApp({super.key, required this.session, required this.demo});
  final SessionViewModel session;
  final bool demo;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: '$_hospital · Nkwa Health',
        theme: NkwaTheme.light(),
        darkTheme: NkwaTheme.dark(),
        themeMode: ThemeModeScope.modeOf(context),
        debugShowCheckedModeBanner: false,
        home: ListenableBuilder(
          listenable: session,
          builder: (context, _) => session.state.step == SignInStep.signedIn
              ? HomeView(session: session)
              : SignInView(vm: session, hospital: _hospital, demo: demo),
        ),
      );
}
