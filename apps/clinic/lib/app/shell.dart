import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import 'app_scope.dart';

enum NavGroup {
  clinical('Clinical'),
  operations('Operations'),
  insight('Insight & admin');

  const NavGroup(this.label);
  final String label;
}

class Destination {
  const Destination(this.path, this.label, this.icon, this.permission, this.group);
  final String path, label, permission;
  final IconData icon;
  final NavGroup group;
}

/// Each module appears only for roles holding its permission. The API
/// enforces the same permissions; hiding is for clarity, not security.
/// Order is the sidebar order within each group.
const destinations = [
  Destination('/front-desk', 'Front desk', Icons.badge_outlined, 'patient:write', NavGroup.clinical),
  Destination('/worklist', 'Consult', Icons.medical_services_outlined, 'encounter:write', NavGroup.clinical),
  Destination('/ward', 'Ward round', Icons.bed_outlined, 'ipd:ward', NavGroup.clinical),
  Destination('/beds', 'Bed board', Icons.grid_view_outlined, 'ipd:beds', NavGroup.clinical),
  Destination('/lab', 'Laboratory', Icons.biotech_outlined, 'lab:work', NavGroup.clinical),
  Destination('/pharmacy', 'Pharmacy', Icons.medication_outlined, 'pharmacy:dispense', NavGroup.operations),
  Destination('/billing', 'Billing', Icons.receipt_long_outlined, 'billing:manage', NavGroup.operations),
  Destination('/claims', 'NHIS claims', Icons.assignment_turned_in_outlined, 'claims:manage', NavGroup.operations),
  Destination('/queue', 'Queue board', Icons.tv_outlined, 'queue:manage', NavGroup.operations),
  Destination('/dashboard', 'Dashboard', Icons.insights_outlined, 'reports:view', NavGroup.insight),
  Destination('/privacy', 'Privacy review', Icons.policy_outlined, 'security:review', NavGroup.insight),
];

List<Destination> destinationsFor(StaffProfile p) => [for (final d in destinations) if (p.can(d.permission)) d];

/// Where each role lands after sign-in: its main job, not the sidebar order
/// (managers start on the dashboard, clinicians on their worklist).
const _landingPriority = ['/dashboard', '/worklist', '/ward', '/front-desk', '/lab', '/pharmacy', '/billing'];

String homeFor(StaffProfile p) {
  final allowed = destinationsFor(p).map((d) => d.path).toSet();
  for (final path in _landingPriority) {
    if (allowed.contains(path)) return path;
  }
  return allowed.isEmpty ? '/front-desk' : destinationsFor(p).first.path;
}

/// Emerald shell: 64px white header (mark, product, facility, account),
/// 256px white sidebar with grouped navigation from `md` up, a drawer below
/// it, and the mint-tinted page behind the content.
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.location, required this.child});
  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= NkwaBreakpoint.md;
    final p = context.ui;
    final t = Theme.of(context).textTheme;

    final body = Column(children: [
      if (scope.demo)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: NkwaSpace.md),
          decoration: BoxDecoration(color: p.wash, border: Border(bottom: BorderSide(color: p.border))),
          child: Text('Demo mode · sample patients, nothing is saved',
              textAlign: TextAlign.center, style: t.labelSmall?.copyWith(color: p.mutedForeground)),
        ),
      if (scope.outbox case final outbox?) _SyncStatus(outbox),
      Expanded(child: child),
    ]);

    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: !wide,
        titleSpacing: wide ? NkwaSpace.lg : 0,
        title: Row(children: [
          const BrandMark(size: 32),
          const SizedBox(width: NkwaSpace.s3),
          Flexible(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Nkwa Health', style: t.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(scope.profile.facility, style: t.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
            ]),
          ),
        ]),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: NkwaSpace.md),
            child: _AccountMenu(scope: scope, showName: width >= NkwaBreakpoint.sm),
          ),
        ],
      ),
      drawer: wide ? null : Drawer(child: SafeArea(child: _Nav(location: location, inDrawer: true))),
      body: wide
          ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Container(
                width: 256,
                decoration: BoxDecoration(color: p.surface, border: Border(right: BorderSide(color: p.border))),
                child: _Nav(location: location),
              ),
              Expanded(child: body),
            ])
          : body,
    );
  }
}

