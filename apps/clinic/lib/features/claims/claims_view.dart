import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import '../../app/app_scope.dart';
import 'claims_view_model.dart';

PillTone _tone(ClaimStatus s) => switch (s) {
      ClaimStatus.draft => PillTone.warning,
      ClaimStatus.ready => PillTone.info,
      ClaimStatus.submitted => PillTone.neutral,
      ClaimStatus.accepted || ClaimStatus.paid => PillTone.success,
      ClaimStatus.rejected => PillTone.critical,
    };

String _label(ClaimStatus s) => switch (s) {
      ClaimStatus.draft => 'Needs fixing',
      ClaimStatus.ready => 'Ready',
      ClaimStatus.submitted => 'Submitted',
      ClaimStatus.accepted => 'Accepted',
      ClaimStatus.rejected => 'Rejected',
      ClaimStatus.paid => 'Paid',
    };

class ClaimsView extends StatelessWidget {
  const ClaimsView({super.key});

  @override
  Widget build(BuildContext context) => ViewModelBuilder<ClaimsViewModel>(
        create: (c) => ClaimsViewModel(AppScope.of(c).claims)..load(),
        builder: (context, vm) {
          final wide = MediaQuery.sizeOf(context).width >= NkwaBreakpoint.lg;
          final list = _List(vm);
          final detail = vm.state.selected == null
              ? const Card(child: EmptyState(icon: Icons.assignment_outlined, title: 'Select a claim',
                  message: 'Claims are created automatically when an NHIS consultation is finished.'))
              : _Detail(vm);
          return Padding(
            padding: const EdgeInsets.all(NkwaSpace.lg),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              PageHeader(
                title: 'NHIS claims',
                description: 'Fix issues before submission, export the monthly batch, record NHIA\'s response.',
                actions: [
                  FilledButton.icon(
                    onPressed: vm.state.busy || vm.count(ClaimStatus.ready) == 0 ? null : () => _export(context, vm),
                    icon: const Icon(Icons.upload_file),
                    label: Text('Export ${vm.period} (${vm.count(ClaimStatus.ready)} · ${vm.readyTotal.cedis})'),
                  ),
                ],
              ),
              if (vm.state.failure case final f?) ...[
                Text(f.message, style: TextStyle(color: context.ui.danger)),
                const SizedBox(height: NkwaSpace.sm),
              ],
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  ChoiceChip(label: Text('All (${vm.state.claims.length})'), selected: vm.state.filter == null, onSelected: (_) => vm.setFilter(null)),
                  for (final s in ClaimStatus.values) ...[
                    const SizedBox(width: NkwaSpace.sm),
                    ChoiceChip(label: Text('${_label(s)} (${vm.count(s)})'), selected: vm.state.filter == s, onSelected: (_) => vm.setFilter(s)),
                  ],
                ]),
              ),
              const SizedBox(height: NkwaSpace.md),
              Expanded(
                child: wide
                    ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        SizedBox(width: 400, child: list),
                        const SizedBox(width: NkwaSpace.md),
                        Expanded(child: SingleChildScrollView(child: detail)),
                      ])
                    : vm.state.selected == null
                        ? list
                        : ListView(children: [
                            TextButton.icon(onPressed: vm.clearSelection, icon: const Icon(Icons.arrow_back), label: const Text('All claims')),
                            detail,
                          ]),
              ),
            ]),
          );
        },
      );

  Future<void> _export(BuildContext context, ClaimsViewModel vm) async {
    await _showOutcome(context, vm.export());
    final csv = vm.state.lastExport;
    if (csv == null || !context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Batch ${vm.period}'),
        content: SizedBox(
          width: 640,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('CSV interim format. Upload to the NHIA portal; native claim-it integration is pending the NHIA spec.'),
            const SizedBox(height: NkwaSpace.md),
            Container(
              constraints: const BoxConstraints(maxHeight: 260),
              padding: const EdgeInsets.all(NkwaSpace.s3),
              decoration: BoxDecoration(color: c.ui.background, border: Border.all(color: c.ui.border), borderRadius: BorderRadius.circular(NkwaRadius.md)),
              child: SingleChildScrollView(child: SelectableText(csv, style: const TextStyle(fontFamily: 'monospace', fontSize: 12))),
            ),
          ]),
        ),
        actions: [
          TextButton.icon(
            onPressed: () => Clipboard.setData(ClipboardData(text: csv)),
            icon: const Icon(Icons.copy),
            label: const Text('Copy CSV'),
          ),
          FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Done')),
        ],
      ),
    );
  }
}

