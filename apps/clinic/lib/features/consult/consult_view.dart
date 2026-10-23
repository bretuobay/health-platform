import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import '../../app/app_scope.dart';
import '../privacy/break_glass.dart';
import 'consult_view_model.dart';

/// OPD consultation. Two columns on tablets (assessment left, plan right),
/// one column on phones. Each card saves independently, so nothing is lost
/// if the doctor is called away mid-consult.
class ConsultView extends StatelessWidget {
  const ConsultView({super.key, required this.encounterId});
  final String encounterId;

  @override
  Widget build(BuildContext context) => ViewModelBuilder<ConsultViewModel>(
        create: (c) => ConsultViewModel(encounterId, AppScope.of(c).encounters, AppScope.of(c).patients, ipd: AppScope.of(c).ipd)..load(),
        builder: (context, vm) {
          final s = vm.state.summary;
          if (s == null) {
            return switch (vm.state.failure) {
              null => const Center(child: CircularProgressIndicator()),
              BreakGlassRequired(:final patientId) => Padding(
                  padding: const EdgeInsets.all(NkwaSpace.lg),
                  child: BreakGlassPanel(patientId: patientId, onGranted: vm.load)),
              final f => EmptyState(icon: Icons.error_outline, title: 'Could not load consultation', message: f.message),
            };
          }
          final wide = MediaQuery.sizeOf(context).width >= NkwaBreakpoint.lg;
          final left = [_VitalsCard(vm), _DiagnosesCard(vm)];
          final right = [_NoteCard(vm), _OrdersCard(vm)];
          Widget column(List<Widget> cards) => Column(children: [
                for (final c in cards) ...[c, const SizedBox(height: NkwaSpace.md)],
              ]);
          return ListView(padding: const EdgeInsets.all(NkwaSpace.lg), children: [
            _PatientBanner(vm),
            const SizedBox(height: NkwaSpace.md),
            if (vm.state.failure case final f?) ...[
              Text(f.message, style: TextStyle(color: context.ui.danger)),
              const SizedBox(height: NkwaSpace.md),
            ],
            if (wide)
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: column(left)),
                const SizedBox(width: NkwaSpace.md),
                Expanded(child: column(right)),
              ])
            else
              column([...left, ...right]),
            _FinishBar(vm),
          ]);
        },
      );

}

Future<ConsultOutcome> _handleOutcome(BuildContext context, ConsultViewModel vm, Future<ConsultOutcome> action) async {
  final outcome = await action;
  if (!context.mounted) return outcome;
  if (outcome.message != null) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(outcome.message!)));
  }
  if (outcome.alert != null) await _showAlertDialog(context, vm, outcome.alert!);
  return outcome;
}

Future<void> _showAlertDialog(BuildContext context, ConsultViewModel vm, PendingAlert p) async {
  final reason = TextEditingController();
  final allergy = p.kind == AlertKind.allergy;
  final ok = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (c) => AlertDialog(
      icon: Icon(Icons.warning_amber_rounded, color: allergy ? c.ui.danger : c.ui.warning, size: 32),
      title: Text(allergy ? 'Allergy alert' : 'Drug interaction'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(p.message),
          for (final d in p.details)
            Padding(padding: const EdgeInsets.only(top: NkwaSpace.sm), child: Text('• $d')),
          const SizedBox(height: NkwaSpace.md),
          TextField(
            controller: reason,
            maxLines: 2,
            decoration: InputDecoration(
                labelText: allergy ? 'Reason to override (recorded and audited)' : 'Clinical justification (recorded and audited)'),
          ),
        ]),
      ),
      actions: [
        FilledButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel order')),
        TextButton(
          onPressed: () => reason.text.trim().isEmpty ? null : Navigator.pop(c, true),
          child: Text(allergy ? 'Override and prescribe' : 'Prescribe anyway', style: TextStyle(color: c.ui.danger)),
        ),
      ],
    ),
  );
  if (!context.mounted) return;
  if (ok == true) {
    await _handleOutcome(context, vm, vm.overrideAlert(reason.text));
  } else {
    await _handleOutcome(context, vm, Future.value(vm.cancelAlert()));
  }
}

