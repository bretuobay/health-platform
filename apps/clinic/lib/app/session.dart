import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

enum SignInStep { credentials, secondFactor, signedIn }

/// Staff sign-in: username + password, then a second factor (PRD: MFA for all
/// staff). In this build both steps are local and produce a dev token the API
/// accepts (`dev:<username>`); wiring Neon Auth / Better Auth replaces
/// [_issueToken] with the IdP's sign-in + two-factor calls and nothing else.
class StaffSession extends ChangeNotifier {
  StaffSession({required this.fetchProfile});

  /// Loads the signed-in user's profile (GET /v1/me, or a demo lookup).
  final Future<Result<StaffProfile>> Function(String token) fetchProfile;

  SignInStep step = SignInStep.credentials;
  String username = '';
  String? token;
  StaffProfile? profile;
  Failure? failure;
  bool busy = false;

  void submitCredentials(String user, String password) {
    if (user.trim().isEmpty || password.isEmpty) {
      failure = const ValidationFailure('Enter your username and password');
    } else {
      username = user.trim();
      failure = null;
      step = SignInStep.secondFactor;
    }
    notifyListeners();
  }

  Future<void> submitCode(String code) async {
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      failure = const ValidationFailure('Enter the 6-digit code from your authenticator app');
      notifyListeners();
      return;
    }
    busy = true;
    notifyListeners();
    final t = _issueToken(username);
    switch (await fetchProfile(t)) {
      case Ok(:final value):
        token = t;
        profile = value;
        failure = null;
        step = SignInStep.signedIn;
      case Err(failure: AuthFailure()):
        failure = const ValidationFailure('Unknown username, or not a staff member at this hospital');
        step = SignInStep.credentials;
      case Err(failure: final f):
        failure = f;
    }
    busy = false;
    notifyListeners();
  }

  String _issueToken(String user) => 'dev:$user';

  void back() {
    step = SignInStep.credentials;
    failure = null;
    notifyListeners();
  }

  void signOut() {
    token = null;
    profile = null;
    username = '';
    step = SignInStep.credentials;
    failure = null;
    notifyListeners();
  }
}

/// Demo-mode users (no API): same usernames as db/seed.sql, so muscle memory carries over.
final demoProfiles = <String, StaffProfile>{
  'front-desk-1': const StaffProfile('Abena Front Desk', 'front_desk', 'Asafo Hospital (demo)',
      {'patient:read', 'patient:write', 'queue:manage', 'billing:manage', 'encounter:read', 'consent:manage', 'ipd:beds'}),
  'doctor-1': const StaffProfile('Dr. Kwame Mensah', 'doctor', 'Asafo Hospital (demo)', {'patient:read', 'queue:manage',
    'encounter:read', 'encounter:write', 'lab:read', 'lab:verify', 'ipd:admit', 'ipd:discharge', 'ipd:ward', 'fhir:read'}),
  'nurse-1': const StaffProfile('Nurse Efua Owusu', 'nurse', 'Asafo Hospital (demo)',
      {'patient:read', 'queue:manage', 'encounter:read', 'encounter:write', 'lab:read', 'ipd:ward', 'ipd:mar', 'ipd:beds'}),
  'lab-1': const StaffProfile('Kojo Lab Scientist', 'lab', 'Asafo Hospital (demo)', {'patient:read', 'lab:read', 'lab:work', 'lab:verify'}),
  'lab-2': const StaffProfile('Esi Lab Supervisor', 'lab', 'Asafo Hospital (demo)', {'patient:read', 'lab:read', 'lab:work', 'lab:verify'}),
  'pharmacist-1': const StaffProfile('Adjoa Pharmacist', 'pharmacist', 'Asafo Hospital (demo)',
      {'patient:read', 'pharmacy:dispense', 'pharmacy:stock'}),
  'billing-1': const StaffProfile('Akua Billing', 'billing', 'Asafo Hospital (demo)',
      {'patient:read', 'encounter:read', 'billing:manage', 'claims:manage', 'reports:view', 'ipd:beds'}),
  'admin-1': StaffProfile.demo,
};
