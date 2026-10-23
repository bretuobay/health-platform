import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import '../../app/app_scope.dart';
import 'bed_board_view_model.dart';

class BedBoardView extends StatelessWidget {
  const BedBoardView({super.key});

  @override
  Widget build(BuildContext context) => ViewModelBuilder<BedBoardViewModel>(
        create: (c) => BedBoardViewModel(AppScope.of(c).ipd)..load(),
        builder: (context, vm) {
          final b = vm.state.board;
          return ListView(padding: const EdgeInsets.all(NkwaSpace.lg), children: [
            const PageHeader(eyebrow: 'Inpatients', title: 'Bed board', description: 'Live across every ward. Tap a bed for actions.'),
            if (b == null) const Center(child: CircularProgressIndicator()) else ...[
              StatGrid(children: [
                StatTile(label: 'Occupancy', value: '${b.occupancyPercent}%', hint: '${b.occupied} of ${b.inService} beds in service'),
                StatTile(label: 'Available', value: '${b.count(BedStatus.available)}', hint: 'ready now'),
                StatTile(label: 'Cleaning', value: '${b.count(BedStatus.cleaning)}', hint: 'turnaround in progress'),
                StatTile(
                    label: 'Going home',
                    value: '${b.wards.fold(0, (t, w) => t + w.beds.where((x) => x.occupant?.dischargePending ?? false).length)}',
                    hint: 'discharge started'),
              ]),
              const SizedBox(height: NkwaSpace.lg),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  ChoiceChip(label: const Text('All wards'), selected: vm.state.wardFilter == null, onSelected: (_) => vm.setWard(null)),
                  for (final w in b.wards) ...[
                    const SizedBox(width: NkwaSpace.sm),
                    ChoiceChip(label: Text('${w.name} · ${w.available} free'), selected: vm.state.wardFilter == w.id, onSelected: (_) => vm.setWard(w.id)),
                  ],
                ]),
              ),
              const SizedBox(height: NkwaSpace.md),
              if (vm.state.failure case final f?) Text(f.message, style: TextStyle(color: context.ui.danger)),
              for (final w in vm.wards) ...[_WardCard(vm, w), const SizedBox(height: NkwaSpace.md)],
              const _Legend(),
            ],
          ]);
        },
      );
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
              Expanded(child: Semantics(header: true, child: Text(w.name, style: Theme.of(context).textTheme.headlineSmall))),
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

  /// Occupied beds carry the weight (brand fill); free beds stay white with a
  /// success mark so a ward reads at a glance; out-of-service recedes but its
  /// text still meets contrast.
  (Color bg, Color fg, Color border, IconData icon) _style(BuildContext context) {
    final ui = context.ui;
    return switch (b.status) {
      BedStatus.available => (ui.surface, ui.success, ui.border, Icons.check_circle_outline),
      BedStatus.occupied => (b.occupant?.dischargePending ?? false)
          ? (ui.warningSubtle, ui.warning, ui.warning.withValues(alpha: .3), Icons.logout)
          : (ui.primarySubtle, ui.primary, ui.primary.withValues(alpha: .3), Icons.person),
      BedStatus.cleaning => (ui.warningSubtle, ui.warning, ui.warning.withValues(alpha: .3), Icons.cleaning_services_outlined),
      BedStatus.maintenance => (ui.background, ui.mutedForeground, ui.border, Icons.build_outlined),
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
    final (bg, fg, border, icon) = _style(context);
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
            border: Border.all(color: border),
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
                  maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall?.copyWith(color: fg)),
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
        StatusPill('Occupied', tone: PillTone.brand, icon: Icons.person),
        StatusPill('Going home / cleaning', tone: PillTone.warning),
        StatusPill('Out of service', icon: Icons.build_outlined),
      ]);
}
