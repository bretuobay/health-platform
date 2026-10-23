import 'package:flutter/material.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import '../../app/app_scope.dart';
import '../privacy/consent_switches.dart';
import 'front_desk_view_model.dart';
import 'register_form.dart';

class FrontDeskView extends StatelessWidget {
  const FrontDeskView({super.key});

  @override
  Widget build(BuildContext context) => ViewModelBuilder<FrontDeskViewModel>(
        create: (c) => FrontDeskViewModel(AppScope.of(c).patients, AppScope.of(c).queue),
        builder: (context, vm) => Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(padding: const EdgeInsets.all(NkwaSpace.lg), children: [
              _Stepper(step: vm.state.step),
              const SizedBox(height: NkwaSpace.lg),
              if (vm.state.failure case final f?) ...[_FailureCard(f), const SizedBox(height: NkwaSpace.md)],
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                child: switch (vm.state.step) {
                  FrontDeskStep.find => _FindPanel(vm, key: const ValueKey('find')),
                  FrontDeskStep.register => _RegisterPanel(vm, key: const ValueKey('register')),
                  FrontDeskStep.checkIn => _CheckInPanel(vm, key: const ValueKey('checkin')),
                  FrontDeskStep.done => _DonePanel(vm, key: const ValueKey('done')),
                },
              ),
            ]),
          ),
        ),
      );
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.step});
  final FrontDeskStep step;

  @override
  Widget build(BuildContext context) {
    final ui = context.ui;
    final current = switch (step) {
      FrontDeskStep.find || FrontDeskStep.register => 0,
      FrontDeskStep.checkIn => 1,
      FrontDeskStep.done => 2,
    };
    const labels = ['Find or register', 'Check in', 'Token'];
    final wide = MediaQuery.sizeOf(context).width >= NkwaBreakpoint.sm;
    final row = Row(children: [
      for (var i = 0; i < labels.length; i++) ...[
        if (i > 0) Expanded(child: Divider(color: i <= current ? ui.primary : ui.border, thickness: 2)),
        // Done: filled primary with a check. Current: primary ring. Upcoming: control border, muted number.
        Semantics(
          label: '${labels[i]}, ${i < current ? 'done' : i == current ? 'current step' : 'not started'}',
          child: ExcludeSemantics(
            child: Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: i < current ? ui.primary : ui.surface,
                border: Border.all(color: i <= current ? ui.primary : ui.fieldBorder, width: i == current ? 2 : 1),
              ),
              child: i < current
                  ? Icon(Icons.check, size: 16, color: ui.primaryForeground)
                  : Text('${i + 1}', style: NkwaText.sans(NkwaType.caption, FontWeight.w600, i == current ? ui.primary : ui.mutedForeground)),
            ),
          ),
        ),
        if (wide) ...[
          const SizedBox(width: NkwaSpace.sm),
          ExcludeSemantics(
            child: Text(labels[i],
                style: NkwaText.sans(NkwaType.label, i == current ? FontWeight.w600 : FontWeight.w500,
                    i <= current ? ui.foreground : ui.mutedForeground)),
          ),
        ],
        const SizedBox(width: NkwaSpace.sm),
      ],
    ]);
    if (wide) return row;
    // Phones: circles only in the row, current step named underneath.
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      row,
      const SizedBox(height: NkwaSpace.sm),
      Text('Step ${current + 1} of ${labels.length}: ${labels[current]}',
          style: NkwaText.sans(NkwaType.label, FontWeight.w600, ui.foreground)),
    ]);
  }
}

class _FindPanel extends StatelessWidget {
  const _FindPanel(this.vm, {super.key});
  final FrontDeskViewModel vm;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Who is the patient?', style: t.headlineSmall),
      const SizedBox(height: NkwaSpace.xs),
      Text('Search by name, phone, Ghana Card, NHIS or MRN. Always search before registering.', style: t.bodyMedium),
      const SizedBox(height: NkwaSpace.md),
      TextField(
        autofocus: true,
        onChanged: vm.onQueryChanged,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.search),
          hintText: 'e.g. Ama Mensah, 0244 123 456, GHA-123456789-0',
          suffixIcon: vm.state.busy
              ? const Padding(padding: EdgeInsets.all(14), child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)))
              : null,
        ),
      ),
      const SizedBox(height: NkwaSpace.md),
      for (final p in vm.state.results) ...[_PatientTile(p, now: vm.now, onTap: () => vm.choose(p)), const SizedBox(height: NkwaSpace.sm)],
      if (vm.state.searched && vm.state.results.isEmpty)
        const EmptyState(icon: Icons.person_search_outlined, title: 'No matching patient',
            message: 'Check the spelling or try the phone number. If this is a first visit, register them.'),
      const SizedBox(height: NkwaSpace.md),
      OutlinedButton.icon(
        onPressed: vm.startRegistration,
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('Register new patient'),
      ),
    ]);
  }
}

