import 'package:flutter/material.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import '../../app/app_scope.dart';
import 'lab_view_model.dart';

class LabView extends StatelessWidget {
  const LabView({super.key});

  @override
  Widget build(BuildContext context) => ViewModelBuilder<LabViewModel>(
        create: (c) => LabViewModel(AppScope.of(c).lab)..load(),
        builder: (context, vm) {
          final wide = MediaQuery.sizeOf(context).width >= NkwaBreakpoint.lg;
          final list = _Worklist(vm);
          final detail = vm.state.selected == null
              ? const Card(child: EmptyState(icon: Icons.biotech_outlined, title: 'Select a test from the worklist'))
              : _Bench(vm);
          return Padding(
            padding: const EdgeInsets.all(NkwaSpace.lg),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              PageHeader(
                title: 'Laboratory',
                description: 'Collect, result, verify. Critical values alert the ordering doctor immediately.',
                actions: [IconButton(onPressed: vm.refresh, icon: const Icon(Icons.refresh), tooltip: 'Refresh')],
              ),
              Expanded(
                child: wide
                    ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        SizedBox(width: 380, child: list),
                        const SizedBox(width: NkwaSpace.md),
                        Expanded(child: SingleChildScrollView(child: detail)),
                      ])
                    : vm.state.selected == null
                        ? list
                        : ListView(children: [
                            TextButton.icon(onPressed: vm.clearSelection, icon: const Icon(Icons.arrow_back), label: const Text('Worklist')),
                            detail,
                          ]),
              ),
            ]),
          );
        },
      );
}

Future<void> _showOutcome(BuildContext context, Future<String?> action) async {
  final message = await action;
  if (message != null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}

class _Worklist extends StatelessWidget {
  const _Worklist(this.vm);
  final LabViewModel vm;

  @override
  Widget build(BuildContext context) {
    const groups = [('ordered', 'To collect'), ('in_progress', 'In progress'), ('completed', 'Verified today')];
    return Card(
      child: vm.state.items.isEmpty
          ? const EmptyState(icon: Icons.task_alt, title: 'No lab work waiting')
          : ListView(children: [
              for (final (status, label) in groups)
                if (vm.byStatus(status) case final rows when rows.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(NkwaSpace.md, NkwaSpace.md, NkwaSpace.md, NkwaSpace.xs),
                    child: SectionHeader('$label · ${rows.length}'),
                  ),
                  for (final i in rows)
                    ListTile(
                      selected: vm.state.selected?.orderId == i.orderId,
                      onTap: () => vm.select(i),
                      leading: i.critical
                          ? Icon(Icons.warning_amber_rounded, color: context.ui.danger)
                          : Icon(Icons.science_outlined, color: context.ui.mutedForeground),
                      title: Text(i.test),
                      subtitle: Text('${i.patientName} · ${i.mrn}${i.accession != null ? ' · ${i.accession}' : ''}'),
                      trailing: status == 'in_progress' ? Text('${i.resulted}/${i.analytes}') : null,
                    ),
                ],
            ]),
    );
  }
}

class _Bench extends StatelessWidget {
  const _Bench(this.vm);
  final LabViewModel vm;

  @override
  Widget build(BuildContext context) {
    final i = vm.state.selected!;
    final r = vm.state.report;
    final t = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(NkwaSpace.lg),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(i.test, style: t.titleLarge),
                Text('${i.patientName} · ${i.mrn}', style: t.bodyMedium),
              ]),
            ),
            if (r?.accession case final acc?) StatusPill(acc, icon: Icons.qr_code_2),
          ]),
          const SizedBox(height: NkwaSpace.lg),
          if (vm.state.failure case final f?) ...[
            Text(f.message, style: TextStyle(color: context.ui.danger)),
            const SizedBox(height: NkwaSpace.md),
          ],
          if (r == null)
            const Center(child: CircularProgressIndicator())
          else if (r.status == 'ordered')
            EmptyState(
              icon: Icons.bloodtype_outlined,
              title: 'Sample not collected yet',
              message: 'Collecting assigns the accession number to print on the tube label.',
              action: FilledButton.icon(
                onPressed: vm.state.busy ? null : () => _showOutcome(context, vm.collect()),
                icon: const Icon(Icons.qr_code_2),
                label: const Text('Collect sample'),
              ),
            )
          else ...[
            for (final l in r.lines) _ResultRow(vm, l, readOnly: r.verified),
            const SizedBox(height: NkwaSpace.lg),
            if (r.verified)
              Row(children: [
                Icon(Icons.verified, color: context.ui.success),
                const SizedBox(width: NkwaSpace.sm),
                const Text('Verified and released to the doctor'),
              ])
            else
              Wrap(spacing: NkwaSpace.sm, runSpacing: NkwaSpace.sm, alignment: WrapAlignment.end, children: [
                OutlinedButton(onPressed: vm.state.busy ? null : () => _showOutcome(context, vm.saveResults()), child: const Text('Save results')),
                FilledButton.icon(
                  onPressed: vm.state.busy || r.lines.any((l) => l.value == null) ? null : () => _showOutcome(context, vm.verify()),
                  icon: const Icon(Icons.verified_outlined),
                  label: const Text('Verify & release'),
                ),
              ]),
            if (!r.verified)
              Padding(
                padding: const EdgeInsets.only(top: NkwaSpace.sm),
                child: Text('Verification must be done by a different person from who entered the results.',
                    style: t.bodySmall, textAlign: TextAlign.right),
              ),
          ],
        ]),
      ),
    );
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow(this.vm, this.l, {required this.readOnly});
  final LabViewModel vm;
  final LabLine l;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final f = l.flag;
    final tone = f == null
        ? null
        : f.critical
            ? PillTone.critical
            : f.abnormal
                ? PillTone.warning
                : PillTone.success;
    final input = l.isChoice
        ? DropdownButtonFormField<String>(
            key: ValueKey('${vm.state.selected?.orderId}/${l.analyteId}'),
            initialValue: vm.state.drafts[l.analyteId],
            decoration: InputDecoration(labelText: l.name),
            items: [for (final c in l.choices) DropdownMenuItem(value: c, child: Text(c))],
            onChanged: readOnly ? null : (v) => vm.setDraft(l.analyteId, v ?? ''),
          )
        : TextFormField(
            key: ValueKey('${vm.state.selected?.orderId}/${l.analyteId}'),
            initialValue: vm.state.drafts[l.analyteId],
            enabled: !readOnly,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: l.name, suffixText: l.unit),
            onChanged: (v) => vm.setDraft(l.analyteId, v),
          );
    return Padding(
      padding: const EdgeInsets.only(bottom: NkwaSpace.s3),
      child: Row(children: [
        Expanded(flex: 3, child: input),
        const SizedBox(width: NkwaSpace.md),
        Expanded(
          flex: 2,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (l.refRange != null) Text('Ref ${l.refRange}', style: Theme.of(context).textTheme.bodySmall),
            if (f != null && tone != null) ...[const SizedBox(height: 2), StatusPill(f.label, tone: tone)],
          ]),
        ),
      ]),
    );
  }
}
