import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

enum SignInStep { phone, code, signedIn }

/// Phone sign-in → family profiles. OTP delivery is the IdP's job (Neon Auth
/// / Better Auth phone OTP); in demo and dev mode any 6-digit code is accepted.
class SessionViewModel extends ChangeNotifier {
  SessionViewModel({required this.connect});

  /// Builds the portal repository for a verified phone.
  final PortalRepository Function(String phone) connect;

  SignInStep step = SignInStep.phone;
  String phone = '';
  Failure? failure;
  bool busy = false;
  PortalRepository? portal;
  List<Profile> profiles = const [];
  Profile? current;

  void submitPhone(String raw) {
    final p = normalizeGhanaPhone(raw);
    if (p == null) {
      failure = const ValidationFailure('Enter your mobile number, e.g. 024 412 3456');
    } else {
      phone = p;
      failure = null;
      step = SignInStep.code;
    }
    notifyListeners();
  }

  Future<void> submitCode(String code) async {
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      failure = const ValidationFailure('Enter the 6-digit code from the SMS');
      notifyListeners();
      return;
    }
    busy = true;
    notifyListeners();
    final repo = connect(phone);
    switch (await repo.profiles()) {
      case Ok(:final value) when value.isEmpty:
        failure = const ValidationFailure('No patient record uses this number. Ask the front desk to add it.');
      case Ok(:final value):
        portal = repo;
        profiles = value;
        current = value.first;
        step = SignInStep.signedIn;
        failure = null;
      case Err(failure: final f):
        failure = f;
    }
    busy = false;
    notifyListeners();
  }

  void back() {
    step = SignInStep.phone;
    failure = null;
    notifyListeners();
  }

  void select(Profile p) {
    current = p;
    notifyListeners();
  }

  void signOut() {
    step = SignInStep.phone;
    portal = null;
    profiles = const [];
    current = null;
    notifyListeners();
  }
}
