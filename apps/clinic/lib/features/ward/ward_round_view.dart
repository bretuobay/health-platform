import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import '../../app/app_scope.dart';
import '../../app/view_model_builder.dart';
import 'ward_view_models.dart';

class WardRoundView extends StatelessWidget {
  const WardRoundView({super.key});

  @override
  Widget build(BuildContext context) => ViewModelBuilder<WardRoundViewModel>(
        create: (c) => WardRoundViewModel(AppScope.of(c).ipd),
        builder: (context, vm) => ListView(padding: const EdgeInsets.all(NkwaSpace.lg), children: [
          PageHeader(
            title: 'Ward round',
            description: vm.overdueTotal == 0 ? 'Inpatients and their medication rounds.' : '${vm.overdueTotal} overdue dose(s) need attention.',
            actions: [IconButton(onPressed: vm.refresh, icon: const Icon(Icons.refresh), tooltip: 'Refresh')],
          ),
          if (!vm.loaded) const Center(child: CircularProgressIndicator()),
          if (vm.loaded && vm.patients.isEmpty)
            const Card(child: EmptyState(icon: Icons.bed_outlined, title: 'No inpatients', message: 'Admissions appear here.')),
          for (final p in vm.patients)
            Padding(
              padding: const EdgeInsets.only(bottom: NkwaSpace.sm),
              child: Card(
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: NkwaSpace.md, vertical: NkwaSpace.xs),
                  onTap: () => context.go('/ward/${p.admissionId}'),
                  leading: CircleAvatar(
                    backgroundColor: context.ui.primarySubtle,
                    child: Text(p.bed.replaceAll('B-', ''), style: TextStyle(color: context.ui.primary, fontWeight: FontWeight.w700)),
                  ),
                  title: Text(p.patientName),
                  subtitle: Text('${p.ward} · ${p.bed} · ${p.reason} · day ${DateTime.now().difference(p.admittedAt).inDays + 1}'),
                  trailing: Wrap(spacing: NkwaSpace.xs, children: [
                    if (p.status == 'discharge_pending') const StatusPill('Going home', tone: PillTone.warning),
                    if (p.overdue > 0) StatusPill('${p.overdue} overdue', tone: PillTone.critical, icon: Icons.alarm),
                    if (p.dueNow > 0) StatusPill('${p.dueNow} due', tone: PillTone.info),
                  ]),
                ),
              ),
            ),
        ]),
      );
}
