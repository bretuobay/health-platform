import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

enum SignInStep { phone, code, signedIn }

final class SessionState {
  SessionState({
    this.step = SignInStep.phone,
    this.phone = '',
    this.failure,
    this.busy = false,
    this.portal,
    List<Profile> profiles = const [],
    this.current,
  }) : profiles = List.unmodifiable(profiles);

  final SignInStep step;
  final String phone;
  final Failure? failure;
  final bool busy;
  final PortalRepository? portal;
  final List<Profile> profiles;
  final Profile? current;

  SessionState copyWith({
    SignInStep? step,
    String? phone,
    Failure? failure,
    bool? busy,
    PortalRepository? portal,
    List<Profile>? profiles,
    Profile? current,
    bool clearFailure = false,
    bool clearPortal = false,
    bool clearCurrent = false,
  }) => SessionState(
    step: step ?? this.step,
    phone: phone ?? this.phone,
    failure: clearFailure ? null : failure ?? this.failure,
    busy: busy ?? this.busy,
    portal: clearPortal ? null : portal ?? this.portal,
    profiles: profiles ?? this.profiles,
    current: clearCurrent ? null : current ?? this.current,
  );
}

/// Phone sign-in → family profiles. OTP delivery is the IdP's job (Neon Auth
/// / Better Auth phone OTP); in demo and dev mode any 6-digit code is accepted.
class SessionViewModel extends ChangeNotifier {
  SessionViewModel({required PortalRepository Function(String phone) connect}) : _connect = connect;

  final PortalRepository Function(String phone) _connect;
  SessionState _state = SessionState();
  SessionState get state => _state;
  void _emit(SessionState state) { _state = state; notifyListeners(); }

  void submitPhone(String raw) {
    final p = normalizeGhanaPhone(raw);
    if (p == null) {
      _emit(state.copyWith(failure: const ValidationFailure('Enter your mobile number, e.g. 024 412 3456')));
    } else {
      _emit(state.copyWith(phone: p, clearFailure: true, step: SignInStep.code));
    }
  }

  Future<void> submitCode(String code) async {
    if (!RegExp(r'^\d{6}$').hasMatch(code)) {
      _emit(state.copyWith(failure: const ValidationFailure('Enter the 6-digit code from the SMS')));
      return;
    }
    _emit(state.copyWith(busy: true));
    final repo = _connect(state.phone);
    switch (await repo.profiles()) {
      case Ok(:final value) when value.isEmpty:
        _emit(state.copyWith(failure: const ValidationFailure('No patient record uses this number. Ask the front desk to add it.')));
      case Ok(:final value):
        _emit(state.copyWith(portal: repo, profiles: value, current: value.first,
            step: SignInStep.signedIn, clearFailure: true));
      case Err(failure: final f):
        _emit(state.copyWith(failure: f));
    }
    _emit(state.copyWith(busy: false));
  }

  void back() => _emit(state.copyWith(step: SignInStep.phone, clearFailure: true));

  void select(Profile p) => _emit(state.copyWith(current: p));

  void signOut() => _emit(state.copyWith(
      step: SignInStep.phone, clearPortal: true, profiles: [], clearCurrent: true));
}