class _PatientTile extends StatelessWidget {
  const _PatientTile(this.p, {required this.now, required this.onTap, this.trailing});
  final Patient p;
  final DateTime now;
  final VoidCallback onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final age = p.ageAt(now);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(NkwaSpace.md),
          child: Row(children: [
            CircleAvatar(child: Text(p.givenName.characters.first)),
            const SizedBox(width: NkwaSpace.md),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.fullName, style: t.titleMedium),
                const SizedBox(height: 2),
                Text('${p.sex.name[0].toUpperCase()} · ${p.birthDateEstimated ? '~' : ''}$age yrs · ${p.phone}',
                    style: t.bodyMedium),
                const SizedBox(height: NkwaSpace.xs),
                Wrap(spacing: NkwaSpace.xs, runSpacing: NkwaSpace.xs, children: [
                  p.pendingSync
                      ? const StatusPill('Saved offline: syncing', tone: PillTone.warning, icon: Icons.cloud_upload_outlined)
                      : StatusPill(p.mrn),
                  if (p.nhisNumber != null) const StatusPill('NHIS', tone: PillTone.success, icon: Icons.verified_outlined),
                  if (p.ghanaCard != null) const StatusPill('Ghana Card', tone: PillTone.info),
                ]),
              ]),
            ),
            trailing ?? const Icon(Icons.chevron_right),
          ]),
        ),
      ),
    );
  }
}

class _RegisterPanel extends StatelessWidget {
  const _RegisterPanel(this.vm, {super.key});
  final FrontDeskViewModel vm;

  @override
  Widget build(BuildContext context) {
    final dup = vm.state.duplicates;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        IconButton(onPressed: vm.back, icon: const Icon(Icons.arrow_back), tooltip: 'Back to search'),
        Text('New patient', style: Theme.of(context).textTheme.headlineSmall),
      ]),
      const SizedBox(height: NkwaSpace.md),
      if (dup != null) ...[_DuplicatesCard(vm, dup), const SizedBox(height: NkwaSpace.md)],
      RegisterForm(initialQuery: vm.state.query, busy: vm.state.busy, onSubmit: (r) => vm.register(r)),
    ]);
  }
}

class _DuplicatesCard extends StatelessWidget {
  const _DuplicatesCard(this.vm, this.dup);
  final FrontDeskViewModel vm;
  final PossibleDuplicates dup;

  @override
  Widget build(BuildContext context) {
    final warn = dup.blocking ? context.ui.danger : context.ui.warning;
    return Card(
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(NkwaRadius.lg), side: BorderSide(color: warn, width: 1.5)),
      child: Padding(
        padding: const EdgeInsets.all(NkwaSpace.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Icon(Icons.people_alt_outlined, color: warn),
            const SizedBox(width: NkwaSpace.sm),
            Expanded(
              child: Text(dup.blocking ? 'This patient is already registered' : 'This may be an existing patient',
                  style: Theme.of(context).textTheme.titleMedium),
            ),
          ]),
          const SizedBox(height: NkwaSpace.sm),
          for (final m in dup.matches) ...[
            _PatientTile(m.patient, now: vm.now, onTap: () => vm.choose(m.patient),
                trailing: FilledButton.tonal(onPressed: () => vm.choose(m.patient), child: const Text('Use this record'))),
            Padding(
              padding: const EdgeInsets.fromLTRB(NkwaSpace.sm, NkwaSpace.xs, 0, NkwaSpace.sm),
              child: Text('Why: ${m.reasons.join(', ')}', style: Theme.of(context).textTheme.bodySmall),
            ),
          ],
          if (!dup.blocking)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => vm.register(vm.state.pendingRegistration!, confirmNew: true),
                child: const Text('Different person: register anyway'),
              ),
            ),
        ]),
      ),
    );
  }
}

class _CheckInPanel extends StatelessWidget {
  const _CheckInPanel(this.vm, {super.key});
  final FrontDeskViewModel vm;