class _FinishBar extends StatelessWidget {
  const _FinishBar(this.vm);
  final ConsultViewModel vm;

  Future<void> _admit(BuildContext context) async {
    final beds = await vm.freeBeds();
    if (!context.mounted) return;
    final reason = TextEditingController(text: vm.state.summary!.diagnoses.firstOrNull?.title ?? '');
    String? bedId;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('Admit patient'),
          content: SizedBox(
            width: 460,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: reason, decoration: const InputDecoration(labelText: 'Reason for admission')),
              const SizedBox(height: NkwaSpace.md),
              if (beds.isEmpty)
                Text('No beds available. Check the bed board for beds being cleaned.', style: TextStyle(color: c.ui.danger))
              else
                DropdownButtonFormField<String>(
                  decoration: const InputDecoration(labelText: 'Bed'),
                  items: [
                    for (final (w, b) in beds)
                      DropdownMenuItem(value: b.id, child: Text('${w.name} · ${b.label} (${w.bedClass.replaceAll('_', ' ')})')),
                  ],
                  onChanged: (v) => set(() => bedId = v),
                ),
              const SizedBox(height: NkwaSpace.sm),
              Text('A deposit can be taken at billing. The ward is notified on the live bed board.',
                  style: Theme.of(c).textTheme.bodySmall),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () => bedId == null || reason.text.trim().isEmpty ? null : Navigator.pop(c, true),
              child: const Text('Admit'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && bedId != null) {
      final admissionId = await vm.admit(bedId!, reason.text.trim());
      if (admissionId != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Admitted')));
        context.go('/ward/$admissionId');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final open = vm.state.summary!.encounter.isOpen;
    final profile = AppScope.of(context).profile;
    if (vm.inpatient) {
      // Inpatient records close at discharge, from the bedside chart.
      return Row(children: [
        Expanded(child: Text('Inpatient record. Discharge from the bedside chart.', style: Theme.of(context).textTheme.bodySmall)),
        if (profile.can('ipd:ward'))
          OutlinedButton.icon(onPressed: () => context.go('/ward'), icon: const Icon(Icons.bed_outlined), label: const Text('Ward round')),
      ]);
    }
    if (!open) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(NkwaSpace.md),
          child: Row(children: [
            Icon(Icons.check_circle, color: context.ui.success),
            const SizedBox(width: NkwaSpace.sm),
            const Expanded(child: Text('Consultation finished. The patient can go to billing and pharmacy.')),
            FilledButton(onPressed: () => context.go('/worklist'), child: const Text('Next patient')),
          ]),
        ),
      );
    }
    return Wrap(spacing: NkwaSpace.sm, runSpacing: NkwaSpace.sm, alignment: WrapAlignment.end,
        crossAxisAlignment: WrapCrossAlignment.center, children: [
      Text(vm.canFinish ? 'Orders are on the bill automatically.' : 'Add a diagnosis to finish (required for NHIS claims).',
          style: Theme.of(context).textTheme.bodySmall),
      if (profile.can('ipd:admit'))
        OutlinedButton.icon(
          onPressed: vm.state.saving ? null : () => _admit(context),
          icon: const Icon(Icons.local_hotel_outlined),
          label: const Text('Admit patient'),
        ),
      FilledButton.icon(
        onPressed: vm.canFinish && !vm.state.saving ? () => _handleOutcome(context, vm, vm.finish()) : null,
        icon: const Icon(Icons.task_alt),
        label: const Text('Finish consultation'),
      ),
    ]);
  }
}

class _PatientBanner extends StatelessWidget {
  const _PatientBanner(this.vm);
  final ConsultViewModel vm;

