import 'package:flutter/material.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import '../../app/app_scope.dart';

class PrivacyReviewViewModel extends ChangeNotifier {
  PrivacyReviewViewModel(this._security) {
    load();
  }

  final SecurityRepository _security;
  List<AccessGrant> grants = const [];
  bool loaded = false;
  Failure? failure;

  Future<void> load() async {
    switch (await _security.pendingReviews()) {
      case Ok(:final value):
        grants = value;
        failure = null;
      case Err(failure: final f):
        failure = f;
    }
    loaded = true;
    notifyListeners();
  }

  Future<bool> review(AccessGrant g, {required bool appropriate, String? note}) async {
    final r = await _security.review(g.id, appropriate: appropriate, note: note);
    if (r case Err(failure: final f)) {
      failure = f;
      notifyListeners();
      return false;
    }
    await load();
    return true;
  }
}

/// Privacy officer's queue of emergency (break-the-glass) accesses.
class PrivacyReviewView extends StatelessWidget {
  const PrivacyReviewView({super.key});

  Future<void> _decide(BuildContext context, PrivacyReviewViewModel vm, AccessGrant g, bool appropriate) async {
    final note = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(appropriate ? 'Mark appropriate' : 'Mark inappropriate'),
        content: TextField(
          controller: note,
          maxLines: 3,
          decoration: InputDecoration(labelText: appropriate ? 'Note (optional)' : 'Finding (required): what was wrong?'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok == true) await vm.review(g, appropriate: appropriate, note: note.text.trim().isEmpty ? null : note.text.trim());
  }

  @override
  Widget build(BuildContext context) => ViewModelBuilder<PrivacyReviewViewModel>(
        create: (c) => PrivacyReviewViewModel(AppScope.of(c).security),
        builder: (context, vm) {
          final t = Theme.of(context).textTheme;
          return ListView(padding: const EdgeInsets.all(NkwaSpace.lg), children: [
            PageHeader(
              title: 'Privacy review',
              description: 'Emergency accesses to records outside a care relationship. Review each one.',
              actions: [IconButton(onPressed: vm.load, icon: const Icon(Icons.refresh), tooltip: 'Refresh')],
            ),
            if (vm.failure case final f?) Text(f.message, style: TextStyle(color: context.ui.danger)),
            if (vm.loaded && vm.grants.isEmpty)
              const Card(child: EmptyState(icon: Icons.verified_user_outlined, title: 'Nothing to review')),
            for (final g in vm.grants)
              Card(
                margin: const EdgeInsets.only(bottom: NkwaSpace.sm),
                child: Padding(
                  padding: const EdgeInsets.all(NkwaSpace.md),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Row(children: [
                      Expanded(child: Text('${g.staffName} (${g.role.replaceAll('_', ' ')}) → ${g.patientName}', style: t.titleMedium)),
                      StatusPill('${g.views} action(s)', tone: g.views > 10 ? PillTone.warning : PillTone.neutral),
                    ]),
                    Text('${g.mrn} · ${MaterialLocalizations.of(context).formatShortDate(g.grantedAt)} '
                        '${TimeOfDay.fromDateTime(g.grantedAt.toLocal()).format(context)}', style: t.bodySmall),
                    const SizedBox(height: NkwaSpace.sm),
                    Text('“${g.reason}”', style: t.bodyLarge?.copyWith(fontStyle: FontStyle.italic)),
                    const SizedBox(height: NkwaSpace.md),
                    Wrap(spacing: NkwaSpace.sm, alignment: WrapAlignment.end, children: [
                      OutlinedButton(onPressed: () => _decide(context, vm, g, false), child: const Text('Inappropriate')),
                      FilledButton(onPressed: () => _decide(context, vm, g, true), child: const Text('Appropriate')),
                    ]),
                  ]),
                ),
              ),
          ]);
        },
      );
}
