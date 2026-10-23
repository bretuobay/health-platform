import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

final class WardRoundState {
  WardRoundState({List<RoundPatient> patients = const [], this.failure, this.loaded = false}) : patients = List.unmodifiable(patients);

  final List<RoundPatient> patients;
  final Failure? failure;
  final bool loaded;

  WardRoundState copyWith({List<RoundPatient>? patients, Failure? failure, bool? loaded, bool clearFailure = false}) => WardRoundState(
    patients: patients ?? this.patients,
    failure: clearFailure ? null : failure ?? this.failure,
    loaded: loaded ?? this.loaded);
}

class WardRoundViewModel extends ChangeNotifier {
  WardRoundViewModel(this._ipd);

  final IpdRepository _ipd;
  WardRoundState _state = WardRoundState();
  WardRoundState get state => _state;
  void _emit(WardRoundState state) { _state = state; notifyListeners(); }

  int get overdueTotal => state.patients.fold(0, (t, p) => t + p.overdue);

  Future<void> load() => refresh();

  Future<void> refresh() async {
    switch (await _ipd.round()) {
      case Ok(:final value):
        // Overdue first, then due now, then by bed.
        final patients = [...value]..sort((a, b) {
            final o = b.overdue.compareTo(a.overdue);
            if (o != 0) return o;
            final d = b.dueNow.compareTo(a.dueNow);
            return d != 0 ? d : '${a.ward}${a.bed}'.compareTo('${b.ward}${b.bed}');
          });
        _emit(state.copyWith(patients: patients, clearFailure: true, loaded: true));
      case Err(failure: final f):
        _emit(state.copyWith(failure: f, loaded: true));
    }
  }
}

/// Bedside chart: MAR + discharge checklist for one admission.
class ChartViewModel extends ChangeNotifier {
  ChartViewModel(this.admissionId, this._ipd) {
    refresh();
  }

  final String admissionId;
  final IpdRepository _ipd;
  Chart? chart;
  DischargeState? discharge;
  Failure? failure;
  bool busy = false;
  String? toast;

  /// Doses grouped by round time, so the nurse works one round at a time.
  Map<DateTime, List<Dose>> get rounds {
    final m = <DateTime, List<Dose>>{};
    for (final d in chart?.doses ?? const <Dose>[]) {
      (m[d.dueAt] ??= []).add(d);
    }
    return m;
  }

  Future<void> refresh() async {
    final (c, d) = (await _ipd.chart(admissionId), await _ipd.discharge(admissionId));
    if (c case Ok(:final value)) chart = value;
    if (d case Ok(:final value)) discharge = value;
    failure = switch (c) { Err(failure: final f) => f, _ => null };
    notifyListeners();
  }

  Future<bool> record(Dose d, DoseStatus s, {String? note}) => _act(() async {
        final r = await _ipd.recordDose(d.id, s, note: note);
        if (r is Ok) toast = '${d.drug}: ${s.name}';
        return r;
      });

  Future<bool> startDischarge() => _act(() => _ipd.startDischarge(admissionId));
  Future<bool> sign(Map<String, String> summary) => _act(() async {
        final r = await _ipd.signSummary(admissionId, summary);
        if (r is Ok) toast = 'Discharge summary signed';
        return r;
      });
  Future<bool> takeHome() => _act(() => _ipd.takeHomeDone(admissionId));

  Future<bool> complete() => _act(() async {
        final r = await _ipd.complete(admissionId);
        switch (r) {
          case Ok(value: Discharged(:final minutes)):
            toast = 'Discharged in $minutes min${minutes <= 90 ? ' (within the 90-minute target)' : ''}. Bed sent for cleaning.';
          case Ok(value: DischargeBlocked(:final missing)):
            failure = ValidationFailure('Still needed: ${missing.join('; ')}');
          case Err():
        }
        return r;
      });

  Future<bool> _act(Future<Result<Object?>> Function() f) async {
    busy = true;
    failure = null;
    notifyListeners();
    final r = await f();
    if (r case Err(failure: final e)) failure = e;
    busy = false;
    final keep = failure;
    await refresh();
    failure ??= keep;
    notifyListeners();
    return r is Ok;
  }

  String? takeToast() {
    final t = toast;
    toast = null;
    return t;
  }
}
