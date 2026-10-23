import 'package:flutter/material.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import '../../app/app_scope.dart';
import '../front_desk/front_desk_view_model.dart' show servicePoints;
import 'queue_board_view_model.dart';

/// Waiting-hall display. Built for a TV across the room: huge numbers,
/// first name + initial only, no clinical details.
class QueueBoardView extends StatelessWidget {
  const QueueBoardView({super.key});

  @override
  Widget build(BuildContext context) => ViewModelBuilder<QueueBoardViewModel>(
        create: (c) => QueueBoardViewModel(AppScope.of(c).queue)..load(),
        builder: (context, vm) {
          final text = Theme.of(context).textTheme;
          final b = vm.state.board;
          return Padding(
            padding: const EdgeInsets.all(NkwaSpace.lg),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Row(children: [
                Expanded(child: Semantics(header: true, child: Text(servicePoints[vm.state.servicePoint] ?? vm.state.servicePoint, style: text.headlineMedium))),
                DropdownButton<String>(
                  value: vm.state.servicePoint,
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
                    final serving = _NowServing(b.nowServing, highlight: vm.state.lastCalled);
                    final waiting = _Waiting(b.waiting);
                    return c.maxWidth >= 840
                        ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Expanded(flex: 5, child: serving),
                            const SizedBox(width: NkwaSpace.lg),
                            Expanded(flex: 4, child: waiting),
                          ])
                        : ListView(children: [serving, const SizedBox(height: NkwaSpace.lg), waiting]);
                  }),
                ),
              const SizedBox(height: NkwaSpace.sm),
              // Read from the waiting hall: body size, not a caption.
              Center(
                child: Text('Emergencies, the elderly, pregnant women and young children are seen first.',
                    style: text.bodyMedium, textAlign: TextAlign.center),
              ),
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
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NkwaRadius.lg)), // no outline on the filled card
      child: Padding(
        padding: const EdgeInsets.all(NkwaSpace.lg),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text('NOW SERVING', style: NkwaText.eyebrow(scheme.onPrimary).copyWith(fontSize: 14, letterSpacing: 1.6)),
          const SizedBox(height: NkwaSpace.md),
          if (tokens.isEmpty)
            Text('Please wait to be called', style: NkwaText.display((24, 32), FontWeight.w600, scheme.onPrimary)),
          for (final t in tokens)
            AnimatedContainer(
              duration: const Duration(milliseconds: 400),
              margin: const EdgeInsets.only(bottom: NkwaSpace.sm),
              padding: const EdgeInsets.symmetric(horizontal: NkwaSpace.md, vertical: NkwaSpace.sm),
              decoration: BoxDecoration(
                // The just-called number flips to the subtle brand fill: emphasis without borrowing a status colour.
                color: t.number == highlight ? context.ui.primarySubtle : scheme.onPrimary.withValues(alpha: .08),
                borderRadius: BorderRadius.circular(NkwaRadius.lg),
              ),
              child: DefaultTextStyle.merge(
                style: TextStyle(color: t.number == highlight ? context.ui.primary : scheme.onPrimary),
                // TV: one line. Phone/tablet portrait: number above, name and room below.
                child: LayoutBuilder(builder: (context, c) {
                  final number = Text(t.number,
                      style: NkwaText.display(c.maxWidth < 480 ? (44, 52) : (56, 64), FontWeight.w700, null)
                          .copyWith(fontFeatures: NkwaText.tabular));
                  final name = Expanded(
                      child: Text(t.patientName, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: NkwaText.sans(c.maxWidth < 480 ? (18, 24) : (24, 32), FontWeight.w500, null)));
                  final room = Text(t.room ?? '', style: NkwaText.display(c.maxWidth < 480 ? (20, 28) : (28, 36), FontWeight.w700, null));
                  return c.maxWidth < 480
                      ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [number, Row(children: [name, room])])
                      : Row(children: [number, const SizedBox(width: NkwaSpace.lg), name, room]);
                }),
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
          SectionHeader('Next · ${tokens.length} waiting', style: SectionStyle.heading),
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
