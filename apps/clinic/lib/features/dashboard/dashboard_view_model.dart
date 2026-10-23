import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

final class DashboardState {
  DashboardState({
    this.days = 7,
    this.data,
    this.failure,
    Set<String> tables = const {},
  }) : tables = Set.unmodifiable(tables);

  final int days;
  final DashboardData? data;
  final Failure? failure;
  final Set<String> tables;

  DashboardState copyWith({
    int? days,
    DashboardData? data,
    Failure? failure,
    Set<String>? tables,
    bool clearData = false,
    bool clearFailure = false,
  }) => DashboardState(
    days: days ?? this.days,
    data: clearData ? null : data ?? this.data,
    failure: clearFailure ? null : failure ?? this.failure,
    tables: tables ?? this.tables,
  );
}

class DashboardViewModel extends ChangeNotifier {
  DashboardViewModel(this._reports);

  final ReportsRepository _reports;
  DashboardState _state = DashboardState();
  DashboardState get state => _state;
  void _emit(DashboardState state) { _state = state; notifyListeners(); }

  Future<void> load() async {
    switch (await _reports.dashboard(days: state.days)) {
      case Ok(:final value):
        _emit(state.copyWith(data: value, clearFailure: true));
      case Err(failure: final f):
        _emit(state.copyWith(failure: f));
    }
  }

  void setDays(int d) {
    _emit(state.copyWith(days: d, clearData: true));
    load();
  }

  void toggleTable(String chart) {
    final tables = {...state.tables};
    tables.contains(chart) ? tables.remove(chart) : tables.add(chart);
    _emit(state.copyWith(tables: tables));
  }

  int get targetsMet => state.data?.targets.where((t) => t.met == true).length ?? 0;
  int get targetsMeasured => state.data?.targets.where((t) => t.met != null).length ?? 0;

  Future<Result<String>> morbidity(String period) => _reports.morbidityCsv(period);
}
