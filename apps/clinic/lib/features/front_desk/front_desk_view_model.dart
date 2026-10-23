import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

const servicePoints = {'OPD-GEN': 'General OPD', 'ANC': 'Antenatal', 'PAEDS': 'Child welfare', 'DENTAL': 'Dental'};

/// Under-5s and 70+ get the vulnerable lane by default; staff can override.
TokenPriority suggestedPriority(Patient p, DateTime now) {
  final age = p.ageAt(now);
  return age < 5 || age >= 70 ? TokenPriority.vulnerable : TokenPriority.normal;
}

enum FrontDeskStep { find, register, checkIn, done }

final class FrontDeskState {
  FrontDeskState({
    this.step = FrontDeskStep.find,
    this.query = '',
    this.busy = false,
    List<Patient> results = const [],
    this.searched = false,
    this.failure,
    this.pendingRegistration,
    this.duplicates,
    this.selected,
    this.servicePoint = 'OPD-GEN',
    this.priority = TokenPriority.normal,
    this.issued,
  }) : results = List.unmodifiable(results);

  final FrontDeskStep step;
  final String query;
  final bool busy;
  final List<Patient> results;
  final bool searched;
  final Failure? failure;
  final Registration? pendingRegistration;
  final PossibleDuplicates? duplicates;
  final Patient? selected;
  final String servicePoint;
  final TokenPriority priority;
  final QueueToken? issued;

  FrontDeskState copyWith({
    FrontDeskStep? step,
    String? query,
    bool? busy,
    List<Patient>? results,
    bool? searched,
    Failure? failure,
    Registration? pendingRegistration,
    PossibleDuplicates? duplicates,
    Patient? selected,
    String? servicePoint,
    TokenPriority? priority,
    QueueToken? issued,
    bool clearFailure = false,
    bool clearPendingRegistration = false,
    bool clearDuplicates = false,
    bool clearSelected = false,
    bool clearIssued = false,
  }) => FrontDeskState(
    step: step ?? this.step,
    query: query ?? this.query,
    busy: busy ?? this.busy,
    results: results ?? this.results,
    searched: searched ?? this.searched,
    failure: clearFailure ? null : failure ?? this.failure,
    pendingRegistration: clearPendingRegistration ? null : pendingRegistration ?? this.pendingRegistration,
    duplicates: clearDuplicates ? null : duplicates ?? this.duplicates,
    selected: clearSelected ? null : selected ?? this.selected,
    servicePoint: servicePoint ?? this.servicePoint,
    priority: priority ?? this.priority,
    issued: clearIssued ? null : issued ?? this.issued,
  );
}

/// Find-or-register → check-in → token. Target: under 3 minutes (PRD).
class FrontDeskViewModel extends ChangeNotifier {
  FrontDeskViewModel(this._patients, this._queue, {DateTime Function()? clock}) : _now = clock ?? DateTime.now;

  final PatientRepository _patients;
  final QueueRepository _queue;
  final DateTime Function() _now;
  Timer? _debounce;
  FrontDeskState _state = FrontDeskState();
  FrontDeskState get state => _state;
  void _emit(FrontDeskState state) { _state = state; notifyListeners(); }

  DateTime get now => _now();

  void onQueryChanged(String q) {
    _debounce?.cancel();
    if (q.trim().length < 3) {
      _emit(state.copyWith(query: q, results: [], searched: false));
      return;
    }
    _emit(state.copyWith(query: q));
    _debounce = Timer(const Duration(milliseconds: 300), _search);
  }

  Future<void> _search() async {
    final q = state.query;
    _emit(state.copyWith(busy: true));
    final r = await _patients.search(q);
    if (q != state.query) return; // a newer keystroke won
    switch (r) {
      case Ok(:final value):
        _emit(state.copyWith(results: value, clearFailure: true, searched: true, busy: false));
      case Err(failure: final f):
        _emit(state.copyWith(failure: f, searched: true, busy: false));
    }
  }

  void startRegistration() =>
      _emit(state.copyWith(step: FrontDeskStep.register, clearDuplicates: true, clearFailure: true));

  Future<void> register(Registration reg, {bool confirmNew = false}) async {
    _emit(state.copyWith(pendingRegistration: reg, busy: true));
    final r = await _patients.register(reg, confirmNew: confirmNew);
    switch (r) {
      case Ok(value: Registered(:final patient)):
        _emit(state.copyWith(clearDuplicates: true));
        choose(patient);
      case Ok(value: final PossibleDuplicates d):
        _emit(state.copyWith(duplicates: d));
      case Err(failure: final f):
        _emit(state.copyWith(failure: f));
    }
    _emit(state.copyWith(busy: false));
  }

  void dismissDuplicates() => _emit(state.copyWith(clearDuplicates: true));

  void choose(Patient p) => _emit(state.copyWith(
      selected: p, priority: suggestedPriority(p, _now()), step: FrontDeskStep.checkIn, clearFailure: true));

  void setServicePoint(String sp) => _emit(state.copyWith(servicePoint: sp));

  void setPriority(TokenPriority p) => _emit(state.copyWith(priority: p));

  Future<void> issueToken() async {
    final p = state.selected;
    if (p == null) return;
    _emit(state.copyWith(busy: true));
    switch (await _queue.issue(patient: p, servicePoint: state.servicePoint, priority: state.priority)) {
      case Ok(:final value):
        _emit(state.copyWith(issued: value, step: FrontDeskStep.done, busy: false));
      case Err(failure: final f):
        _emit(state.copyWith(failure: f, busy: false));
    }
  }

  void reset() => _emit(state.copyWith(
      step: FrontDeskStep.find, query: '', results: [], searched: false, clearSelected: true,
      clearIssued: true, clearDuplicates: true, clearPendingRegistration: true, clearFailure: true));

  void back() => _emit(state.copyWith(step: switch (state.step) {
      FrontDeskStep.register || FrontDeskStep.checkIn => FrontDeskStep.find,
      _ => state.step,
    }));

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }
}