  @override
  Widget build(BuildContext context) {
    final s = vm.state.summary!;
    final p = vm.state.patient;
    final t = Theme.of(context).textTheme;
    final ui = context.ui;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(NkwaSpace.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            IconButton(onPressed: () => context.go('/worklist'), icon: const Icon(Icons.arrow_back), tooltip: 'Back to worklist'),
            const SizedBox(width: NkwaSpace.sm),
            CircleAvatar(
              backgroundColor: ui.primarySubtle,
              child: Text(p?.givenName.characters.first ?? '?', style: TextStyle(color: ui.primary, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(width: NkwaSpace.s3),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p?.fullName ?? 'Patient', style: t.titleLarge),
                if (p != null)
                  Text('${p.mrn} · ${p.sex.name} · ${p.birthDateEstimated ? '~' : ''}${p.ageAt(DateTime.now())} yrs',
                      style: t.bodyMedium),
              ]),
            ),
            StatusPill(s.encounter.payer == Payer.nhis ? 'NHIS' : 'Cash',
                tone: s.encounter.payer == Payer.nhis ? PillTone.success : PillTone.neutral),
          ]),
          const SizedBox(height: NkwaSpace.s3),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: NkwaSpace.s3, vertical: NkwaSpace.sm),
            decoration: BoxDecoration(
              color: s.allergies.isEmpty ? ui.background : ui.dangerSubtle,
              borderRadius: BorderRadius.circular(NkwaRadius.md),
              border: Border.all(color: s.allergies.isEmpty ? ui.border : ui.danger.withValues(alpha: .2)),
            ),
            child: Row(children: [
              Icon(s.allergies.isEmpty ? Icons.check_circle_outline : Icons.warning_amber_rounded,
                  size: 18, color: s.allergies.isEmpty ? ui.mutedForeground : ui.danger),
              const SizedBox(width: NkwaSpace.sm),
              Expanded(
                child: Text(
                  s.allergies.isEmpty ? 'No known allergies recorded' : 'Allergies: ${s.allergies.join(', ')}',
                  style: t.labelLarge?.copyWith(color: s.allergies.isEmpty ? ui.mutedForeground : ui.danger),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Card with the web Card header/body split (border-b header, p-4 body).
class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child, this.trailing});
  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Card(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: NkwaSpace.md, vertical: NkwaSpace.s3),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: context.ui.border))),
            child: Row(children: [
              Expanded(child: Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.headlineSmall))),
              if (trailing != null) trailing!,
            ]),
          ),
          Padding(padding: const EdgeInsets.all(NkwaSpace.md), child: child),
        ]),
      );
}

class _VitalsCard extends StatefulWidget {
  const _VitalsCard(this.vm);
  final ConsultViewModel vm;

  @override
  State<_VitalsCard> createState() => _VitalsCardState();
}

class _VitalsCardState extends State<_VitalsCard> {
  final _c = {for (final k in ['sys', 'dia', 'pulse', 'temp', 'spo2', 'rr', 'wt']) k: TextEditingController()};

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  int? _i(String k) => int.tryParse(_c[k]!.text.trim());
  double? _d(String k) => double.tryParse(_c[k]!.text.trim());

  Future<void> _save() async {
    final outcome = await _handleOutcome(context, widget.vm, widget.vm.saveVitals(Vitals(systolic: _i('sys'), diastolic: _i('dia'), pulse: _i('pulse'),
        tempC: _d('temp'), spo2: _i('spo2'), respRate: _i('rr'), weightKg: _d('wt'))));
    if (!mounted) return;
    if (outcome.ok) {
      for (final c in _c.values) {
        c.clear();
      }
    }
  }

