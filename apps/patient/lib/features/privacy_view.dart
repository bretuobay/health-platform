import 'package:flutter/material.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

/// Consent choices + who at the hospital looked at this record (right of access).
class PrivacyView extends StatefulWidget {
  const PrivacyView({super.key, required this.repo, required this.profile});
  final PrivacyRepository repo;
  final Profile profile;

  @override
  State<PrivacyView> createState() => _PrivacyViewState();
}

class _PrivacyViewState extends State<PrivacyView> {
  List<ConsentState>? consents;
  List<AccessEntry>? log;
  String? error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final (c, l) = (await widget.repo.consents(widget.profile.id), await widget.repo.accessLog(widget.profile.id));
    if (!mounted) return;
    setState(() {
      if (c case Ok(:final value)) consents = value;
      if (l case Ok(:final value)) log = value;
      error = switch ((c, l)) { (Err(:final failure), _) || (_, Err(:final failure)) => failure.message, _ => null };
    });
  }

  Future<void> _set(ConsentPurpose p, bool v) async {
    await widget.repo.setConsent(widget.profile.id, p, v);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: Text('Privacy · ${widget.profile.firstName}')),
      body: ListView(padding: const EdgeInsets.all(NkwaSpace.md), children: [
        if (error != null) Text(error!, style: t.labelMedium?.copyWith(color: context.ui.danger)),
        const SectionHeader('Your choices'),
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: NkwaSpace.md),
            child: Column(children: [
              if (consents == null) const Padding(padding: EdgeInsets.all(NkwaSpace.md), child: LinearProgressIndicator()),
              for (final c in consents ?? const <ConsentState>[])
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(c.purpose.label),
                  value: c.granted,
                  onChanged: (v) => _set(c.purpose, v),
                ),
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(NkwaSpace.sm),
          child: Text('Turning off record sharing stops your record being sent to other hospitals. '
              'Staff treating you here can still see it.', style: t.bodyMedium),
        ),
        const SizedBox(height: NkwaSpace.md),
        const SectionHeader('Who looked at your record'),
        if (log != null && log!.isEmpty) const Card(child: EmptyState(icon: Icons.visibility_off_outlined, title: 'No one yet')),
        for (final e in log ?? const <AccessEntry>[])
          Card(
            margin: const EdgeInsets.only(bottom: NkwaSpace.xs),
            child: ListTile(
              leading: Icon(e.emergency ? Icons.warning_amber_rounded : Icons.visibility_outlined,
                  color: e.emergency ? context.ui.warning : context.ui.mutedForeground),
              title: Text(e.what),
              subtitle: Text('${e.who}${e.role.isEmpty ? '' : ' (${e.role.replaceAll('_', ' ')})'} · ${e.facility}\n'
                  '${MaterialLocalizations.of(context).formatShortDate(e.at.toLocal())} ${TimeOfDay.fromDateTime(e.at.toLocal()).format(context)}'),
              isThreeLine: true,
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(NkwaSpace.sm),
          child: Text('If something here looks wrong, tell the hospital. Emergency access is always reviewed.', style: t.bodyMedium),
        ),
      ]),
    );
  }
}
