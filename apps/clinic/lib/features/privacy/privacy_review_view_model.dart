import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

final class PrivacyReviewState {
  PrivacyReviewState({
    List<AccessGrant> grants = const [],
    this.loaded = false,
    this.failure,
  }) : grants = List.unmodifiable(grants);

  final List<AccessGrant> grants;
  final bool loaded;
  final Failure? failure;

  PrivacyReviewState copyWith({
    List<AccessGrant>? grants,
    bool? loaded,
    Failure? failure,
    bool clearFailure = false,
  }) => PrivacyReviewState(
    grants: grants ?? this.grants,
    loaded: loaded ?? this.loaded,
    failure: clearFailure ? null : failure ?? this.failure,
  );
}

class PrivacyReviewViewModel extends ChangeNotifier {
  PrivacyReviewViewModel(this._security);

  final SecurityRepository _security;
  PrivacyReviewState _state = PrivacyReviewState();
  PrivacyReviewState get state => _state;
  void _emit(PrivacyReviewState state) { _state = state; notifyListeners(); }

  Future<void> load() async {
    switch (await _security.pendingReviews()) {
      case Ok(:final value):
        _emit(state.copyWith(grants: value, clearFailure: true, loaded: true));
      case Err(failure: final f):
        _emit(state.copyWith(failure: f, loaded: true));
    }
  }

  Future<bool> review(AccessGrant g, {required bool appropriate, String? note}) async {
    final r = await _security.review(g.id, appropriate: appropriate, note: note);
    if (r case Err(failure: final f)) {
      _emit(state.copyWith(failure: f));
      return false;
    }
    await load();
    return true;
  }
}
