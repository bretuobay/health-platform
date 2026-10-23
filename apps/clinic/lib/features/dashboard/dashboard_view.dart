import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import '../../app/app_scope.dart';
import 'dashboard_view_model.dart';

/// Management dashboard: the PRD success metrics first, then operations,
/// revenue and trends. Read-only, computed from the operational record.
class DashboardView extends StatelessWidget {
  const DashboardView({super.key});

  @override
  Widget build(BuildContext context) => ViewModelBuilder<DashboardViewModel>(
        create: (c) => DashboardViewModel(AppScope.of(c).reports),
        builder: (context, vm) {
          final d = vm.data;
          return ListView(padding: const EdgeInsets.all(NkwaSpace.lg), children: [
            PageHeader(
              title: 'Hospital dashboard',
              description: d == null
                  ? 'Loading…'
                  : '${vm.targetsMet} of ${vm.targetsMeasured} measured targets met · last ${vm.days} days',
              actions: [
                SegmentedButton<int>(
                  segments: const [ButtonSegment(value: 7, label: Text('7 days')), ButtonSegment(value: 30, label: Text('30 days'))],
                  selected: {vm.days},
                  onSelectionChanged: (s) => vm.setDays(s.first),
                ),
                const SizedBox(width: NkwaSpace.sm),
                OutlinedButton.icon(onPressed: () => _dhims2(context, vm), icon: const Icon(Icons.download), label: const Text('DHIMS2')),
              ],
            ),
            if (vm.failure case final f?) Text(f.message, style: TextStyle(color: context.ui.danger)),
            if (d == null && vm.failure == null) const Center(child: CircularProgressIndicator()),
            if (d != null) ...[
              const SectionHeader('PRD success metrics'),
              Wrap(spacing: NkwaSpace.md, runSpacing: NkwaSpace.md, children: [for (final t in d.targets) _TargetTile(t)]),
              const SizedBox(height: NkwaSpace.lg),
              const SectionHeader('Operations'),
              Wrap(spacing: NkwaSpace.md, runSpacing: NkwaSpace.md, children: [
                _Tile('Bed occupancy', '${d.occupancyPercent}%', '${d.occupied} of ${d.inService} beds'),
                _Tile('OPD visits', '${d.counts['opdVisits'] ?? 0}', 'in period'),
                _Tile('Admissions', '${d.counts['admissions'] ?? 0}', 'in period'),
                _Tile('New patients', '${d.counts['registrations'] ?? 0}', 'registered'),
                _Tile('Lab orders', '${d.counts['labOrders'] ?? 0}', '${d.counts['criticalResults'] ?? 0} critical results'),
                _Tile('Patient SMS', '${d.counts['smsSent'] ?? 0}', 'sent'),
              ]),
              const SizedBox(height: NkwaSpace.lg),
              const SectionHeader('Revenue'),
              Wrap(spacing: NkwaSpace.md, runSpacing: NkwaSpace.md, children: [
                _Tile('Billed to patients', d.cash.cedis, 'cash / MoMo'),
                _Tile('Billed to NHIS', d.nhis.cedis, 'claimable'),
                _Tile('Collected', d.collected.cedis, 'payments received'),
                _Tile('Claims in progress', '${(d.claimsByStatus['ready'] ?? 0) + (d.claimsByStatus['submitted'] ?? 0)}',
                    '${d.claimsByStatus['draft'] ?? 0} need fixing · ${d.claimsByStatus['rejected'] ?? 0} rejected'),
              ]),
              const SizedBox(height: NkwaSpace.lg),
              LayoutBuilder(builder: (context, c) {
                final wide = c.maxWidth >= NkwaBreakpoint.lg;
                final charts = [
                  _ChartCard(vm, 'visits', 'OPD visits per day', d,
                      chart: NkwaBarChart(labels: _labels(d), series: [ChartSeries('Visits', [for (final x in d.days) x.visits.toDouble()])],
                          format: (v) => v.toStringAsFixed(0)),
                      columns: const ['Visits'], row: (x) => ['${x.visits}']),
                  _ChartCard(vm, 'revenue', 'Billed per day', d,
                      chart: NkwaBarChart(labels: _labels(d), series: [
                        ChartSeries('Cash / MoMo', [for (final x in d.days) x.cash.value / 100]),
                        ChartSeries('NHIS', [for (final x in d.days) x.nhis.value / 100]),
                      ], format: (v) => 'GH₵${v.toStringAsFixed(0)}'),
                      columns: const ['Cash / MoMo', 'NHIS', 'Collected'], row: (x) => [x.cash.cedis, x.nhis.cedis, x.paid.cedis]),
                  _ChartCard(vm, 'wait', 'Median OPD wait (minutes)', d,
                      chart: NkwaLineChart(labels: _labels(d), series: [ChartSeries('Median wait', [for (final x in d.days) x.medianWaitMin])],
                          format: (v) => '${v.toStringAsFixed(0)} min', target: 25, targetLabel: 'PRD target'),
                      columns: const ['Median wait'], row: (x) => [x.medianWaitMin == null ? '—' : '${x.medianWaitMin} min']),
                ];
                return wide
                    ? Wrap(spacing: NkwaSpace.md, runSpacing: NkwaSpace.md, children: [
                        for (final ch in charts) SizedBox(width: (c.maxWidth - NkwaSpace.md) / 2, child: ch),
                      ])
                    : Column(children: [for (final ch in charts) ...[ch, const SizedBox(height: NkwaSpace.md)]]);
              }),
            ],
          ]);
        },
      );

