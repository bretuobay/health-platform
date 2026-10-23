import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

final class ClaimsState {
  ClaimsState({
    List<Claim> claims = const [],
    Map<String, String> reasons = const {},
    this.filter,
    this.selected,
    this.failure,
    this.busy = false,
    this.lastExport,
  }) : claims = List.unmodifiable(claims),
       reasons = Map.unmodifiable(reasons);

  final List<Claim> claims;
  final Map<String, String> reasons;
  final ClaimStatus? filter;
  final Claim? selected;
  final Failure? failure;
  final bool busy;
  final String? lastExport;

  ClaimsState copyWith({
    List<Claim>? claims,
    Map<String, String>? reasons,
    ClaimStatus? filter,
    Claim? selected,
    Failure? failure,
    bool? busy,
    String? lastExport,
    bool clearFilter = false,
    bool clearSelected = false,
    bool clearFailure = false,
    bool clearLastExport = false,
  }) => ClaimsState(
    claims: claims ?? this.claims,
    reasons: reasons ?? this.reasons,
    filter: clearFilter ? null : filter ?? this.filter,
    selected: clearSelected ? null : selected ?? this.selected,
    failure: clearFailure ? null : failure ?? this.failure,
    busy: busy ?? this.busy,
    lastExport: clearLastExport ? null : lastExport ?? this.lastExport,
  );
}

class ClaimsViewModel extends ChangeNotifier {
  ClaimsViewModel(this._claims, {DateTime Function()? clock}) : _now = clock ?? DateTime.now;

  final ClaimsRepository _claims;
  final DateTime Function() _now;
  ClaimsState _state = ClaimsState();
  ClaimsState get state => _state;
  void _emit(ClaimsState state) { _state = state; notifyListeners(); }

  String get period => '${_now().year}-${_now().month.toString().padLeft(2, '0')}';
  int count(ClaimStatus s) => state.claims.where((c) => c.status == s).length;
  List<Claim> get visible => state.filter == null ? state.claims : state.claims.where((c) => c.status == state.filter).toList();
  Pesewas get readyTotal => Pesewas(state.claims.where((c) => c.status == ClaimStatus.ready).fold(0, (t, c) => t + c.total.value));

  Future<void> load() => refresh();

  Future<void> refresh({bool finishAction = false}) async {
    switch (await _claims.list()) {
      case Ok(value: (final cs, final rs)):
        final selected = state.selected == null ? null : cs.where((c) => c.id == state.selected!.id).firstOrNull;
        _emit(state.copyWith(claims: cs, reasons: rs, selected: selected,
          clearSelected: selected == null, clearFailure: true, busy: finishAction ? false : null));
      case Err(failure: final f):
        _emit(state.copyWith(failure: f, busy: finishAction ? false : null));
    }
  }

  void setFilter(ClaimStatus? s) => _emit(state.copyWith(filter: s, clearFilter: s == null));

  void select(Claim c) => _emit(state.copyWith(selected: c));

  void clearSelection() => _emit(state.copyWith(clearSelected: true));

  Future<String?> revalidate() => _act(() => _claims.revalidate(state.selected!.id),
      (value) => value.issues.isEmpty ? 'Claim is ready to submit' : '${value.issues.length} issue(s) remain');

  Future<String?> export() => _act(() => _claims.exportBatch(period), (value) {
        final (csv, n) = value;
        _emit(state.copyWith(lastExport: csv));
        return '$n claim(s) exported for $period and marked submitted';
      });

  Future<String?> outcome(ClaimStatus s, {String? code, String? note}) =>
      _act(() => _claims.recordOutcome(state.selected!.id, s, code: code, note: note),
        (_) => 'Claim marked ${s.name}');

  Future<String?> _act<T>(Future<Result<T>> Function() call, String Function(T) message) async {
    _emit(state.copyWith(busy: true, clearFailure: true));
    String? outcome;
    switch (await call()) {
      case Ok(:final value):
        outcome = message(value);
      case Err(failure: final e):
        _emit(state.copyWith(failure: e));
    }
    await refresh(finishAction: true);
    return outcome;
  }
}
