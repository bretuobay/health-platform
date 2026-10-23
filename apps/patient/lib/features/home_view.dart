import 'package:flutter/material.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import 'home_view_model.dart';
import 'privacy_view.dart';
import 'session_view_model.dart';

/// Mobile-first home: one profile at a time, switchable; bottom tabs.
class HomeView extends StatefulWidget {
  const HomeView({super.key, required this.session});
  final SessionViewModel session;

  @override
  State<HomeView> createState() => _HomeViewState();
}

class _HomeViewState extends State<HomeView> {
  int tab = 0;

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final p = s.state.current!;
    return ViewModelBuilder<HomeViewModel>(
      key: ValueKey(p.id), // a new ViewModel per profile
      create: (_) => HomeViewModel(s.state.portal!, p)..load(),
      builder: (context, vm) {
        final pages = [_QueueTab(vm), _ResultsTab(vm), _MedicinesTab(vm), _BillsTab(vm, s.state.phone)];
        return Scaffold(
          appBar: AppBar(
            // Phones: mark only, so the family switcher and actions keep their room.
            title: BrandLogo(size: 28, markOnly: MediaQuery.sizeOf(context).width < NkwaBreakpoint.sm),
            actions: [
              if (s.state.profiles.length > 1)
                PopupMenuButton<Profile>(
                  tooltip: 'Switch family member',
                  onSelected: s.select,
                  itemBuilder: (_) => [
                    for (final x in s.state.profiles)
                      PopupMenuItem(value: x, child: Text('${x.name} · ${x.ageAt(DateTime.now())} yrs')),
                  ],
                  child: Container(
                    constraints: const BoxConstraints(minHeight: kNkwaTapTarget),
                    padding: const EdgeInsets.symmetric(horizontal: NkwaSpace.sm),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      CircleAvatar(radius: 14, backgroundColor: context.ui.primarySubtle,
                          child: Text(p.firstName[0], style: NkwaText.sans(NkwaType.caption, FontWeight.w600, context.ui.primary))),
                      const SizedBox(width: NkwaSpace.xs),
                      Text(p.firstName),
                      const Icon(Icons.arrow_drop_down),
                    ]),
                  ),
                ),
              const ThemeModeButton(),
              IconButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => PrivacyView(repo: s.state.portal!.privacy, profile: p))),
                icon: const Icon(Icons.shield_outlined),
                tooltip: 'Privacy',
              ),
              IconButton(onPressed: s.signOut, icon: const Icon(Icons.logout), tooltip: 'Sign out'),
            ],
          ),
          body: !vm.state.loaded
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(onRefresh: vm.refresh, child: pages[tab]),
          bottomNavigationBar: NavigationBar(
            selectedIndex: tab,
            onDestinationSelected: (i) => setState(() => tab = i),
            destinations: [
              const NavigationDestination(icon: Icon(Icons.confirmation_number_outlined), label: 'Queue'),
              NavigationDestination(
                icon: Badge(isLabelVisible: vm.state.results.any((r) => r.anyAbnormal), child: const Icon(Icons.science_outlined)),
                label: 'Results'),
              const NavigationDestination(icon: Icon(Icons.medication_outlined), label: 'Medicines'),
              NavigationDestination(
                icon: Badge(isLabelVisible: vm.owed.value > 0, child: const Icon(Icons.receipt_long_outlined)), label: 'Bills'),
            ],
          ),
        );
      },
    );
  }
}

ListView _page(BuildContext context, String title, List<Widget> children) => ListView(
      padding: const EdgeInsets.all(NkwaSpace.md),
      children: [PageHeader(title: title), ...children],
    );

class _QueueTab extends StatelessWidget {
  const _QueueTab(this.vm);
  final HomeViewModel vm;

  @override
  Widget build(BuildContext context) {
    final q = vm.state.queue;
    final t = Theme.of(context).textTheme;
    if (q == null || !q.active) {
      return _page(context, 'Queue', [
        Card(child: EmptyState(icon: Icons.event_seat_outlined, title: 'Not in a queue today',
            message: 'When ${vm.profile.firstName} checks in at the hospital, the number and waiting time show here.')),
      ]);
    }
    final ui = context.ui;
    return _page(context, 'Queue', [
      // Called: mint wash with a primary outline and primary text, the brand's "this is you" state.
      Card(
        color: q.called ? ui.wash : null,
        shape: q.called
            ? RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(NkwaRadius.lg), side: BorderSide(color: ui.primary, width: 2))
            : null,
        child: Padding(
          padding: const EdgeInsets.all(NkwaSpace.lg),
          child: Column(children: [
            Semantics(
              liveRegion: q.called,
              child: Text(q.called ? 'It is your turn' : 'Your number',
                  style: q.called ? t.titleMedium?.copyWith(color: ui.primary) : t.titleMedium),
            ),
            const SizedBox(height: NkwaSpace.sm),
            TokenNumber(q.number!, size: 64, emphasis: true),
            const SizedBox(height: NkwaSpace.sm),
            if (q.called)
              Text('Please go to ${q.room ?? 'the consulting room'} now', style: t.titleLarge?.copyWith(color: ui.primary), textAlign: TextAlign.center)
            else ...[
              Text('${q.position! - 1} ahead of you', style: t.titleLarge),
              Text('About ${q.etaMinutes} minutes', style: t.bodyLarge),
            ],
            if (q.nowServing != null && !q.called) ...[
              const SizedBox(height: NkwaSpace.md),
              Text('Now serving ${q.nowServing}', style: t.bodySmall),
            ],
          ]),
        ),
      ),
      const SizedBox(height: NkwaSpace.sm),
      Text('Updates automatically. We will also text you when it is your turn.', style: t.bodyMedium, textAlign: TextAlign.center),
    ]);
  }
}

