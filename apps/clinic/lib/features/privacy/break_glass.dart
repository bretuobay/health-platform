import 'package:flutter/material.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import '../../app/app_scope.dart';

/// Shown in place of a clinical record the user has no care relationship
/// with. Emergency access is one dialog away: never a dead end, always audited.
class BreakGlassPanel extends StatelessWidget {
  const BreakGlassPanel({super.key, required this.patientId, required this.onGranted});
  final String patientId;
  final VoidCallback onGranted;

  Future<void> _open(BuildContext context) async {
    final reason = TextEditingController();
    String? error;
    final security = AppScope.of(context).security;
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          icon: Icon(Icons.lock_open, color: c.ui.warning, size: 32),
          title: const Text('Emergency access'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('You will see this patient\'s record for 12 hours. Your reason, and everything you open, '
                  'is recorded and reviewed by the privacy officer.'),
              const SizedBox(height: NkwaSpace.md),
              TextField(
                controller: reason,
                autofocus: true,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: 'Why do you need this record now?',
                  hintText: 'e.g. Brought in unconscious to ER, no relative present',
                  errorText: error,
                ),
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                if (reason.text.trim().length < 10) {
                  set(() => error = 'Give a specific reason (at least 10 characters)');
                  return;
                }
                switch (await security.breakGlass(patientId, reason.text.trim())) {
                  case Ok():
                    if (c.mounted) Navigator.pop(c);
                    onGranted();
                  case Err(failure: StepUpRequired(:final message)) || Err(failure: Failure(:final message)):
                    set(() => error = message);
                }
              },
              child: const Text('Open record'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Card(
        child: EmptyState(
          icon: Icons.lock_outline,
          title: 'Restricted record',
          message: const BreakGlassRequired('').message,
          action: OutlinedButton.icon(
            onPressed: patientId.isEmpty ? null : () => _open(context),
            icon: const Icon(Icons.lock_open),
            label: const Text('Emergency access'),
          ),
        ),
      );
}