  static List<String> _labels(DashboardData d) => [for (final x in d.days) '${x.date.day}/${x.date.month}'];

  Future<void> _dhims2(BuildContext context, DashboardViewModel vm) async {
    final now = DateTime.now();
    final period = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    final r = await vm.morbidity(period);
    if (!context.mounted) return;
    final text = switch (r) { Ok(:final value) => value, Err(:final failure) => failure.message };
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('DHIMS2 OPD morbidity · $period'),
        content: SizedBox(
          width: 640,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Diagnoses by GHS age band and sex, ready to enter or import into DHIMS2.'),
            const SizedBox(height: NkwaSpace.md),
            Container(
              constraints: const BoxConstraints(maxHeight: 260),
              padding: const EdgeInsets.all(NkwaSpace.s3),
              decoration: BoxDecoration(color: c.ui.surface, borderRadius: BorderRadius.circular(NkwaRadius.md)),
              child: SingleChildScrollView(scrollDirection: Axis.horizontal,
                  child: SelectableText(text, style: const TextStyle(fontFamily: 'monospace', fontSize: 12))),
            ),
          ]),
        ),
        actions: [
          TextButton.icon(onPressed: () => Clipboard.setData(ClipboardData(text: text)), icon: const Icon(Icons.copy), label: const Text('Copy CSV')),
          FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Done')),
        ],
      ),
    );
  }
}

class _TargetTile extends StatelessWidget {
  const _TargetTile(this.t);
  final KpiTarget t;

  @override
  Widget build(BuildContext context) {
    final tx = Theme.of(context).textTheme;
    final (label, tone, icon) = switch (t.met) {
      true => ('Met', PillTone.success, Icons.check_circle_outline),
      false => ('Missed', PillTone.critical, Icons.error_outline),
      null => ('No data yet', PillTone.neutral, Icons.hourglass_empty),
    };
    return SizedBox(
      width: 220,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(NkwaSpace.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t.label, style: tx.labelMedium?.copyWith(color: context.ui.mutedForeground)),
            const SizedBox(height: NkwaSpace.xs),
            Text(t.valueText, style: tx.headlineMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
            const SizedBox(height: NkwaSpace.xs),
            Row(children: [
              Expanded(child: Text('Target ${t.goalText}', style: tx.bodySmall)),
              StatusPill(label, tone: tone, icon: icon),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile(this.label, this.value, this.hint);
  final String label, value, hint;

  @override
  Widget build(BuildContext context) {
    final tx = Theme.of(context).textTheme;
    return SizedBox(
      width: 220,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(NkwaSpace.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: tx.labelMedium?.copyWith(color: context.ui.mutedForeground)),
            const SizedBox(height: NkwaSpace.xs),
            Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: tx.headlineSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
            Text(hint, maxLines: 1, overflow: TextOverflow.ellipsis, style: tx.bodySmall),
          ]),
        ),
      ),
    );
  }
}

class _ChartCard extends StatelessWidget {
  const _ChartCard(this.vm, this.id, this.title, this.d, {required this.chart, required this.columns, required this.row});
  final DashboardViewModel vm;
  final String id, title;
  final DashboardData d;
  final Widget chart;
  final List<String> columns;
  final List<String> Function(DayStat) row;

  @override
  Widget build(BuildContext context) {
    final asTable = vm.tables.contains(id);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(NkwaSpace.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
            TextButton.icon(
              onPressed: () => vm.toggleTable(id),
              icon: Icon(asTable ? Icons.bar_chart : Icons.table_rows_outlined, size: 18),
              label: Text(asTable ? 'Chart' : 'Table'),
            ),
          ]),
          const SizedBox(height: NkwaSpace.sm),
          if (!asTable)
            chart
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                headingRowHeight: 36,
                dataRowMinHeight: 32,
                dataRowMaxHeight: 36,
                columns: [const DataColumn(label: Text('Date')), for (final c in columns) DataColumn(label: Text(c), numeric: true)],
                rows: [
                  for (final x in d.days)
                    DataRow(cells: [DataCell(Text('${x.date.day}/${x.date.month}')), for (final v in row(x)) DataCell(Text(v))]),
                ],
              ),
            ),
        ]),
      ),
    );
  }
}