  Widget _field(String k, String label, String suffix, {bool decimal = false}) => SizedBox(
        width: 132,
        child: TextField(
          controller: _c[k],
          keyboardType: TextInputType.numberWithOptions(decimal: decimal),
          decoration: InputDecoration(labelText: label, suffixText: suffix),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final latest = widget.vm.state.summary!.latestVitals;
    final t = Theme.of(context).textTheme;
    return _Section(
      title: 'Vitals',
      trailing: latest?.recordedAt == null
          ? null
          : Text('Last: ${TimeOfDay.fromDateTime(latest!.recordedAt!.toLocal()).format(context)}', style: t.bodySmall),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (latest != null) ...[
          Wrap(spacing: NkwaSpace.lg, runSpacing: NkwaSpace.sm, children: [
            if (latest.systolic != null) _Reading('BP', '${latest.systolic}/${latest.diastolic}', 'mmHg'),
            if (latest.pulse != null) _Reading('Pulse', '${latest.pulse}', 'bpm'),
            if (latest.tempC != null) _Reading('Temp', '${latest.tempC}', '°C'),
            if (latest.spo2 != null) _Reading('SpO₂', '${latest.spo2}', '%'),
            if (latest.respRate != null) _Reading('RR', '${latest.respRate}', '/min'),
            if (latest.weightKg != null) _Reading('Weight', '${latest.weightKg}', 'kg'),
          ]),
          if (latest.flags.isNotEmpty) ...[
            const SizedBox(height: NkwaSpace.s3),
            Wrap(spacing: NkwaSpace.sm, runSpacing: NkwaSpace.sm, children: [
              for (final f in latest.flags)
                StatusPill(f.message,
                    tone: f.level == FlagLevel.critical ? PillTone.critical : PillTone.warning,
                    icon: Icons.warning_amber_rounded),
            ]),
          ],
          const SizedBox(height: NkwaSpace.md),
          const Divider(),
          const SizedBox(height: NkwaSpace.md),
        ],
        Wrap(spacing: NkwaSpace.s3, runSpacing: NkwaSpace.s3, children: [
          _field('sys', 'Systolic', 'mmHg'),
          _field('dia', 'Diastolic', 'mmHg'),
          _field('pulse', 'Pulse', 'bpm'),
          _field('temp', 'Temp', '°C', decimal: true),
          _field('spo2', 'SpO₂', '%'),
          _field('rr', 'Resp rate', '/min'),
          _field('wt', 'Weight', 'kg', decimal: true),
        ]),
        const SizedBox(height: NkwaSpace.md),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(onPressed: widget.vm.state.saving ? null : _save, child: const Text('Save vitals')),
        ),
      ]),
    );
  }
}

class _Reading extends StatelessWidget {
  const _Reading(this.label, this.value, this.unit);
  final String label, value, unit;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: t.bodySmall),
      Text.rich(TextSpan(children: [
        TextSpan(text: value, style: t.titleLarge?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
        TextSpan(text: ' $unit', style: t.bodySmall),
      ])),
    ]);
  }
}

class _DiagnosesCard extends StatefulWidget {
  const _DiagnosesCard(this.vm);
  final ConsultViewModel vm;

  @override
  State<_DiagnosesCard> createState() => _DiagnosesCardState();
}

class _DiagnosesCardState extends State<_DiagnosesCard> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    final ds = vm.state.summary!.diagnoses;
    return _Section(
      title: 'Diagnosis (ICD-10)',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (ds.isNotEmpty) ...[
          for (final d in ds)
            Padding(
              padding: const EdgeInsets.only(bottom: NkwaSpace.sm),
              child: Row(children: [
                SizedBox(width: 64, child: Text(d.code, style: const TextStyle(fontWeight: FontWeight.w700))),
                Expanded(child: Text(d.title)),
                if (d.primary) const StatusPill('Primary', tone: PillTone.info),
              ]),
            ),
          const SizedBox(height: NkwaSpace.sm),
        ],
        TextField(
          controller: _search,
          onChanged: vm.onIcdQuery,
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search e.g. malaria, I10, typhoid'),
        ),
        for (final d in vm.state.icdResults)
          ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: NkwaSpace.sm),
            leading: SizedBox(width: 56, child: Text(d.code, style: const TextStyle(fontWeight: FontWeight.w700))),
            title: Text(d.title),
            trailing: const Icon(Icons.add),
            onTap: () {
              _search.clear();
              vm.addDiagnosis(d);
            },
          ),
      ]),
    );
  }
}

class _NoteCard extends StatefulWidget {
  const _NoteCard(this.vm);
  final ConsultViewModel vm;

  @override
  State<_NoteCard> createState() => _NoteCardState();
}