  @override
  Widget build(BuildContext context) {
    final p = vm.state.selected!;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        IconButton(onPressed: vm.back, icon: const Icon(Icons.arrow_back), tooltip: 'Change patient'),
        Text('Check in', style: Theme.of(context).textTheme.headlineSmall),
      ]),
      const SizedBox(height: NkwaSpace.md),
      _PatientTile(p, now: vm.now, onTap: () {}, trailing: const SizedBox.shrink()),
      const SizedBox(height: NkwaSpace.lg),
      const SectionHeader('Service point'),
      Wrap(spacing: NkwaSpace.sm, runSpacing: NkwaSpace.sm, children: [
        for (final MapEntry(:key, :value) in servicePoints.entries)
          ChoiceChip(label: Text(value), selected: vm.state.servicePoint == key, onSelected: (_) => vm.setServicePoint(key)),
      ]),
      const SizedBox(height: NkwaSpace.lg),
      const SectionHeader('Priority'),
      SegmentedButton<TokenPriority>(
        segments: const [
          ButtonSegment(value: TokenPriority.normal, label: Text('Normal')),
          ButtonSegment(value: TokenPriority.vulnerable, label: Text('Elderly / child / pregnant'), icon: Icon(Icons.elderly)),
          ButtonSegment(value: TokenPriority.emergency, label: Text('Emergency'), icon: Icon(Icons.emergency)),
        ],
        selected: {vm.state.priority},
        onSelectionChanged: (s) => vm.setPriority(s.first),
      ),
      if (AppScope.of(context).profile.can('consent:manage') && !p.pendingSync) ...[
        const SizedBox(height: NkwaSpace.lg),
        const SectionHeader('Consent (ask the patient)'),
        ConsentSwitches(repo: AppScope.of(context).security, patientId: p.id),
      ],
      if (p.nhisNumber == null) ...[
        const SizedBox(height: NkwaSpace.md),
        Text('No NHIS on file: this visit is cash / MoMo unless insurance is added at billing.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: context.ui.warning)),
      ],
      const SizedBox(height: NkwaSpace.xl),
      FilledButton.icon(
        onPressed: vm.state.busy ? null : vm.issueToken,
        icon: const Icon(Icons.confirmation_number_outlined),
        label: const Text('Issue queue token'),
      ),
    ]);
  }
}

class _DonePanel extends StatelessWidget {
  const _DonePanel(this.vm, {super.key});
  final FrontDeskViewModel vm;

  @override
  Widget build(BuildContext context) {
    final t = vm.state.issued!;
    final text = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(NkwaSpace.xl),
        child: Column(children: [
          Icon(Icons.check_circle, color: context.ui.success, size: 40),
          const SizedBox(height: NkwaSpace.md),
          Text('${vm.state.selected!.givenName} is in the queue', style: text.titleLarge),
          const SizedBox(height: NkwaSpace.lg),
          TokenNumber(t.number, size: 72, emphasis: true),
          Text(servicePoints[t.servicePoint] ?? t.servicePoint, style: text.titleMedium),
          const SizedBox(height: NkwaSpace.md),
          if (t.position != null)
            Text('Position ${t.position} · about ${t.etaMinutes} min', style: text.bodyLarge),
          const SizedBox(height: NkwaSpace.xs),
          Text('An SMS with the token and wait time has been sent to ${vm.state.selected!.phone}.', style: text.bodySmall,
              textAlign: TextAlign.center),
          const SizedBox(height: NkwaSpace.xl),
          Wrap(spacing: NkwaSpace.md, runSpacing: NkwaSpace.sm, alignment: WrapAlignment.center, children: [
            OutlinedButton.icon(onPressed: () {}, icon: const Icon(Icons.print_outlined), label: const Text('Print slip')),
            FilledButton.icon(onPressed: vm.reset, icon: const Icon(Icons.person_search), label: const Text('Next patient')),
          ]),
        ]),
      ),
    );
  }
}

class _FailureCard extends StatelessWidget {
  const _FailureCard(this.f);
  final Failure f;

  @override
  Widget build(BuildContext context) => switch (f) {
        NetworkFailure() => const OfflineBanner(pending: 0),
        _ => Semantics(
            liveRegion: true,
            child: Container(
              padding: const EdgeInsets.all(NkwaSpace.md),
              decoration: BoxDecoration(
                color: context.ui.dangerSubtle,
                borderRadius: BorderRadius.circular(NkwaRadius.md),
                border: Border.all(color: context.ui.danger.withValues(alpha: .2)),
              ),
              child: Row(children: [
                Icon(Icons.error_outline, color: context.ui.danger),
                const SizedBox(width: NkwaSpace.sm),
                Expanded(child: Text(f.message, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: context.ui.danger))),
              ]),
            ),
          ),
      };
}
