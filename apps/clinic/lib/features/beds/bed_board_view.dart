import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import '../../app/app_scope.dart';
import '../../app/view_model_builder.dart';
import 'bed_board_view_model.dart';

class BedBoardView extends StatelessWidget {
  const BedBoardView({super.key});

  @override
  Widget build(BuildContext context) => ViewModelBuilder<BedBoardViewModel>(
        create: (c) => BedBoardViewModel(AppScope.of(c).ipd),
        builder: (context, vm) {
          final b = vm.board;
          return ListView(padding: const EdgeInsets.all(NkwaSpace.lg), children: [
            const PageHeader(title: 'Bed board', description: 'Live across every ward. Tap a bed for actions.'),
            if (b == null) const Center(child: CircularProgressIndicator()) else ...[
              Wrap(spacing: NkwaSpace.md, runSpacing: NkwaSpace.md, children: [
                _Stat('Occupancy', '${b.occupancyPercent}%', '${b.occupied} of ${b.inService} beds in service'),
                _Stat('Available', '${b.count(BedStatus.available)}', 'ready now', tone: context.ui.success),
                _Stat('Cleaning', '${b.count(BedStatus.cleaning)}', 'turnaround in progress', tone: context.ui.warning),
                _Stat('Going home', '${b.wards.fold(0, (t, w) => t + w.beds.where((x) => x.occupant?.dischargePending ?? false).length)}',
                    'discharge started'),
              ]),
              const SizedBox(height: NkwaSpace.lg),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  ChoiceChip(label: const Text('All wards'), selected: vm.wardFilter == null, onSelected: (_) => vm.setWard(null)),
                  for (final w in b.wards) ...[
                    const SizedBox(width: NkwaSpace.sm),
                    ChoiceChip(label: Text('${w.name} · ${w.available} free'), selected: vm.wardFilter == w.id, onSelected: (_) => vm.setWard(w.id)),
                  ],
                ]),
              ),
              const SizedBox(height: NkwaSpace.md),
              if (vm.failure case final f?) Text(f.message, style: TextStyle(color: context.ui.danger)),
              for (final w in vm.wards) ...[_WardCard(vm, w), const SizedBox(height: NkwaSpace.md)],
              const _Legend(),
            ],
          ]);
        },
      );
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, this.hint, {this.tone});
  final String label, value, hint;
  final Color? tone;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return SizedBox(
      width: 200,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(NkwaSpace.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: t.labelMedium?.copyWith(color: context.ui.mutedForeground)),
            Text(value, style: t.headlineMedium?.copyWith(color: tone, fontFeatures: const [FontFeature.tabularFigures()])),
            Text(hint, style: t.bodySmall),
          ]),
        ),
      ),
    );
  }
}

class _WardCard extends StatelessWidget {
  const _WardCard(this.vm, this.w);
  final BedBoardViewModel vm;
  final WardView w;

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(NkwaSpace.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Row(children: [
              Expanded(child: Text(w.name, style: Theme.of(context).textTheme.titleMedium)),
              StatusPill(w.bedClass.replaceAll('_', ' ')),
              const SizedBox(width: NkwaSpace.sm),
              Text('${w.occupied}/${w.beds.length} occupied', style: Theme.of(context).textTheme.bodySmall),
            ]),
            const SizedBox(height: NkwaSpace.md),
            Wrap(spacing: NkwaSpace.sm, runSpacing: NkwaSpace.sm, children: [for (final b in w.beds) _BedTile(vm, b)]),
          ]),
        ),
      );
}

class _BedTile extends StatelessWidget {
  const _BedTile(this.vm, this.b);
  final BedBoardViewModel vm;
  final BedView b;

  (Color bg, Color fg, IconData icon) _style(BuildContext context) {
    final ui = context.ui;
    return switch (b.status) {
      BedStatus.available => (ui.successSubtle, ui.success, Icons.check_circle_outline),
      BedStatus.occupied => (b.occupant?.dischargePending ?? false) ? (ui.warningSubtle, ui.warning, Icons.logout) : (ui.primarySubtle, ui.primary, Icons.person),
      BedStatus.cleaning => (ui.warningSubtle, ui.warning, Icons.cleaning_services_outlined),
      BedStatus.maintenance => (ui.surface, ui.muted, Icons.build_outlined),
    };
  }

  void _actions(BuildContext context) {
    final profile = AppScope.of(context).profile;
    final o = b.occupant;
    showModalBottomSheet<void>(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text('Bed ${b.label}', style: Theme.of(c).textTheme.titleMedium), subtitle: Text(b.status.name)),
          if (o != null && profile.can('ipd:ward'))
            ListTile(
              leading: const Icon(Icons.assignment_outlined),
              title: Text('Open chart: ${o.patientName}'),
              onTap: () {
                Navigator.pop(c);
                context.go('/ward/${o.admissionId}');
              },
            ),
          if (b.status == BedStatus.cleaning)
            ListTile(leading: const Icon(Icons.check), title: const Text('Mark clean and available'),
                onTap: () { Navigator.pop(c); vm.setStatus(b, BedStatus.available); }),
          if (b.status == BedStatus.available || b.status == BedStatus.cleaning)
            ListTile(leading: const Icon(Icons.build_outlined), title: const Text('Take out of service (maintenance)'),
                onTap: () { Navigator.pop(c); vm.setStatus(b, BedStatus.maintenance); }),
          if (b.status == BedStatus.maintenance)
            ListTile(leading: const Icon(Icons.check), title: const Text('Back in service'),
                onTap: () { Navigator.pop(c); vm.setStatus(b, BedStatus.available); }),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final (bg, fg, icon) = _style(context);
    final o = b.occupant;
    final t = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      label: 'Bed ${b.label}, ${b.status.name}${o != null ? ', ${o.patientName}' : ''}',
      child: InkWell(
        onTap: () => _actions(context),
        borderRadius: BorderRadius.circular(NkwaRadius.md),
        child: Container(
          width: 148,
          height: 84,
          padding: const EdgeInsets.all(NkwaSpace.sm),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(NkwaRadius.md),
            border: Border.all(color: fg.withValues(alpha: .3)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: NkwaSpace.xs),
              Text(b.label, style: t.labelLarge?.copyWith(color: fg, fontWeight: FontWeight.w700)),
            ]),
            const Spacer(),
            if (o != null) ...[
              Text(o.patientName, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.labelMedium),
              Text('Day ${o.dayOfStay(DateTime.now())}${o.dischargePending ? ' · going home' : ''}',
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall),
            ] else
              Text(switch (b.status) {
                BedStatus.available => 'Available',
                BedStatus.cleaning => 'Cleaning',
                BedStatus.maintenance => 'Out of service',
                BedStatus.occupied => '',
              }, style: t.bodySmall?.copyWith(color: fg)),
          ]),
        ),
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) => Wrap(spacing: NkwaSpace.md, runSpacing: NkwaSpace.xs, children: const [
        StatusPill('Available', tone: PillTone.success, icon: Icons.check_circle_outline),
        StatusPill('Occupied', tone: PillTone.info, icon: Icons.person),
        StatusPill('Going home / cleaning', tone: PillTone.warning),
        StatusPill('Out of service'),
      ]);
}