class _AccountMenu extends StatelessWidget {
  const _AccountMenu({required this.scope, required this.showName});
  final AppScope scope;
  final bool showName;

  @override
  Widget build(BuildContext context) {
    final p = context.ui;
    final t = Theme.of(context).textTheme;
    final role = scope.profile.role.replaceAll('_', ' ');
    return PopupMenuButton<String>(
      tooltip: 'Account: ${scope.profile.name}',
      position: PopupMenuPosition.under,
      onSelected: (v) {
        if (v == 'signout') scope.signOut?.call();
      },
      itemBuilder: (_) => [
        PopupMenuItem(
          enabled: false,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(scope.profile.name, style: t.titleSmall),
            Text('${role[0].toUpperCase()}${role.substring(1)} · ${scope.profile.facility}', style: t.bodySmall),
          ]),
        ),
        const PopupMenuDivider(),
        ...themeModeMenuItems<String>(context),
        const PopupMenuDivider(),
        if (scope.signOut != null)
          PopupMenuItem(
            value: 'signout',
            child: Row(children: [
              Icon(Icons.logout, size: 18, color: p.mutedForeground),
              const SizedBox(width: NkwaSpace.s3),
              const Text('Sign out'),
            ]),
          ),
      ],
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kNkwaTapTarget),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: NkwaSpace.sm),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            if (showName) ...[
              Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(scope.profile.name, style: t.labelMedium),
                Text('${role[0].toUpperCase()}${role.substring(1)}', style: t.bodySmall),
              ]),
              const SizedBox(width: NkwaSpace.s3),
            ],
            CircleAvatar(
              radius: 16,
              backgroundColor: p.primarySubtle,
              child: Text(scope.profile.initials,
                  style: NkwaText.sans(NkwaType.caption, FontWeight.w600,
                      Theme.of(context).brightness == Brightness.light ? p.primary : p.foreground)),
            ),
            const SizedBox(width: 2),
            Icon(Icons.expand_more, size: 18, color: p.mutedForeground),
          ]),
        ),
      ),
    );
  }
}

class _Nav extends StatelessWidget {
  const _Nav({required this.location, this.inDrawer = false});
  final String location;
  final bool inDrawer;

  bool _selected(Destination d) =>
      location == d.path || location.startsWith('${d.path}/') || (d.path == '/worklist' && location.startsWith('/consult'));

  @override
  Widget build(BuildContext context) {
    final items = destinationsFor(AppScope.of(context).profile);
    final groups = [for (final g in NavGroup.values) if (items.any((d) => d.group == g)) g];
    return ListView(padding: const EdgeInsets.fromLTRB(NkwaSpace.s3, NkwaSpace.md, NkwaSpace.s3, NkwaSpace.md), children: [
      if (inDrawer) ...[
        const Padding(padding: EdgeInsets.symmetric(horizontal: NkwaSpace.sm), child: BrandLogo(size: 32)),
        const SizedBox(height: NkwaSpace.lg),
      ],
      for (final (i, g) in groups.indexed) ...[
        if (i > 0) const SizedBox(height: NkwaSpace.md),
        // One group: no heading needed (e.g. lab, pharmacy roles).
        if (groups.length > 1)
          Padding(
            padding: const EdgeInsets.fromLTRB(NkwaSpace.s3, 0, NkwaSpace.s3, NkwaSpace.sm),
            child: Semantics(header: true, child: Text(g.label.toUpperCase(), style: NkwaText.eyebrow(context.ui.mutedForeground))),
          ),
        for (final d in items.where((d) => d.group == g))
          SidebarItem(
            icon: d.icon,
            label: d.label,
            selected: _selected(d),
            onTap: () {
              if (inDrawer) Navigator.of(context).pop();
              context.go(d.path);
            },
          ),
      ],
    ]);
  }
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
                        Expanded(child: Text('$attention offline change(s) need review. Tap to see them.',
                            style: Theme.of(context).textTheme.labelMedium?.copyWith(color: context.ui.danger))),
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
