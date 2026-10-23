import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import '../../app/app_scope.dart';
import '../../app/view_model_builder.dart';
import '../queue/queue_board_view_model.dart';

/// Clinician's view of the same queue: call next, start, finish, no-show.
/// One primary action at a time keeps it to one tap per patient.
class WorklistView extends StatefulWidget {
  const WorklistView({super.key});

  @override
  State<WorklistView> createState() => _WorklistViewState();
}

class _WorklistViewState extends State<WorklistView> {
  String room = 'Room 1';

  Future<void> _run(BuildContext context, Future<Result<QueueToken>> action) async {
    final messenger = ScaffoldMessenger.of(context);
    if (await action case Err(:final failure)) {
      messenger.showSnackBar(SnackBar(content: Text(failure.message)));
    }
  }

  /// Marks the patient as in consultation, opens (or resumes) the encounter
  /// for this token, and goes to the consult screen.
  Future<void> _start(BuildContext context, QueueBoardViewModel vm, QueueToken t) async {
    final messenger = ScaffoldMessenger.of(context);
    if (await vm.move(t, TokenStatus.inConsult) case Err(:final failure)) {
      messenger.showSnackBar(SnackBar(content: Text(failure.message)));
      return;
    }
    if (context.mounted) await _open(context, t);
  }

  Future<void> _open(BuildContext context, QueueToken t) async {
    final messenger = ScaffoldMessenger.of(context);
    final patientId = t.patientId;
    if (patientId == null) return;
    switch (await AppScope.of(context).encounters.open(patientId: patientId, tokenId: t.id)) {
      case Ok(:final value):
        if (context.mounted) context.go('/consult/${value.id}');
      case Err(:final failure):
        messenger.showSnackBar(SnackBar(content: Text(failure.message)));
    }
  }

  @override
  Widget build(BuildContext context) => ViewModelBuilder<QueueBoardViewModel>(
        create: (c) => QueueBoardViewModel(AppScope.of(c).queue),
        builder: (context, vm) {
          final b = vm.board;
          final text = Theme.of(context).textTheme;
          final mine = b?.nowServing.where((t) => t.room == room).toList() ?? const [];
          return ListView(padding: const EdgeInsets.all(NkwaSpace.lg), children: [
            Row(children: [
              Expanded(child: Text('My consultations', style: text.headlineSmall)),
              DropdownButton<String>(
                value: room,
                underline: const SizedBox.shrink(),
                onChanged: (v) => setState(() => room = v!),
                items: [for (var i = 1; i <= 6; i++) DropdownMenuItem(value: 'Room $i', child: Text('Room $i'))],
              ),
            ]),
            const SizedBox(height: NkwaSpace.lg),
            if (b == null) const Center(child: CircularProgressIndicator()),
            if (b != null && mine.isEmpty)
              Card(
                child: EmptyState(
                  icon: Icons.campaign_outlined,
                  title: b.waiting.isEmpty ? 'No one waiting' : '${b.waiting.length} waiting',
                  message: b.waiting.isEmpty ? null : 'Next: ${b.waiting.first.number}, ${b.waiting.first.patientName}',
                  action: FilledButton.icon(
                    onPressed: b.waiting.isEmpty ? null : () => _run(context, vm.callNext(room)),
                    icon: const Icon(Icons.campaign),
                    label: const Text('Call next patient'),
                  ),
                ),
              ),
            for (final t in mine)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(NkwaSpace.lg),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      TokenNumber(t.number, emphasis: true),
                      const SizedBox(width: NkwaSpace.md),
                      Expanded(child: Text(t.patientName, style: text.titleLarge)),
                      StatusPill(t.status == TokenStatus.called ? 'Called' : 'In consultation',
                          tone: t.status == TokenStatus.called ? PillTone.warning : PillTone.success),
                    ]),
                    const SizedBox(height: NkwaSpace.lg),
                    Wrap(spacing: NkwaSpace.sm, runSpacing: NkwaSpace.sm, children: [
                      if (t.status == TokenStatus.called) ...[
                        FilledButton.icon(
                          onPressed: () => _start(context, vm, t),
                          icon: const Icon(Icons.play_arrow),
                          label: const Text('Patient arrived: start'),
                        ),
                        OutlinedButton(onPressed: () => _run(context, vm.move(t, TokenStatus.waiting)), child: const Text('Recall later')),
                        TextButton(onPressed: () => _run(context, vm.move(t, TokenStatus.noShow)), child: const Text('No show')),
                      ] else ...[
                        FilledButton.icon(
                          onPressed: () => _open(context, t),
                          icon: const Icon(Icons.edit_note),
                          label: const Text('Open consultation'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _run(context, vm.move(t, TokenStatus.done)),
                          icon: const Icon(Icons.check),
                          label: const Text('Finish'),
                        ),
                      ],
                    ]),
                  ]),
                ),
              ),
            if (b != null && b.waiting.isNotEmpty) ...[
              const SizedBox(height: NkwaSpace.lg),
              SectionHeader('Waiting · ${b.waiting.length}'),
              for (final t in b.waiting)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: SizedBox(width: 72, child: TokenNumber(t.number, size: 20)),
                  title: Text(t.patientName),
                  trailing: t.priority == TokenPriority.normal
                      ? Text('~${t.etaMinutes} min')
                      : StatusPill(t.priority.name, tone: t.priority == TokenPriority.emergency ? PillTone.critical : PillTone.warning),
                ),
            ],
          ]);
        },
      );
}
