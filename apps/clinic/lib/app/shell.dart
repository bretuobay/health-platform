import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import 'app_scope.dart';

class Destination {
  const Destination(this.path, this.label, this.icon, this.selectedIcon);
  final String path, label;
  final IconData icon, selectedIcon;
}

const destinations = [
  Destination('/front-desk', 'Front desk', Icons.badge_outlined, Icons.badge),
  Destination('/worklist', 'Consult', Icons.medical_services_outlined, Icons.medical_services),
  Destination('/queue', 'Queue board', Icons.tv_outlined, Icons.tv),
];

/// Adaptive shell: navigation rail on tablets/desktops (≥ 840dp), bottom
/// navigation bar on phones. Same destinations, same order.
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.location, required this.child});
  final String location;
  final Widget child;

  int get _index => destinations.indexWhere((d) => location.startsWith(d.path)).clamp(0, destinations.length - 1);

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 840;
    void go(int i) => context.go(destinations[i].path);

    final body = Column(children: [
      if (scope.demo)
        Material(
          color: Theme.of(context).colorScheme.primaryContainer,
          child: const Padding(
            padding: EdgeInsets.symmetric(vertical: 4),
            child: Center(child: Text('Demo mode: sample patients, nothing is saved')),
          ),
        ),
      Expanded(child: child),
    ]);

    if (!wide) {
      return Scaffold(
        appBar: AppBar(title: _Brand(facility: scope.facilityName)),
        body: body,
        bottomNavigationBar: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: go,
          destinations: [
            for (final d in destinations)
              NavigationDestination(icon: Icon(d.icon), selectedIcon: Icon(d.selectedIcon), label: d.label),
          ],
        ),
      );
    }
    return Scaffold(
      body: Row(children: [
        NavigationRail(
          selectedIndex: _index,
          onDestinationSelected: go,
          labelType: NavigationRailLabelType.all,
          leading: const Padding(padding: EdgeInsets.symmetric(vertical: NkwaSpace.md), child: _Mark()),
          destinations: [
            for (final d in destinations)
              NavigationRailDestination(icon: Icon(d.icon), selectedIcon: Icon(d.selectedIcon), label: Text(d.label)),
          ],
        ),
        const VerticalDivider(width: 1),
        Expanded(child: body),
      ]),
    );
  }
}

class _Mark extends StatelessWidget {
  const _Mark();

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Nkwa Health',
        child: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(color: NkwaColors.primary, borderRadius: BorderRadius.circular(NkwaRadius.lg)),
          alignment: Alignment.center,
          child: const Text('N', style: TextStyle(color: NkwaColors.onPrimary, fontWeight: FontWeight.w800, fontSize: 20)),
        ),
      );
}

class _Brand extends StatelessWidget {
  const _Brand({required this.facility});
  final String facility;

  @override
  Widget build(BuildContext context) => Row(children: [
        const _Mark(),
        const SizedBox(width: NkwaSpace.md),
        Flexible(child: Text(facility, overflow: TextOverflow.ellipsis)),
      ]);
}
