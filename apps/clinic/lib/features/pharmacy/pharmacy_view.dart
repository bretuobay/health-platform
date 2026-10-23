import 'package:flutter/material.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import '../../app/app_scope.dart';
import 'pharmacy_view_model.dart';

class PharmacyView extends StatelessWidget {
  const PharmacyView({super.key});

  @override
  Widget build(BuildContext context) => ViewModelBuilder<PharmacyViewModel>(
        create: (c) => PharmacyViewModel(AppScope.of(c).pharmacy)..load(),
        builder: (context, vm) {
          final canStock = AppScope.of(context).profile.can('pharmacy:stock');
          return DefaultTabController(
            length: canStock ? 2 : 1,
            child: Padding(
              padding: const EdgeInsets.all(NkwaSpace.lg),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                PageHeader(
                  title: 'Pharmacy',
                  description: 'Dispense first-expiry-first-out. Expired stock is never issued.',
                  actions: [IconButton(onPressed: vm.refresh, icon: const Icon(Icons.refresh), tooltip: 'Refresh')],
                ),
                if (vm.state.failure case final f?) ...[
                  Text(f.message, style: TextStyle(color: context.ui.danger)),
                  const SizedBox(height: NkwaSpace.sm),
                ],
                // Phones: equal-width tabs so neither is pushed off-screen.
                Builder(builder: (context) {
                  final wide = MediaQuery.sizeOf(context).width >= NkwaBreakpoint.md;
                  return TabBar(
                    isScrollable: wide,
                    tabAlignment: wide ? TabAlignment.start : TabAlignment.fill,
                    tabs: [
                      Tab(text: 'Prescriptions (${vm.state.queue.length})'),
                      if (canStock) Tab(text: vm.alertCount == 0 ? 'Stock' : 'Stock · ${vm.alertCount} alerts'),
                    ],
                  );
                }),
                const SizedBox(height: NkwaSpace.md),
                Expanded(child: TabBarView(children: [_Queue(vm), if (canStock) _Stock(vm)])),
              ]),
            ),
          );
        },
      );
}

Future<void> _showOutcome(BuildContext context, Future<String?> action) async {
  final message = await action;
  if (message != null && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}

class _Queue extends StatelessWidget {
  const _Queue(this.vm);
  final PharmacyViewModel vm;

  @override
  Widget build(BuildContext context) {
    if (vm.state.queue.isEmpty) {
      return const Card(child: EmptyState(icon: Icons.medication_outlined, title: 'No prescriptions waiting'));
    }
    final t = Theme.of(context).textTheme;
    return ListView.separated(
      itemCount: vm.state.queue.length,
      separatorBuilder: (_, __) => const SizedBox(height: NkwaSpace.sm),
      itemBuilder: (context, i) {
        final rx = vm.state.queue[i];
        final owes = rx.payer == Payer.cash && rx.balance.value > 0;
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(NkwaSpace.md),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${rx.drug} × ${rx.quantity}${rx.unit != null ? ' ${rx.unit}' : ''}', style: t.titleMedium),
                  if (rx.instructions != null) Text(rx.instructions!, style: t.bodyLarge),
                  const SizedBox(height: NkwaSpace.xs),
                  Text('${rx.patientName} · ${rx.mrn}', style: t.bodyMedium),
                  const SizedBox(height: NkwaSpace.sm),
                  Wrap(spacing: NkwaSpace.sm, runSpacing: NkwaSpace.xs, children: [
                    StatusPill(rx.payer == Payer.nhis ? 'NHIS' : 'Cash', tone: rx.payer == Payer.nhis ? PillTone.info : PillTone.neutral),
                    if (owes) StatusPill('Balance ${rx.balance.cedis}: send to billing first', tone: PillTone.warning),
                    rx.inStock
                        ? StatusPill('${rx.available} in stock', tone: PillTone.success)
                        : StatusPill('Only ${rx.available} usable in stock', tone: PillTone.critical),
                  ]),
                ]),
              ),
              const SizedBox(width: NkwaSpace.md),
              FilledButton.icon(
                onPressed: vm.state.busyOrder != null || !rx.inStock ? null : () => _showOutcome(context, vm.dispense(rx)),
                icon: vm.state.busyOrder == rx.orderId
                    ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.check),
                label: const Text('Dispense'),
              ),
            ]),
          ),
        );
      },
    );
  }
}

class _Stock extends StatelessWidget {
  const _Stock(this.vm);
  final PharmacyViewModel vm;

  static String _alert(StockAlert a) => switch (a) {
        StockAlert.lowStock => 'Reorder',
        StockAlert.expiringSoon => 'Expiring soon',
        StockAlert.expiredOnShelf => 'Expired on shelf: quarantine',
      };

  Future<void> _receive(BuildContext context, StockItem item) async {
    final batch = TextEditingController(), qty = TextEditingController();
    DateTime? exp;
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text('Receive ${item.name}'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: batch, decoration: const InputDecoration(labelText: 'Batch number')),
            const SizedBox(height: NkwaSpace.s3),
            TextField(controller: qty, keyboardType: TextInputType.number,
                decoration: InputDecoration(labelText: 'Quantity', suffixText: item.unit ?? '')),
            const SizedBox(height: NkwaSpace.s3),
            OutlinedButton.icon(
              onPressed: () async {
                final d = await showDatePicker(context: c, firstDate: DateTime.now(), lastDate: DateTime(2035),
                    initialDate: DateTime.now().add(const Duration(days: 365)));
                if (d != null) set(() => exp = d);
              },
              icon: const Icon(Icons.event),
              label: Text(exp == null ? 'Expiry date' : 'Expires ${MaterialLocalizations.of(c).formatShortDate(exp!)}'),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                final q = int.tryParse(qty.text);
                if (batch.text.trim().isEmpty || q == null || exp == null) return;
                final message = await vm.receive(item, batch.text.trim(), exp!, q);
                if (message != null && c.mounted) Navigator.pop(c);
                if (message != null && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
                }
              },
              child: const Text('Receive'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final items = [...vm.state.stock]..sort((a, b) => b.alerts.length.compareTo(a.alerts.length));
    return ListView.separated(
      itemCount: items.length,
      separatorBuilder: (_, __) => const SizedBox(height: NkwaSpace.sm),
      itemBuilder: (context, i) {
        final s = items[i];
        return Card(
          child: ExpansionTile(
            shape: const Border(),
            title: Text(s.name, style: t.titleSmall),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: NkwaSpace.xs),
              child: Wrap(spacing: NkwaSpace.sm, runSpacing: NkwaSpace.xs, children: [
                Text('${s.usable} usable · reorder at ${s.reorderLevel}', style: t.bodyMedium),
                for (final a in s.alerts)
                  StatusPill(_alert(a), tone: a == StockAlert.lowStock ? PillTone.warning : PillTone.critical),
              ]),
            ),
            trailing: OutlinedButton(onPressed: () => _receive(context, s), child: const Text('Receive')),
            children: [
              for (final b in s.batches)
                ListTile(
                  dense: true,
                  title: Text('Batch ${b.batchNo}'),
                  subtitle: Text('Expires ${MaterialLocalizations.of(context).formatMediumDate(b.expiresOn)}'),
                  trailing: Text('${b.quantity}', style: t.titleSmall),
                  leading: Icon(
                    b.expiresOn.isBefore(DateTime.now()) ? Icons.block : Icons.inventory_2_outlined,
                    color: b.expiresOn.isBefore(DateTime.now()) ? context.ui.danger : context.ui.mutedForeground,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
