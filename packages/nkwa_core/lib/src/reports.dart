import 'package:meta/meta.dart';

import 'api_client.dart';
import 'clinical.dart';
import 'result.dart';

/// Management dashboard models. Mirrors apps/api/internal/reports.

@immutable
class KpiTarget {
  const KpiTarget(this.key, this.label, this.unit, this.goal, this.lowerIsBetter, {this.value, this.met});
  final String key, label, unit;
  final double goal;
  final bool lowerIsBetter;
  final double? value;
  final bool? met; // null = not enough data yet

  String get goalText => '${lowerIsBetter ? '≤' : '≥'} ${_fmt(goal)} $unit';
  String get valueText => value == null ? '—' : '${_fmt(value!)} $unit';
  static String _fmt(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

  factory KpiTarget.fromJson(Map<String, dynamic> j) => KpiTarget(j['key'] as String, j['label'] as String,
      j['unit'] as String, (j['goal'] as num).toDouble(), j['lowerIsBetter'] as bool,
      value: (j['value'] as num?)?.toDouble(), met: j['met'] as bool?);
}

@immutable
class DayStat {
  const DayStat(this.date, this.visits, this.admissions, this.cash, this.nhis, this.paid, {this.medianWaitMin});
  final DateTime date;
  final int visits, admissions;
  final Pesewas cash, nhis, paid;
  final double? medianWaitMin;

  factory DayStat.fromJson(Map<String, dynamic> j) => DayStat(DateTime.parse(j['date'] as String), j['visits'] as int,
      j['admissions'] as int, Pesewas(j['cashPesewas'] as int), Pesewas(j['nhisPesewas'] as int),
      Pesewas(j['paidPesewas'] as int), medianWaitMin: (j['medianWaitMin'] as num?)?.toDouble());
}

@immutable
class DashboardData {
  const DashboardData(this.from, this.to, this.targets, this.occupied, this.inService, this.counts, this.cash, this.nhis,
      this.collected, this.claimsByStatus, this.days);
  final DateTime from, to;
  final List<KpiTarget> targets;
  final int occupied, inService;
  final Map<String, int> counts, claimsByStatus;
  final Pesewas cash, nhis, collected;
  final List<DayStat> days;

  int get occupancyPercent => inService == 0 ? 0 : occupied * 100 ~/ inService;

  factory DashboardData.fromJson(Map<String, dynamic> j) {
    final occ = j['occupancy'] as Map<String, dynamic>, rev = j['revenue'] as Map<String, dynamic>;
    return DashboardData(
      DateTime.parse(j['from'] as String), DateTime.parse(j['to'] as String),
      [for (final t in j['targets'] as List) KpiTarget.fromJson(t as Map<String, dynamic>)],
      occ['occupied'] as int, occ['inService'] as int,
      (j['counts'] as Map).cast<String, int>(),
      Pesewas(rev['cashPesewas'] as int), Pesewas(rev['nhisPesewas'] as int), Pesewas(rev['collectedPesewas'] as int),
      (j['claimsByStatus'] as Map).cast<String, int>(),
      [for (final d in j['days'] as List) DayStat.fromJson(d as Map<String, dynamic>)],
    );
  }
}

abstract interface class ReportsRepository {
  Future<Result<DashboardData>> dashboard({int days = 7});
  /// DHIMS2 OPD morbidity return for YYYY-MM, as CSV text.
  Future<Result<String>> morbidityCsv(String period);
}

class HttpReportsRepository implements ReportsRepository {
  HttpReportsRepository(this._api);
  final ApiClient _api;

  @override
  Future<Result<DashboardData>> dashboard({int days = 7}) async =>
      switch (await _api.get('v1/reports/dashboard', {'days': '$days'})) {
        Ok(:final value) when value.status >= 400 => Err(ValidationFailure(value.body['error'] as String? ?? 'Failed')),
        Ok(:final value) => Ok(DashboardData.fromJson(value.body)),
        Err(:final failure) => Err(failure),
      };

  @override
  Future<Result<String>> morbidityCsv(String period) async => switch (await _api.getRaw('v1/reports/dhims2/opd-morbidity/$period.csv')) {
        Ok(:final value) => Ok(value),
        Err(:final failure) => Err(failure),
      };
}
