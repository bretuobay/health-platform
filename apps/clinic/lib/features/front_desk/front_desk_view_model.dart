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

/// Find-or-register → check-in → token. Target: under 3 minutes (PRD).
class FrontDeskViewModel extends ChangeNotifier {
  FrontDeskViewModel(this._patients, this._queue, {DateTime Function()? clock}) : _now = clock ?? DateTime.now;

  final PatientRepository _patients;
  final QueueRepository _queue;
  final DateTime Function() _now;
  Timer? _debounce;

  FrontDeskStep step = FrontDeskStep.find;
  String query = '';
  bool busy = false;
  List<Patient> results = const [];
  bool searched = false;
  Failure? failure;

  Registration? pendingRegistration;
  PossibleDuplicates? duplicates;

  Patient? selected;
  String servicePoint = 'OPD-GEN';
  TokenPriority priority = TokenPriority.normal;
  QueueToken? issued;

  DateTime get now => _now();

  void onQueryChanged(String q) {
    query = q;
    _debounce?.cancel();
    if (q.trim().length < 3) {
      results = const [];
      searched = false;
      notifyListeners();
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), _search);
  }

  Future<void> _search() async {
    final q = query;
    _set(busy: true);
    final r = await _patients.search(q);
    if (q != query) return; // a newer keystroke won
    switch (r) {
      case Ok(:final value):
        results = value;
        failure = null;
      case Err(failure: final f):
        failure = f;
    }
    searched = true;
    _set(busy: false);
  }

  void startRegistration() {
    step = FrontDeskStep.register;
    duplicates = null;
    failure = null;
    notifyListeners();
  }

  Future<void> register(Registration reg, {bool confirmNew = false}) async {
    pendingRegistration = reg;
    _set(busy: true);
    final r = await _patients.register(reg, confirmNew: confirmNew);
    switch (r) {
      case Ok(value: Registered(:final patient)):
        duplicates = null;
        choose(patient);
      case Ok(value: final PossibleDuplicates d):
        duplicates = d;
      case Err(failure: final f):
        failure = f;
    }
    _set(busy: false);
  }

  void dismissDuplicates() {
    duplicates = null;
    notifyListeners();
  }

  void choose(Patient p) {
    selected = p;
    priority = suggestedPriority(p, _now());
    step = FrontDeskStep.checkIn;
    failure = null;
    notifyListeners();
  }

  void setServicePoint(String sp) {
    servicePoint = sp;
    notifyListeners();
  }

  void setPriority(TokenPriority p) {
    priority = p;
    notifyListeners();
  }

  Future<void> issueToken() async {
    final p = selected;
    if (p == null) return;
    _set(busy: true);
    switch (await _queue.issue(patient: p, servicePoint: servicePoint, priority: priority)) {
      case Ok(:final value):
        issued = value;
        step = FrontDeskStep.done;
      case Err(failure: final f):
        failure = f;
    }
    _set(busy: false);
  }

  void reset() {
    step = FrontDeskStep.find;
    query = '';
    results = const [];
    searched = false;
    selected = null;
    issued = null;
    duplicates = null;
    pendingRegistration = null;
    failure = null;
    notifyListeners();
  }

  void back() {
    step = switch (step) {
      FrontDeskStep.register || FrontDeskStep.checkIn => FrontDeskStep.find,
      _ => step,
    };
    notifyListeners();
  }

  void _set({required bool busy}) {
    this.busy = busy;
    notifyListeners();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }
}