class _NoteCardState extends State<_NoteCard> {
  static const _fields = {
    'subjective': ('Complaint & history', 'e.g. Fever and headache x 3 days, chills at night'),
    'objective': ('Examination', 'e.g. Febrile, mild pallor, no neck stiffness'),
    'assessment': ('Assessment', 'e.g. Suspected uncomplicated malaria'),
    'plan': ('Plan', 'e.g. mRDT, AL, review in 3 days'),
  };
  final _c = {for (final k in _fields.keys) k: TextEditingController()};

  @override
  void dispose() {
    for (final c in _c.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final outcome = await _handleOutcome(context, widget.vm,
        widget.vm.saveNote({for (final e in _c.entries) e.key: e.value.text.trim()}));
    if (!mounted) return;
    if (outcome.ok) {
      for (final c in _c.values) {
        c.clear();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final notes = widget.vm.state.summary!.notes;
    final t = Theme.of(context).textTheme;
    return _Section(
      title: 'Clinical note (SOAP)',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final n in notes) ...[
          Container(
            padding: const EdgeInsets.all(NkwaSpace.s3),
            decoration: BoxDecoration(
                color: context.ui.background,
                border: Border.all(color: context.ui.border),
                borderRadius: BorderRadius.circular(NkwaRadius.md)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(TimeOfDay.fromDateTime(n.createdAt.toLocal()).format(context), style: t.bodySmall),
              for (final e in _fields.entries)
                if ((n.body[e.key] ?? '').isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: NkwaSpace.xs),
                    child: Text.rich(TextSpan(children: [
                      TextSpan(text: '${e.value.$1}: ', style: const TextStyle(fontWeight: FontWeight.w600)),
                      TextSpan(text: n.body[e.key]),
                    ])),
                  ),
            ]),
          ),
          const SizedBox(height: NkwaSpace.sm),
        ],
        for (final e in _fields.entries) ...[
          TextField(
            controller: _c[e.key],
            minLines: 1,
            maxLines: 4,
            decoration: InputDecoration(labelText: e.value.$1, hintText: e.value.$2),
          ),
          const SizedBox(height: NkwaSpace.s3),
        ],
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(onPressed: widget.vm.state.saving ? null : _save, child: const Text('Save note')),
        ),
      ]),
    );
  }
}

class _OrdersCard extends StatelessWidget {
  const _OrdersCard(this.vm);
  final ConsultViewModel vm;

