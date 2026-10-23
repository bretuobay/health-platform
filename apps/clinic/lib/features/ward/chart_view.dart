import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import '../../app/app_scope.dart';
import '../privacy/break_glass.dart';
import 'ward_view_models.dart';

/// Bedside chart, tablet-first: medication rounds on the left, discharge on the right.
class ChartView extends StatelessWidget {
  const ChartView({super.key, required this.admissionId});
  final String admissionId;

  @override
  Widget build(BuildContext context) => ViewModelBuilder<ChartViewModel>(
        create: (c) => ChartViewModel(admissionId, AppScope.of(c).ipd)..load(),
        builder: (context, vm) {
          final c = vm.state.chart;
          if (c == null) {
            return switch (vm.state.failure) {
              null => const Center(child: CircularProgressIndicator()),
              BreakGlassRequired(:final patientId) => Padding(
                  padding: const EdgeInsets.all(NkwaSpace.lg),
                  child: BreakGlassPanel(patientId: patientId, onGranted: vm.refresh)),
              final f => EmptyState(icon: Icons.error_outline, title: 'Could not load chart', message: f.message),
            };
          }
          final wide = MediaQuery.sizeOf(context).width >= NkwaBreakpoint.lg;
          final mar = _Mar(vm);
          final discharge = _DischargePanel(vm);
          return ListView(padding: const EdgeInsets.all(NkwaSpace.lg), children: [
            _Header(vm, c),
            const SizedBox(height: NkwaSpace.md),
            if (vm.state.failure case final f?) ...[
              Text(f.message, style: TextStyle(color: context.ui.danger)),
              const SizedBox(height: NkwaSpace.sm),
            ],
            if (wide)
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(flex: 3, child: mar),
                const SizedBox(width: NkwaSpace.md),
                Expanded(flex: 2, child: discharge),
              ])
            else ...[mar, const SizedBox(height: NkwaSpace.md), discharge],
          ]);
        },
      );
}

Future<void> _showOutcome(BuildContext context, Future<ChartOutcome> action) async {
  final outcome = await action;
  if (outcome.message != null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(outcome.message!)));
  }
}

class _Header extends StatelessWidget {
  const _Header(this.vm, this.c);
  final ChartViewModel vm;
  final Chart c;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final profile = AppScope.of(context).profile;
    final day = DateTime.now().difference(c.admittedAt).inDays + 1;
    final notes = profile.can('encounter:write')
        ? OutlinedButton.icon(
            onPressed: () => context.go('/consult/${c.encounterId}'),
            icon: const Icon(Icons.edit_note),
            label: const Text('Notes, vitals & orders'),
          )
        : null;
    final narrow = MediaQuery.sizeOf(context).width < NkwaBreakpoint.md;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(NkwaSpace.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            IconButton(onPressed: () => context.go('/ward'), icon: const Icon(Icons.arrow_back), tooltip: 'Ward round'),
            const SizedBox(width: NkwaSpace.sm),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.patientName, style: t.titleLarge),
                Text('${c.mrn} · ${c.ward} ${c.bed} · day $day · ${c.reason}', style: t.bodyMedium),
              ]),
            ),
            if (notes != null && !narrow) notes,
          ]),
          if (notes != null && narrow) Padding(padding: const EdgeInsets.only(top: NkwaSpace.sm), child: notes),
        ]),
      ),
    );
  }
}

class _Mar extends StatelessWidget {
  const _Mar(this.vm);
  final ChartViewModel vm;

