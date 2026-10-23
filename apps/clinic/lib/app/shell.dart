import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import 'app_scope.dart';

class Destination {
  const Destination(this.path, this.label, this.icon, this.permission);
  final String path, label, permission;
  final IconData icon;
}

/// Each module appears only for roles holding its permission. The API
/// enforces the same permissions; hiding is for clarity, not security.
const destinations = [
  Destination('/dashboard', 'Dashboard', Icons.insights_outlined, 'reports:view'),
  Destination('/front-desk', 'Front desk', Icons.badge_outlined, 'patient:write'),
  Destination('/worklist', 'Consult', Icons.medical_services_outlined, 'encounter:write'),
  Destination('/ward', 'Ward round', Icons.bed_outlined, 'ipd:ward'),
  Destination('/beds', 'Bed board', Icons.grid_view_outlined, 'ipd:beds'),
  Destination('/lab', 'Laboratory', Icons.biotech_outlined, 'lab:work'),
  Destination('/pharmacy', 'Pharmacy', Icons.medication_outlined, 'pharmacy:dispense'),
  Destination('/billing', 'Billing', Icons.receipt_long_outlined, 'billing:manage'),
  Destination('/claims', 'NHIS claims', Icons.assignment_turned_in_outlined, 'claims:manage'),
  Destination('/queue', 'Queue board', Icons.tv_outlined, 'queue:manage'),
  Destination('/privacy', 'Privacy review', Icons.policy_outlined, 'security:review'),
];

List<Destination> destinationsFor(StaffProfile p) => [for (final d in destinations) if (p.can(d.permission)) d];

/// Mirrors `@baobab-web/ui` AppShell: sticky header (bg-surface, border-b),
/// a 256px sidebar from `md` up, and a 288px drawer with scrim below it.
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.location, required this.child});
  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final wide = MediaQuery.sizeOf(context).width >= NkwaBreakpoint.md;
    final p = context.ui;

    final body = Column(children: [
      if (scope.demo)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: NkwaSpace.xs, horizontal: NkwaSpace.md),
          color: p.primarySubtle,
          child: Text('Demo mode: sample patients, nothing is saved',
              textAlign: TextAlign.center, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: p.primary)),
        ),
      if (scope.outbox case final outbox?) _SyncStatus(outbox),
      Expanded(child: child),
    ]);

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !wide,
        titleSpacing: wide ? NkwaSpace.md : 0,
        title: const BrandLogo(size: 32),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: NkwaSpace.md),
            child: Row(children: [
              if (MediaQuery.sizeOf(context).width >= NkwaBreakpoint.sm)
                Padding(
                  padding: const EdgeInsets.only(right: NkwaSpace.s3),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(scope.profile.name, style: Theme.of(context).textTheme.labelMedium),
                    Text(scope.profile.facility, style: Theme.of(context).textTheme.bodySmall),
                  ]),
                ),
              PopupMenuButton<String>(
                tooltip: '${scope.profile.name} · ${scope.profile.role.replaceAll('_', ' ')}',
                onSelected: (v) {
                  if (v == 'signout') scope.signOut?.call();
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    enabled: false,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(scope.profile.name, style: Theme.of(context).textTheme.titleSmall),
                      Text('${scope.profile.role.replaceAll('_', ' ')} · ${scope.profile.facility}',
                          style: Theme.of(context).textTheme.bodySmall),
                    ]),
                  ),
                  const PopupMenuDivider(),
                  if (scope.signOut != null)
                    const PopupMenuItem(value: 'signout', child: ListTile(
                        contentPadding: EdgeInsets.zero, leading: Icon(Icons.logout), title: Text('Sign out'))),
                ],
                child: CircleAvatar(
                  radius: 16,
                  backgroundColor: p.primarySubtle,
                  child: Text(scope.profile.initials,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.primary)),
                ),
              ),
            ]),
          ),
        ],
      ),
      drawer: wide ? null : Drawer(child: SafeArea(child: _Nav(location: location, inDrawer: true))),
      body: wide
          ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(
                width: 256,
                decoration: BoxDecoration(color: p.background, border: Border(right: BorderSide(color: p.border))),
                child: _Nav(location: location),
              ),
              Expanded(child: body),
            ])
          : body,
    );
  }
}

class _Nav extends StatelessWidget {
  const _Nav({required this.location, this.inDrawer = false});
  final String location;
  final bool inDrawer;

  @override
  Widget build(BuildContext context) => ListView(padding: const EdgeInsets.all(NkwaSpace.md), children: [
        if (inDrawer) ...[const BrandLogo(size: 32), const SizedBox(height: NkwaSpace.lg)],
        for (final d in destinationsFor(AppScope.of(context).profile))
          SidebarItem(
            icon: d.icon,
            label: d.label,
            selected: location == d.path || location.startsWith('${d.path}/') || (d.path == '/worklist' && location.startsWith('/consult')),
            onTap: () {
              if (inDrawer) Navigator.of(context).pop();
              context.go(d.path);
            },
          ),
      ]);
}

/// Offline banner + pending-sync sheet. Hidden when everything is synced.
class _SyncStatus extends StatelessWidget {
  const _SyncStatus(this.outbox);
  final OfflineOutbox outbox;

  @override
  Widget build(BuildContext context) => StreamBuilder<List<PendingWrite>>(
        stream: outbox.changes,
        initialData: outbox.items,
        builder: (context, snap) {
          final items = snap.data ?? const [];
          if (items.isEmpty) return const SizedBox.shrink();
          final attention = items.where((w) => w.state == PendingState.needsAttention).length;
          return InkWell(
            onTap: () => _showSheet(context),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(NkwaSpace.md, NkwaSpace.sm, NkwaSpace.md, 0),
              child: attention > 0
                  ? Container(
                      padding: const EdgeInsets.all(NkwaSpace.s3),
                      decoration: BoxDecoration(
                        color: context.ui.dangerSubtle,
                        borderRadius: BorderRadius.circular(NkwaRadius.md),
                        border: Border.all(color: context.ui.danger.withValues(alpha: .2)),
                      ),
                      child: Row(children: [
                        Icon(Icons.sync_problem, size: 18, color: context.ui.danger),
                        const SizedBox(width: NkwaSpace.sm),
                        Expanded(child: Text('$attention offline change(s) need review. Tap to see them.')),
                      ]),
                    )
                  : OfflineBanner(pending: outbox.queued),
            ),
          );
        },
      );

  void _showSheet(BuildContext context) => showModalBottomSheet<void>(
        context: context,
        builder: (c) => StreamBuilder<List<PendingWrite>>(
          stream: outbox.changes,
          initialData: outbox.items,
          builder: (c, snap) => ListView(padding: const EdgeInsets.all(NkwaSpace.md), children: [
            Row(children: [
              Expanded(child: Text('Waiting to sync', style: Theme.of(c).textTheme.titleMedium)),
              TextButton.icon(onPressed: outbox.flush, icon: const Icon(Icons.sync), label: const Text('Retry now')),
            ]),
            for (final w in snap.data ?? const <PendingWrite>[])
              ListTile(
                leading: Icon(w.state == PendingState.queued ? Icons.schedule : Icons.error_outline,
                    color: w.state == PendingState.queued ? c.ui.mutedForeground : c.ui.danger),
                title: Text(w.label),
                subtitle: Text(w.error ?? 'Saved ${TimeOfDay.fromDateTime(w.createdAt).format(c)}'),
                trailing: w.state == PendingState.needsAttention
                    ? TextButton(onPressed: () => outbox.discard(w.id), child: const Text('Dismiss'))
                    : null,
              ),
          ]),
        ),
      );
}