  Future<void> _orderDrug(BuildContext context, CatalogItem item) async {
    final qty = TextEditingController(text: '1');
    final sig = TextEditingController();
    final days = TextEditingController(text: '3');
    final inpatient = vm.inpatient;
    String freq = 'bd';
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text(item.name),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            if (inpatient) ...[
              // Inpatient: structured frequency drives the nurses' medication rounds.
              DropdownButtonFormField<String>(
                initialValue: freq,
                decoration: const InputDecoration(labelText: 'Frequency (drives the MAR)'),
                items: const [
                  DropdownMenuItem(value: 'stat', child: Text('stat · once now')),
                  DropdownMenuItem(value: 'od', child: Text('od · 08:00')),
                  DropdownMenuItem(value: 'bd', child: Text('bd · 08:00, 20:00')),
                  DropdownMenuItem(value: 'tds', child: Text('tds · 06:00, 14:00, 22:00')),
                  DropdownMenuItem(value: 'qds', child: Text('qds · 00, 06, 12, 18')),
                  DropdownMenuItem(value: 'prn', child: Text('prn · as needed')),
                ],
                onChanged: (v) => set(() => freq = v ?? 'bd'),
              ),
              const SizedBox(height: NkwaSpace.s3),
              if (freq != 'stat' && freq != 'prn') ...[
                TextField(controller: days, keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Duration', suffixText: 'days')),
                const SizedBox(height: NkwaSpace.s3),
              ],
            ],
            TextField(controller: sig, autofocus: !inpatient,
                decoration: InputDecoration(labelText: inpatient ? 'Dose per administration' : 'Dose & frequency',
                    hintText: inpatient ? 'e.g. 4 tabs' : 'e.g. 1 tab bd x 5 days')),
            const SizedBox(height: NkwaSpace.s3),
            TextField(controller: qty, keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: 'Quantity to dispense', suffixText: item.unit ?? '')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Prescribe')),
          ],
        ),
      ),
    );
    if (ok == true && context.mounted) {
      await _handleOutcome(context, vm, vm.order(item,
          quantity: int.tryParse(qty.text) ?? 1,
          instructions: sig.text.trim().isEmpty ? null : sig.text.trim(),
          frequency: inpatient ? freq : null,
          durationDays: inpatient && freq != 'stat' && freq != 'prn' ? int.tryParse(days.text) : null));
    }
  }

  @override
  Widget build(BuildContext context) {
    final orders = vm.state.summary!.orders;
    final t = Theme.of(context).textTheme;
    return _Section(
      title: 'Orders & prescriptions',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final o in orders)
          Padding(
            padding: const EdgeInsets.only(bottom: NkwaSpace.sm),
            child: Row(children: [
              Icon(_icon(o.item.kind), size: 18, color: context.ui.mutedForeground),
              const SizedBox(width: NkwaSpace.sm),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(o.item.name),
                  if (o.instructions != null || o.quantity > 1)
                    Text([if (o.instructions != null) o.instructions!, if (o.quantity > 1) 'qty ${o.quantity}'].join(' · '),
                        style: t.bodySmall),
                  if (o.overrideReason != null)
                    Text('Allergy override: ${o.overrideReason}', style: t.bodySmall?.copyWith(color: context.ui.danger)),
                  for (final r in o.results)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text.rich(TextSpan(children: [
                        TextSpan(text: '${r.name}: '),
                        TextSpan(
                          text: '${r.value}${r.unit == null ? '' : ' ${r.unit}'}',
                          style: TextStyle(
                              fontWeight: r.abnormal ? FontWeight.w700 : FontWeight.w400,
                              color: r.critical ? context.ui.danger : r.abnormal ? context.ui.warning : null),
                        ),
                        if (r.refRange != null && r.refRange!.isNotEmpty) TextSpan(text: '  (${r.refRange})', style: t.bodySmall),
                      ])),
                    ),
                ]),
              ),
              StatusPill(o.results.isNotEmpty ? 'resulted' : o.status,
                  tone: o.results.any((r) => r.critical)
                      ? PillTone.critical
                      : o.results.isNotEmpty ? PillTone.info : PillTone.neutral),
            ]),
          ),
        const Divider(),
        const SizedBox(height: NkwaSpace.md),
        SegmentedButton<OrderKind>(
          segments: const [
            ButtonSegment(value: OrderKind.lab, label: Text('Lab'), icon: Icon(Icons.biotech_outlined)),
            ButtonSegment(value: OrderKind.imaging, label: Text('Imaging'), icon: Icon(Icons.image_outlined)),
            ButtonSegment(value: OrderKind.drug, label: Text('Drugs'), icon: Icon(Icons.medication_outlined)),
          ],
          selected: {vm.state.orderKind},
          onSelectionChanged: (s) => vm.setOrderKind(s.first),
        ),
        const SizedBox(height: NkwaSpace.s3),
        TextField(
          key: ValueKey(vm.state.orderKind),
          onChanged: vm.onCatalogQuery,
          decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search catalogue'),
        ),
        const SizedBox(height: NkwaSpace.sm),
        for (final item in vm.state.catalogResults)
          ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: NkwaSpace.sm),
            leading: Icon(_icon(item.kind), size: 18),
            title: Text(item.name),
            subtitle: Text(item.code),
            trailing: OutlinedButton(
              onPressed: vm.state.saving
                  ? null
                  : () => item.kind == OrderKind.drug ? _orderDrug(context, item) : _handleOutcome(context, vm, vm.order(item)),
              child: Text(item.kind == OrderKind.drug ? 'Prescribe' : 'Order'),
            ),
          ),
      ]),
    );
  }

  static IconData _icon(OrderKind k) => switch (k) {
        OrderKind.consultation => Icons.medical_services_outlined,
        OrderKind.lab => Icons.biotech_outlined,
        OrderKind.imaging => Icons.image_outlined,
        OrderKind.drug => Icons.medication_outlined,
        OrderKind.procedure => Icons.healing_outlined,
      };
}
