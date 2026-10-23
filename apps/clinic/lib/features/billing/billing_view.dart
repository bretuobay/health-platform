import 'package:flutter/material.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import '../../app/app_scope.dart';
import 'billing_view_model.dart';

class BillingView extends StatelessWidget {
  const BillingView({super.key});

  @override
  Widget build(BuildContext context) => ViewModelBuilder<BillingViewModel>(
        create: (c) => BillingViewModel(AppScope.of(c).billing, AppScope.of(c).patients)..load(),
        builder: (context, vm) {
          final wide = MediaQuery.sizeOf(context).width >= NkwaBreakpoint.lg;
          final list = _BillList(vm);
          final detail = vm.state.selected == null
              ? const Card(child: EmptyState(icon: Icons.receipt_long_outlined, title: 'Select a patient to see their bill'))
              : _BillDetail(vm);
          return Padding(
            padding: const EdgeInsets.all(NkwaSpace.lg),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              PageHeader(
                title: 'Billing',
                description: 'Charges are added automatically from consultations, labs and prescriptions.',
                actions: [IconButton(onPressed: vm.refresh, icon: const Icon(Icons.refresh), tooltip: 'Refresh')],
              ),
              Expanded(
                child: wide
                    ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        SizedBox(width: 360, child: list),
                        const SizedBox(width: NkwaSpace.md),
                        Expanded(child: SingleChildScrollView(child: detail)),
                      ])
                    : vm.state.selected == null
                        ? list
                        : ListView(children: [
                            TextButton.icon(
                              onPressed: vm.clearSelection,
                              icon: const Icon(Icons.arrow_back),
                              label: const Text('All bills'),
                            ),
                            detail,
                          ]),
              ),
            ]),
          );
        },
      );
}

class _BillList extends StatelessWidget {
  const _BillList(this.vm);
  final BillingViewModel vm;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final rows = vm.visibleRows;
    return Card(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(NkwaSpace.md, NkwaSpace.sm, NkwaSpace.sm, NkwaSpace.sm),
          child: Row(children: [
            Expanded(child: Text('Today · ${rows.length}', style: t.titleMedium)),
            Text('Show paid', style: t.labelMedium),
            Switch(value: vm.state.showSettled, onChanged: vm.toggleSettled),
          ]),
        ),
        const Divider(),
        if (rows.isEmpty)
          const Padding(
            padding: EdgeInsets.all(NkwaSpace.lg),
            child: EmptyState(icon: Icons.task_alt, title: 'No outstanding bills',
                message: 'Bills appear here when a consultation starts.'),
          )
        else
          Flexible(
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: rows.length,
              separatorBuilder: (_, __) => const Divider(),
              itemBuilder: (context, i) {
                final r = rows[i];
                final selected = vm.state.selected?.encounterId == r.encounterId;
                return ListTile(
                  selected: selected,
                  onTap: () => vm.select(r),
                  title: Text(r.patientName, style: t.titleSmall),
                  subtitle: Text('${r.mrn} · ${TimeOfDay.fromDateTime(r.openedAt.toLocal()).format(context)}'),
                  trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(r.balance.cedis, style: t.titleSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
                    const SizedBox(height: 2),
                    r.balance.value == 0
                        ? const StatusPill('Paid', tone: PillTone.success)
                        : StatusPill(r.payer == Payer.nhis ? 'NHIS' : 'Cash',
                            tone: r.payer == Payer.nhis ? PillTone.info : PillTone.neutral),
                  ]),
                );
              },
            ),
          ),
      ]),
    );
  }
}

class _BillDetail extends StatelessWidget {
  const _BillDetail(this.vm);
  final BillingViewModel vm;

  @override
  Widget build(BuildContext context) {
    final b = vm.state.bill;
    final t = Theme.of(context).textTheme;
    if (b == null) return const Card(child: Padding(padding: EdgeInsets.all(NkwaSpace.xl), child: Center(child: CircularProgressIndicator())));
    final money = t.bodyLarge?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(NkwaSpace.md),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(vm.state.selected!.patientName, style: t.titleLarge),
            Text('${vm.state.selected!.mrn}${vm.state.patient != null ? ' · ${vm.state.patient!.phone}' : ''}', style: t.bodyMedium),
            const SizedBox(height: NkwaSpace.md),
            const Divider(),
            for (final c in b.charges)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: NkwaSpace.sm),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(c.description),
                      Text('${c.quantity} × ${c.unit.cedis}', style: t.bodySmall),
                    ]),
                  ),
                  if (c.payer == Payer.nhis) ...[
                    const StatusPill('NHIS', tone: PillTone.info),
                    const SizedBox(width: NkwaSpace.sm),
                  ],
                  SizedBox(width: 96, child: Text(c.amount.cedis, style: money, textAlign: TextAlign.right)),
                ]),
              ),
            const Divider(),
            const SizedBox(height: NkwaSpace.sm),
            if (b.nhisTotal.value > 0) _Total('Covered by NHIS (claimed)', b.nhisTotal, muted: true),
            _Total('Patient pays', b.patientTotal),
            if (b.paid.value > 0) _Total('Paid', b.paid, muted: true),
            const SizedBox(height: NkwaSpace.xs),
            _Total('Balance', b.balance, strong: true),
          ]),
        ),
      ),
      const SizedBox(height: NkwaSpace.md),
      if (vm.state.lastPayment case final p?)
        _Receipt(vm, p)
      else if (b.balance.value > 0)
        _PayPanel(vm, b.balance),
    ]);
  }
}