  Future<void> _withReason(BuildContext context, Dose d, DoseStatus s) async {
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('${s == DoseStatus.held ? 'Hold' : 'Refused'}: ${d.drug}'),
        content: TextField(
          controller: note,
          autofocus: true,
          decoration: InputDecoration(labelText: s == DoseStatus.held ? 'Why is it held? (e.g. NPO, BP low)' : 'What did the patient say?'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, note.text.trim().isNotEmpty), child: const Text('Record')),
        ],
      ),
    );
    if (ok == true && context.mounted) {
      await _showOutcome(context, vm.record(d, s, note: note.text.trim()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final rounds = vm.rounds;
    final canGive = AppScope.of(context).profile.can('ipd:mar');
    final now = DateTime.now();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(NkwaSpace.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Medication rounds (MAR)', style: t.titleMedium),
          Text('Last 24 h and next 24 h', style: t.bodySmall),
          const SizedBox(height: NkwaSpace.md),
          if (rounds.isEmpty)
            const EmptyState(icon: Icons.medication_outlined, title: 'No scheduled medicines',
                message: 'Inpatient prescriptions with a frequency appear here as rounds.'),
          for (final MapEntry(key: time, value: doses) in rounds.entries) ...[
            Padding(
              padding: const EdgeInsets.only(top: NkwaSpace.sm, bottom: NkwaSpace.xs),
              child: Row(children: [
                Icon(Icons.schedule, size: 16, color: context.ui.mutedForeground),
                const SizedBox(width: NkwaSpace.xs),
                Text(
                  '${MaterialLocalizations.of(context).formatShortDate(time.toLocal())} · ${TimeOfDay.fromDateTime(time.toLocal()).format(context)}',
                  style: t.titleSmall?.copyWith(color: time.isBefore(now) ? null : context.ui.mutedForeground),
                ),
              ]),
            ),
            for (final d in doses)
              Container(
                margin: const EdgeInsets.only(bottom: NkwaSpace.xs),
                padding: const EdgeInsets.symmetric(horizontal: NkwaSpace.s3, vertical: NkwaSpace.sm),
                decoration: BoxDecoration(
                  color: d.overdue ? context.ui.dangerSubtle : context.ui.background,
                  borderRadius: BorderRadius.circular(NkwaRadius.md),
                  border: Border.all(color: d.overdue ? context.ui.danger.withValues(alpha: .3) : context.ui.border),
                ),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(d.drug, style: t.labelLarge),
                      Text([d.frequency, if (d.instructions != null) d.instructions!, if (d.note != null) 'note: ${d.note}'].join(' · '),
                          style: t.bodySmall),
                    ]),
                  ),
                  if (d.status == DoseStatus.due && canGive) ...[
                    if (d.overdue) const Padding(padding: EdgeInsets.only(right: NkwaSpace.sm), child: StatusPill('Overdue', tone: PillTone.critical)),
                    PopupMenuButton<DoseStatus>(
                      tooltip: 'Hold or refused',
                      onSelected: (s) => _withReason(context, d, s),
                      itemBuilder: (_) => const [
                        PopupMenuItem(value: DoseStatus.held, child: Text('Hold…')),
                        PopupMenuItem(value: DoseStatus.refused, child: Text('Refused…')),
                      ],
                      icon: const Icon(Icons.more_horiz), // IconButton theme: 44 px target
                    ),
                    FilledButton(
                      onPressed: vm.state.busy || d.dueAt.isAfter(now.add(const Duration(hours: 1))) ? null : () => _showOutcome(context, vm.record(d, DoseStatus.given)),
                      child: const Text('Given'),
                    ),
                  ] else
                    StatusPill(d.status.name,
                        tone: switch (d.status) {
                          DoseStatus.given => PillTone.success,
                          DoseStatus.held || DoseStatus.refused => PillTone.warning,
                          DoseStatus.missed => PillTone.critical,
                          DoseStatus.due => PillTone.neutral,
                        }),
                ]),
              ),
          ],
        ]),
      ),
    );
  }
}

class _DischargePanel extends StatelessWidget {
  const _DischargePanel(this.vm);
  final ChartViewModel vm;

