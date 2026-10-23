import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import 'app_scope.dart';

class Destination {
  const Destination(this.path, this.label, this.icon);
  final String path, label;
  final IconData icon;
}

const destinations = [
  Destination('/front-desk', 'Front desk', Icons.badge_outlined),
  Destination('/worklist', 'Consult', Icons.medical_services_outlined),
  Destination('/billing', 'Billing', Icons.receipt_long_outlined),
  Destination('/queue', 'Queue board', Icons.tv_outlined),
];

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
                  child: Text(scope.facilityName, style: Theme.of(context).textTheme.labelMedium),
                ),
              CircleAvatar(
                radius: 16,
                backgroundColor: p.primarySubtle,
                child: Text('FD', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.primary)),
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
        for (final d in destinations)
          SidebarItem(
            icon: d.icon,
            label: d.label,
            selected: location.startsWith(d.path) || (d.path == '/worklist' && location.startsWith('/consult')),
            onTap: () {
              if (inDrawer) Navigator.of(context).pop();
              context.go(d.path);
            },
          ),
      ]);
}
