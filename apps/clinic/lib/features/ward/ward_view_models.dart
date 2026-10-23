import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

final class WardRoundState {
  WardRoundState({
    List<RoundPatient> patients = const [],
    this.failure,
    this.loaded = false,
  }) : patients = List.unmodifiable(patients);

  final List<RoundPatient> patients;
  final Failure? failure;
  final bool loaded;

  WardRoundState copyWith({
    List<RoundPatient>? patients,
    Failure? failure,
    bool? loaded,
    bool clearFailure = false,
  }) => WardRoundState(
    patients: patients ?? this.patients,
    failure: clearFailure ? null : failure ?? this.failure,
    loaded: loaded ?? this.loaded,
  );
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

final class ChartState {
  ChartState({
    this.chart,
    this.discharge,
    this.failure,
    this.busy = false,
  });

  final Chart? chart;
  final DischargeState? discharge;
  final Failure? failure;
  final bool busy;

  ChartState copyWith({
    Chart? chart,
    DischargeState? discharge,
    Failure? failure,
    bool? busy,
    bool clearChart = false,
    bool clearDischarge = false,
    bool clearFailure = false,
  }) => ChartState(
    chart: clearChart ? null : chart ?? this.chart,
    discharge: clearDischarge ? null : discharge ?? this.discharge,
    failure: clearFailure ? null : failure ?? this.failure,
    busy: busy ?? this.busy,
  );
}

/// An action may succeed without a message (for example, starting discharge).
typedef ChartOutcome = ({bool ok, String? message});

/// Bedside chart: MAR + discharge checklist for one admission.
class ChartViewModel extends ChangeNotifier {
  ChartViewModel(this.admissionId, this._ipd);

  final String admissionId;
  final IpdRepository _ipd;
  ChartState _state = ChartState();
  ChartState get state => _state;
  void _emit(ChartState state) { _state = state; notifyListeners(); }

  /// Doses grouped by round time, so the nurse works one round at a time.
  Map<DateTime, List<Dose>> get rounds {
    final m = <DateTime, List<Dose>>{};
    for (final d in state.chart?.doses ?? const <Dose>[]) {
      (m[d.dueAt] ??= []).add(d);
    }
    return Map.unmodifiable(m.map((time, doses) => MapEntry(time, List<Dose>.unmodifiable(doses))));
  }

  Future<void> load() => refresh();

  Future<void> refresh({bool finishAction = false}) async {
    final (c, d) = (await _ipd.chart(admissionId), await _ipd.discharge(admissionId));
    final failure = switch (c) { Err(failure: final f) => f, _ => null };
    _emit(state.copyWith(
      chart: switch (c) { Ok(:final value) => value, _ => null },
      discharge: switch (d) { Ok(:final value) => value, _ => null },
      failure: failure, clearFailure: failure == null, busy: finishAction ? false : null));
  }

  Future<ChartOutcome> record(Dose d, DoseStatus s, {String? note}) =>
      _act(() => _ipd.recordDose(d.id, s, note: note), message: (_) => '${d.drug}: ${s.name}');

  Future<ChartOutcome> startDischarge() => _act(() => _ipd.startDischarge(admissionId));
  Future<ChartOutcome> sign(Map<String, String> summary) =>
      _act(() => _ipd.signSummary(admissionId, summary), message: (_) => 'Discharge summary signed');
  Future<ChartOutcome> takeHome() => _act(() => _ipd.takeHomeDone(admissionId));

  Future<ChartOutcome> complete() => _act(() => _ipd.complete(admissionId), message: (value) {
        switch (value) {
          case Discharged(:final minutes):
            return 'Discharged in $minutes min${minutes <= 90 ? ' (within the 90-minute target)' : ''}. Bed sent for cleaning.';
          case DischargeBlocked(:final missing):
            _emit(state.copyWith(failure: ValidationFailure('Still needed: ${missing.join('; ')}')));
            return null;
        }
      });

  Future<ChartOutcome> _act<T>(Future<Result<T>> Function() call, {String? Function(T)? message}) async {
    _emit(state.copyWith(busy: true, clearFailure: true));
    final r = await call();
    String? outcome;
    switch (r) {
      case Ok(:final value):
        outcome = message?.call(value);
      case Err(failure: final e):
        _emit(state.copyWith(failure: e));
    }
    final keep = state.failure;
    await refresh(finishAction: true);
    if (state.failure == null && keep != null) _emit(state.copyWith(failure: keep));
    return (ok: r is Ok<T>, message: outcome);
  }
}