  Future<void> _editSummary(BuildContext context, DischargeState d) async {
    const fields = {
      'diagnoses': 'Diagnoses',
      'keyResults': 'Key results',
      'treatment': 'Treatment given',
      'dischargeMedication': 'Discharge medication',
      'followUp': 'Follow-up',
    };
    final c = {for (final k in fields.keys) k: TextEditingController(text: d.summary[k] ?? '')};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discharge summary'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('Pre-filled from the record. Edit, then sign.', style: Theme.of(ctx).textTheme.bodySmall),
              const SizedBox(height: NkwaSpace.md),
              for (final e in fields.entries) ...[
                TextField(controller: c[e.key], minLines: 1, maxLines: 4, decoration: InputDecoration(labelText: e.value)),
                const SizedBox(height: NkwaSpace.s3),
              ],
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Sign summary')),
        ],
      ),
    );
    if (ok == true) {
      if (!context.mounted) return;
      await _showOutcome(context, vm.sign({...d.summary, for (final e in c.entries) e.key: e.value.text.trim()}));
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = vm.state.discharge;
    final t = Theme.of(context).textTheme;
    final profile = AppScope.of(context).profile;
    if (d == null) return const SizedBox.shrink();
    if (d.done) {
      return Card(child: Padding(padding: const EdgeInsets.all(NkwaSpace.lg), child: Row(children: [
        Icon(Icons.check_circle, color: context.ui.success),
        const SizedBox(width: NkwaSpace.sm),
        const Expanded(child: Text('Discharged. The bed has been sent for cleaning.')),
      ])));
    }
    Widget item(bool done, String label, {Widget? action}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: NkwaSpace.xs),
          child: Row(children: [
            Icon(done ? Icons.check_circle : Icons.radio_button_unchecked, size: 20,
                color: done ? context.ui.success : context.ui.mutedForeground),
            const SizedBox(width: NkwaSpace.sm),
            Expanded(child: Text(label, style: t.bodyLarge?.copyWith(decoration: done ? TextDecoration.lineThrough : null))),
            if (!done && action != null) action,
          ]),
        );
    final elapsed = d.startedAt == null ? null : DateTime.now().difference(d.startedAt!).inMinutes;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(NkwaSpace.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('Discharge', style: t.titleMedium)),
            if (elapsed != null)
              StatusPill('$elapsed min of 90', tone: elapsed <= 60 ? PillTone.success : elapsed <= 90 ? PillTone.warning : PillTone.critical,
                  icon: Icons.timer_outlined),
          ]),
          const SizedBox(height: NkwaSpace.sm),
          if (!d.started)
            profile.can('ipd:discharge')
                ? FilledButton.icon(
                    onPressed: vm.state.busy ? null : () => _showOutcome(context, vm.startDischarge()),
                    icon: const Icon(Icons.logout),
                    label: const Text('Start discharge'),
                  )
                : Text('A doctor starts the discharge.', style: t.bodyMedium)
          else ...[
            item(d.diagnosed, 'Diagnosis recorded',
                action: profile.can('encounter:write')
                    ? TextButton(onPressed: () => context.go('/consult/${vm.state.chart!.encounterId}'), child: const Text('Add'))
                    : null),
            item(d.signed, 'Discharge summary signed',
                action: profile.can('ipd:discharge') ? TextButton(onPressed: () => _editSummary(context, d), child: const Text('Review & sign')) : null),
            item(d.takeHomeDone, 'Take-home medicines handed over',
                action: TextButton(onPressed: vm.state.busy ? null : () => _showOutcome(context, vm.takeHome()), child: const Text('Done'))),
            item(d.billSettled, d.billSettled ? 'Bill settled' : 'Bill: ${Pesewas(d.balancePesewas).cedis} outstanding',
                action: TextButton(onPressed: vm.refresh, child: const Text('Check'))),
            const SizedBox(height: NkwaSpace.md),
            FilledButton.icon(
              onPressed: vm.state.busy || d.missing.isNotEmpty ? null : () => _showOutcome(context, vm.complete()),
              icon: const Icon(Icons.task_alt),
              label: const Text('Complete discharge'),
            ),
          ],
        ]),
      ),
    );
  }
}