Future<void> _showOutcome(BuildContext context, Future<String?> action) async {
  final message = await action;
  if (message != null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}

class _List extends StatelessWidget {
  const _List(this.vm);
  final ClaimsViewModel vm;

  @override
  Widget build(BuildContext context) {
    final rows = vm.visible;
    if (rows.isEmpty) return const Card(child: EmptyState(icon: Icons.inbox_outlined, title: 'No claims here'));
    return Card(
      child: ListView.separated(
        itemCount: rows.length,
        separatorBuilder: (_, __) => const Divider(),
        itemBuilder: (context, i) {
          final c = rows[i];
          return ListTile(
            selected: vm.state.selected?.id == c.id,
            onTap: () => vm.select(c),
            title: Text(c.patientName),
            subtitle: Text('${c.nhisNumber} · ${MaterialLocalizations.of(context).formatShortDate(c.attendedOn)}'
                '${c.issues.isNotEmpty ? ' · ${c.issues.length} issue(s)' : ''}'),
            trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(c.total.cedis),
              const SizedBox(height: 2),
              StatusPill(_label(c.status), tone: _tone(c.status)),
            ]),
          );
        },
      ),
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail(this.vm);
  final ClaimsViewModel vm;

  Future<void> _reject(BuildContext context) async {
    String? code;
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Record rejection'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              decoration: const InputDecoration(labelText: 'Reason code'),
              items: [for (final e in vm.state.reasons.entries) DropdownMenuItem(value: e.key, child: Text('${e.key} · ${e.value}'))],
              onChanged: (v) => set(() => code = v),
            ),
            const SizedBox(height: NkwaSpace.s3),
            TextField(controller: note, decoration: const InputDecoration(labelText: 'Note from NHIA (optional)')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => code == null ? null : Navigator.pop(c, true), child: const Text('Mark rejected')),
          ],
        ),
      ),
    );
    if (ok == true && context.mounted) {
      await _showOutcome(context,
          vm.outcome(ClaimStatus.rejected, code: code, note: note.text.trim().isEmpty ? null : note.text.trim()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = vm.state.selected!;
    final t = Theme.of(context).textTheme;
    final editable = c.status == ClaimStatus.draft || c.status == ClaimStatus.ready || c.status == ClaimStatus.rejected;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(NkwaSpace.lg),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c.patientName, style: t.titleLarge),
                Text('NHIS ${c.nhisNumber} · Dx ${c.diagnoses.isEmpty ? '—' : c.diagnoses.join(', ')}', style: t.bodyMedium),
              ]),
            ),
            StatusPill(_label(c.status), tone: _tone(c.status)),
          ]),
          if (c.status == ClaimStatus.rejected && c.rejectionCode != null) ...[
            const SizedBox(height: NkwaSpace.md),
            _AlertStrip(
              color: context.ui.danger,
              text: 'Rejected ${c.rejectionCode}: ${vm.state.reasons[c.rejectionCode] ?? ''}${c.rejectionNote != null ? ' · ${c.rejectionNote}' : ''}',
            ),
          ],
          if (c.issues.isNotEmpty) ...[
            const SizedBox(height: NkwaSpace.md),
            const SectionHeader('Fix before submitting', style: SectionStyle.heading),
            for (final i in c.issues)
              Padding(
                padding: const EdgeInsets.only(bottom: NkwaSpace.xs),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(Icons.error_outline, size: 18, color: context.ui.warning),
                  const SizedBox(width: NkwaSpace.sm),
                  Expanded(child: Text(i)),
                ]),
              ),
          ],
          const SizedBox(height: NkwaSpace.md),
          const Divider(),
          for (final l in c.lines)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: NkwaSpace.sm),
              child: Row(children: [
                SizedBox(
                  width: 96,
                  child: Text(l.nhisCode ?? 'no code',
                      style: TextStyle(fontWeight: FontWeight.w600, color: l.nhisCode == null ? context.ui.warning : null)),
                ),
                Expanded(child: Text('${l.description}${l.quantity > 1 ? ' × ${l.quantity}' : ''}')),
                Text(l.amount.cedis),
              ]),
            ),
          const Divider(),
          Row(children: [Expanded(child: Text('Claim total', style: t.titleMedium)), Text(c.total.cedis, style: t.titleMedium)]),
          const SizedBox(height: NkwaSpace.lg),
          Wrap(spacing: NkwaSpace.sm, runSpacing: NkwaSpace.sm, alignment: WrapAlignment.end, children: [
            if (editable)
              OutlinedButton.icon(onPressed: vm.state.busy ? null : () => _showOutcome(context, vm.revalidate()), icon: const Icon(Icons.refresh), label: const Text('Re-check')),
            if (c.status == ClaimStatus.submitted) ...[
              OutlinedButton(onPressed: vm.state.busy ? null : () => _reject(context), child: const Text('Rejected…')),
              FilledButton(onPressed: vm.state.busy ? null : () => _showOutcome(context, vm.outcome(ClaimStatus.accepted)), child: const Text('Accepted')),
            ],
            if (c.status == ClaimStatus.accepted)
              FilledButton(onPressed: vm.state.busy ? null : () => _showOutcome(context, vm.outcome(ClaimStatus.paid)), child: const Text('Mark paid')),
          ]),
        ]),
      ),
    );
  }
}

/// Inline alert strip (Baobab Alert, danger tone).
class _AlertStrip extends StatelessWidget {
  const _AlertStrip({required this.color, required this.text});
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(NkwaSpace.s3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .08),
          borderRadius: BorderRadius.circular(NkwaRadius.md),
          border: Border.all(color: color.withValues(alpha: .2)),
        ),
        child: Text(text, style: TextStyle(color: color)),
      );
}
