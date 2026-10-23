import 'package:flutter/material.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

/// Consent per purpose, recorded with history (front desk / patient app).
class ConsentSwitches extends StatefulWidget {
  const ConsentSwitches({super.key, required this.repo, required this.patientId, this.editable = true});
  final PrivacyRepository repo;
  final String patientId;
  final bool editable;

  @override
  State<ConsentSwitches> createState() => _ConsentSwitchesState();
}

class _ConsentSwitchesState extends State<ConsentSwitches> {
  List<ConsentState>? _states;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = await widget.repo.consents(widget.patientId);
    if (!mounted) return;
    setState(() => switch (r) {
          Ok(:final value) => _states = value,
          Err(:final failure) => _error = failure.message,
        });
  }

  Future<void> _set(ConsentPurpose p, bool v) async {
    if (await widget.repo.setConsent(widget.patientId, p, v) case Err(:final failure)) {
      setState(() => _error = failure.message);
    }
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final s = _states;
    if (s == null) return _error == null ? const LinearProgressIndicator() : Text(_error!);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final c in s)
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(c.purpose.label),
          subtitle: Text(c.recordedAt == null ? 'Default (not yet asked)' : 'Recorded ${MaterialLocalizations.of(context).formatShortDate(c.recordedAt!)} · ${c.channel.replaceAll('_', ' ')}',
              style: Theme.of(context).textTheme.bodySmall),
          value: c.granted,
          onChanged: widget.editable ? (v) => _set(c.purpose, v) : null,
        ),
      if (_error != null) Text(_error!, style: TextStyle(color: context.ui.danger)),
    ]);
  }
}
