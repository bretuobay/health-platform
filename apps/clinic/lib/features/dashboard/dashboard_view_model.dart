import 'package:flutter/foundation.dart';
import 'package:nkwa_core/nkwa_core.dart';

class DashboardViewModel extends ChangeNotifier {
  DashboardViewModel(this._reports) {
    load();
  }

  final ReportsRepository _reports;
  int days = 7;
  DashboardData? data;
  Failure? failure;
  final tables = <String>{}; // charts currently shown as tables

  Future<void> load() async {
    switch (await _reports.dashboard(days: days)) {
      case Ok(:final value):
        data = value;
        failure = null;
      case Err(failure: final f):
        failure = f;
    }
    notifyListeners();
  }

  void setDays(int d) {
    days = d;
    data = null;
    notifyListeners();
    load();
  }

  void toggleTable(String chart) {
    tables.contains(chart) ? tables.remove(chart) : tables.add(chart);
    notifyListeners();
  }

  int get targetsMet => data?.targets.where((t) => t.met == true).length ?? 0;
  int get targetsMeasured => data?.targets.where((t) => t.met != null).length ?? 0;

  Future<Result<String>> morbidity(String period) => _reports.morbidityCsv(period);
}
