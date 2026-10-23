import 'package:flutter/material.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import '../../app/app_scope.dart';
import '../../app/view_model_builder.dart';
import '../front_desk/front_desk_view_model.dart' show servicePoints;
import 'queue_board_view_model.dart';

/// Waiting-hall display. Built for a TV across the room: huge numbers,
/// first name + initial only, no clinical details.
class QueueBoardView extends StatelessWidget {
  const QueueBoardView({super.key});

  @override
  Widget build(BuildContext context) => ViewModelBuilder<QueueBoardViewModel>(
        create: (c) => QueueBoardViewModel(AppScope.of(c).queue),
        builder: (context, vm) {
          final scheme = Theme.of(context).colorScheme;
          final text = Theme.of(context).textTheme;
          final b = vm.board;
          return Padding(
            padding: const EdgeInsets.all(NkwaSpace.lg),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Text(servicePoints[vm.servicePoint] ?? vm.servicePoint, style: text.headlineMedium)),
                DropdownButton<String>(
                  value: vm.servicePoint,
                  underline: const SizedBox.shrink(),
                  onChanged: (v) => vm.selectServicePoint(v!),
                  items: [for (final e in servicePoints.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                ),
              ]),
              const SizedBox(height: NkwaSpace.lg),
              if (b == null)
                const Expanded(child: Center(child: CircularProgressIndicator()))
              else
                Expanded(
                  child: LayoutBuilder(builder: (context, c) {
                    final serving = _NowServing(b.nowServing, highlight: vm.lastCalled);
                    final waiting = _Waiting(b.waiting);
                    return c.maxWidth >= 840
                        ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                            Expanded(flex: 5, child: serving),
                            const SizedBox(width: NkwaSpace.lg),
                            Expanded(flex: 4, child: waiting),
                          ])
                        : ListView(children: [serving, const SizedBox(height: NkwaSpace.lg), waiting]);
                  }),
                ),
              const SizedBox(height: NkwaSpace.sm),
              Text('Emergencies, the elderly, pregnant women and young children are seen first.',
                  style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant), textAlign: TextAlign.center),
            ]),
          );
        },
      );
}

class _NowServing extends StatelessWidget {
  const _NowServing(this.tokens, {this.highlight});
  final List<QueueToken> tokens;
  final String? highlight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.primary,
      child: Padding(
        padding: const EdgeInsets.all(NkwaSpace.lg),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text('NOW SERVING', style: TextStyle(color: scheme.onPrimary.withValues(alpha: .8), letterSpacing: 2, fontWeight: FontWeight.w700)),
          const SizedBox(height: NkwaSpace.md),
          if (tokens.isEmpty)
            Text('Please wait to be called', style: TextStyle(color: scheme.onPrimary, fontSize: 24)),
          for (final t in tokens)
            AnimatedContainer(
              duration: const Duration(milliseconds: 400),
              margin: const EdgeInsets.only(bottom: NkwaSpace.sm),
              padding: const EdgeInsets.symmetric(horizontal: NkwaSpace.md, vertical: NkwaSpace.sm),
              decoration: BoxDecoration(
                color: t.number == highlight ? NkwaColors.warningBright : scheme.onPrimary.withValues(alpha: .08),
                borderRadius: BorderRadius.circular(NkwaRadius.lg),
              ),
              child: DefaultTextStyle.merge(
                style: TextStyle(color: t.number == highlight ? NkwaColors.ink : scheme.onPrimary),
                child: Row(children: [
                  Text(t.number, style: const TextStyle(fontSize: 56, fontWeight: FontWeight.w800,
                      fontFeatures: [FontFeature.tabularFigures()])),
                  const SizedBox(width: NkwaSpace.lg),
                  Expanded(child: Text(t.patientName, style: const TextStyle(fontSize: 24))),
                  Text(t.room ?? '', style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w700)),
                ]),
              ),
            ),
        ]),
      ),
    );
  }
}

class _Waiting extends StatelessWidget {
  const _Waiting(this.tokens);
  final List<QueueToken> tokens;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(NkwaSpace.lg),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          SectionHeader('Next · ${tokens.length} waiting'),
          if (tokens.isEmpty) const EmptyState(icon: Icons.event_seat_outlined, title: 'No one waiting'),
          for (final t in tokens.take(8))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: NkwaSpace.sm),
              child: Row(children: [
                SizedBox(width: 120, child: TokenNumber(t.number, size: 32)),
                Expanded(child: Text(t.patientName, style: text.titleMedium)),
                if (t.priority != TokenPriority.normal) ...[
                  StatusPill(t.priority == TokenPriority.emergency ? 'Emergency' : 'Priority',
                      tone: t.priority == TokenPriority.emergency ? PillTone.critical : PillTone.warning),
                  const SizedBox(width: NkwaSpace.sm),
                ],
                Text('~${t.etaMinutes} min', style: text.titleMedium),
              ]),
            ),
        ]),
      ),
    );
  }
}