class _ResultsTab extends StatelessWidget {
  const _ResultsTab(this.vm);
  final HomeViewModel vm;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return _page(context, 'Results', [
      if (vm.state.results.isEmpty)
        const Card(child: EmptyState(icon: Icons.science_outlined, title: 'No results yet',
            message: 'Results appear here once the laboratory has checked them.')),
      for (final r in vm.state.results)
        Padding(
          padding: const EdgeInsets.only(bottom: NkwaSpace.sm),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(NkwaSpace.md),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(child: Text(r.test, style: t.titleMedium)),
                  Text(MaterialLocalizations.of(context).formatMediumDate(r.verifiedAt), style: t.bodySmall),
                ]),
                const SizedBox(height: NkwaSpace.sm),
                for (final l in r.lines)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: NkwaSpace.xs),
                    child: Row(children: [
                      Expanded(child: Text(l.name)),
                      Text('${l.value}${l.unit != null ? ' ${l.unit}' : ''}',
                          style: t.titleSmall?.copyWith(color: l.abnormal ? context.ui.warning : null)),
                      if (l.abnormal) ...[
                        const SizedBox(width: NkwaSpace.sm),
                        StatusPill(l.critical ? 'Urgent' : l.flag == 'low' ? 'Low' : l.flag == 'high' ? 'High' : 'Not normal',
                            tone: l.critical ? PillTone.critical : PillTone.warning),
                      ],
                    ]),
                  ),
                if (r.anyAbnormal) ...[
                  const SizedBox(height: NkwaSpace.sm),
                  Text('Some values are outside the usual range. Your doctor will explain what this means for you.',
                      style: t.bodySmall),
                ],
              ]),
            ),
          ),
        ),
    ]);
  }
}

class _MedicinesTab extends StatelessWidget {
  const _MedicinesTab(this.vm);
  final HomeViewModel vm;

  @override
  Widget build(BuildContext context) => _page(context, 'Medicines', [
        if (vm.state.medicines.isEmpty) const Card(child: EmptyState(icon: Icons.medication_outlined, title: 'No medicines')),
        for (final m in vm.state.medicines)
          Card(
            margin: const EdgeInsets.only(bottom: NkwaSpace.sm),
            child: ListTile(
              leading: const Icon(Icons.medication_outlined),
              title: Text(m.drug),
              subtitle: Text([if (m.instructions != null) m.instructions!, if (m.frequency != null) m.frequency!.toUpperCase(),
                  'qty ${m.quantity}'].join(' · ')),
              trailing: StatusPill(m.status == 'dispensed' ? 'Collected' : 'Collect at pharmacy',
                  tone: m.status == 'dispensed' ? PillTone.success : PillTone.info),
            ),
          ),
      ]);
}

class _BillsTab extends StatefulWidget {
  const _BillsTab(this.vm, this.phone);
  final HomeViewModel vm;
  final String phone;

  @override
  State<_BillsTab> createState() => _BillsTabState();
}

class _BillsTabState extends State<_BillsTab> {
  late final _momo = TextEditingController(text: widget.phone);

  @override
  void dispose() {
    _momo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    final t = Theme.of(context).textTheme;
    return _page(context, 'Bills', [
      if (vm.state.bills.isEmpty) const Card(child: EmptyState(icon: Icons.receipt_long_outlined, title: 'No bills')),
      if (vm.state.failure case final f?) Text(f.message, style: TextStyle(color: context.ui.danger)),
      for (final b in vm.state.bills)
        Card(
          margin: const EdgeInsets.only(bottom: NkwaSpace.sm),
          child: Padding(
            padding: const EdgeInsets.all(NkwaSpace.md),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Visit on ${MaterialLocalizations.of(context).formatMediumDate(b.date)}', style: t.titleMedium),
              const SizedBox(height: NkwaSpace.sm),
              for (final (desc, amt, payer) in b.lines)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(children: [
                    Expanded(child: Text(desc)),
                    if (payer == Payer.nhis) const Padding(padding: EdgeInsets.only(right: NkwaSpace.sm), child: StatusPill('NHIS', tone: PillTone.info)),
                    Text(amt.cedis),
                  ]),
                ),
              const Divider(),
              Row(children: [
                Expanded(child: Text(b.balance.value == 0 ? 'Nothing to pay' : 'To pay', style: t.titleMedium)),
                Text(b.balance.cedis, style: t.titleMedium),
              ]),
              if (b.nhis.value > 0) Text('${b.nhis.cedis} covered by NHIS', style: t.bodySmall),
              if (b.balance.value > 0) ...[
                const SizedBox(height: NkwaSpace.md),
                TextField(controller: _momo, keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(labelText: 'Mobile money number')),
                const SizedBox(height: NkwaSpace.sm),
                FilledButton.icon(
                  onPressed: vm.state.paying != null ? null : () async {
                    final message = await vm.pay(b, _momo.text);
                    if (message != null && context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
                    }
                  },
                  icon: vm.state.paying == b.encounterId
                      ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.phone_android),
                  label: Text('Pay ${b.balance.cedis} with MoMo'),
                ),
              ],
            ]),
          ),
        ),
    ]);
  }
}