class _Total extends StatelessWidget {
  const _Total(this.label, this.amount, {this.muted = false, this.strong = false});
  final String label;
  final Pesewas amount;
  final bool muted, strong;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final style = (strong ? t.titleLarge : t.bodyLarge)
        ?.copyWith(color: muted ? context.ui.mutedForeground : null, fontFeatures: const [FontFeature.tabularFigures()]);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(children: [Expanded(child: Text(label, style: style)), Text(amount.cedis, style: style)]),
    );
  }
}

class _PayPanel extends StatefulWidget {
  const _PayPanel(this.vm, this.balance);
  final BillingViewModel vm;
  final Pesewas balance;

  @override
  State<_PayPanel> createState() => _PayPanelState();
}

class _PayPanelState extends State<_PayPanel> {
  late final _amount = TextEditingController(text: (widget.balance.value / 100).toStringAsFixed(2));
  late final _phone = TextEditingController(text: widget.vm.state.momoPhone);

  @override
  void dispose() {
    _amount.dispose();
    _phone.dispose();
    super.dispose();
  }

  Pesewas? get _parsed {
    final v = double.tryParse(_amount.text.replaceAll(',', ''));
    return v == null ? null : Pesewas((v * 100).round());
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    final net = vm.network;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(NkwaSpace.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Take payment', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: NkwaSpace.md),
          SegmentedButton<PaymentMethod>(
            segments: const [
              ButtonSegment(value: PaymentMethod.cash, label: Text('Cash'), icon: Icon(Icons.payments_outlined)),
              ButtonSegment(value: PaymentMethod.momo, label: Text('Mobile money'), icon: Icon(Icons.phone_android)),
            ],
            selected: {vm.state.method},
            onSelectionChanged: (s) => vm.setMethod(s.first),
          ),
          const SizedBox(height: NkwaSpace.md),
          TextField(
            controller: _amount,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Amount', prefixText: 'GH₵ '),
          ),
          if (vm.state.method == PaymentMethod.momo) ...[
            const SizedBox(height: NkwaSpace.md),
            TextField(
              controller: _phone,
              onChanged: vm.setMomoPhone,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                labelText: 'MoMo number',
                helperText: net == null ? 'Enter a Ghana mobile number' : 'Network: ${_networkName(net)}',
              ),
            ),
          ],
          if (vm.state.failure case final f?) ...[
            const SizedBox(height: NkwaSpace.sm),
            Text(f.message, style: TextStyle(color: context.ui.danger)),
          ],
          const SizedBox(height: NkwaSpace.lg),
          FilledButton.icon(
            onPressed: vm.state.busy || (vm.state.method == PaymentMethod.momo && net == null)
                ? null
                : () {
                    final a = _parsed;
                    if (a != null) vm.pay(a);
                  },
            icon: vm.state.busy
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.check),
            label: Text(vm.state.method == PaymentMethod.cash ? 'Record cash payment' : 'Send MoMo prompt'),
          ),
        ]),
      ),
    );
  }

  static String _networkName(MomoNetwork n) => switch (n) {
        MomoNetwork.mtn => 'MTN MoMo',
        MomoNetwork.telecel => 'Telecel Cash',
        MomoNetwork.airteltigo => 'AirtelTigo Money',
      };
}

class _Receipt extends StatelessWidget {
  const _Receipt(this.vm, this.p);
  final BillingViewModel vm;
  final PaymentRecord p;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final ok = p.status == PaymentStatus.succeeded;
    final pending = p.status == PaymentStatus.pending;
    final color = ok ? context.ui.success : pending ? context.ui.warning : context.ui.danger;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(NkwaSpace.lg),
        child: Column(children: [
          Icon(ok ? Icons.check_circle : pending ? Icons.hourglass_top : Icons.cancel, color: color, size: 40),
          const SizedBox(height: NkwaSpace.sm),
          Text(ok ? '${p.amount.cedis} received' : pending ? 'Waiting for patient to approve' : 'Payment failed',
              style: t.titleLarge),
          if (vm.state.lastMessage.isNotEmpty) Text(vm.state.lastMessage, style: t.bodyMedium),
          if (p.providerRef != null) Text('Ref ${p.providerRef}', style: t.bodySmall),
          const SizedBox(height: NkwaSpace.lg),
          Wrap(spacing: NkwaSpace.sm, children: [
            OutlinedButton.icon(onPressed: () {}, icon: const Icon(Icons.print_outlined), label: const Text('Print receipt')),
            OutlinedButton.icon(onPressed: () {}, icon: const Icon(Icons.sms_outlined), label: const Text('SMS receipt')),
          ]),
        ]),
      ),
    );
  }
}
