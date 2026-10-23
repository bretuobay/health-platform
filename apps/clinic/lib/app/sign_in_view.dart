import 'package:flutter/material.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import 'session.dart';

class StaffSignInView extends StatefulWidget {
  const StaffSignInView({super.key, required this.session, required this.devHint});
  final StaffSession session;
  final bool devHint;

  @override
  State<StaffSignInView> createState() => _StaffSignInViewState();
}

class _StaffSignInViewState extends State<StaffSignInView> {
  final _user = TextEditingController(), _pass = TextEditingController(), _code = TextEditingController();

  @override
  void dispose() {
    for (final c in [_user, _pass, _code]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.session,
        builder: (context, _) {
          final s = widget.session;
          final t = Theme.of(context).textTheme;
          final mfa = s.step == SignInStep.secondFactor;
          final form = Card(
            child: Padding(
              padding: const EdgeInsets.all(NkwaSpace.lg),
              child: AutofillGroup(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  const Align(alignment: Alignment.centerLeft, child: BrandLogo(size: 36)),
                  const SizedBox(height: NkwaSpace.lg),
                  Semantics(header: true, child: Text(mfa ? 'Two-factor check' : 'Staff sign in', style: t.headlineMedium)),
                  const SizedBox(height: NkwaSpace.xs),
                  Text(mfa ? 'Enter the 6-digit code from your authenticator app for ${s.username}.'
                      : 'Use your hospital account.', style: t.bodyMedium),
                  const SizedBox(height: NkwaSpace.lg),
                  if (!mfa) ...[
                    TextField(
                      controller: _user,
                      autofocus: true,
                      autofillHints: const [AutofillHints.username],
                      decoration: const InputDecoration(labelText: 'Username'),
                    ),
                    const SizedBox(height: NkwaSpace.s3),
                    TextField(
                      controller: _pass,
                      obscureText: true,
                      autofillHints: const [AutofillHints.password],
                      decoration: const InputDecoration(labelText: 'Password'),
                      onSubmitted: (_) => s.submitCredentials(_user.text, _pass.text),
                    ),
                  ] else
                    TextField(
                      controller: _code,
                      autofocus: true,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      autofillHints: const [AutofillHints.oneTimeCode],
                      decoration: const InputDecoration(labelText: 'Authentication code', counterText: ''),
                      onSubmitted: s.submitCode,
                    ),
                  if (s.failure case final f?) ...[
                    const SizedBox(height: NkwaSpace.sm),
                    Semantics(
                      liveRegion: true,
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Icon(Icons.error_outline, size: 18, color: context.ui.danger),
                        const SizedBox(width: NkwaSpace.sm),
                        Expanded(child: Text(f.message, style: t.labelMedium?.copyWith(color: context.ui.danger))),
                      ]),
                    ),
                  ],
                  const SizedBox(height: NkwaSpace.lg),
                  FilledButton(
                    onPressed: s.busy ? null : () => mfa ? s.submitCode(_code.text) : s.submitCredentials(_user.text, _pass.text),
                    child: s.busy
                        ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(mfa ? 'Verify' : 'Continue'),
                  ),
                  if (mfa) ...[
                    const SizedBox(height: NkwaSpace.sm),
                    TextButton(onPressed: s.back, child: const Text('Back')),
                  ],
                  if (widget.devHint) ...[
                    const SizedBox(height: NkwaSpace.lg),
                    const Divider(),
                    const SizedBox(height: NkwaSpace.md),
                    Text('DEVELOPMENT SIGN-IN', style: NkwaText.eyebrow(context.ui.mutedForeground)),
                    const SizedBox(height: NkwaSpace.xs),
                    Text('Any password and any 6-digit code. Pick a user:', style: t.bodySmall),
                    const SizedBox(height: NkwaSpace.sm),
                    Wrap(spacing: NkwaSpace.sm, runSpacing: NkwaSpace.sm, children: [
                      for (final u in demoProfiles.keys)
                        ActionChip(label: Text(u), onPressed: () {
                          _user.text = u;
                          _pass.text = 'dev';
                        }),
                    ]),
                  ],
                ]),
              ),
            ),
          );
          final formColumn = Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(NkwaSpace.lg),
              child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: form),
            ),
          );
          return Scaffold(
            body: LayoutBuilder(
              builder: (context, c) => c.maxWidth >= NkwaBreakpoint.lg
                  ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      const SizedBox(width: 440, child: _ProductPanel()),
                      Expanded(child: formColumn),
                    ])
                  : formColumn,
            ),
          );
        },
      );
}

/// Wide-screen side panel: what the product is, in plain words. Deep emerald
/// in light mode; in dark mode the light-teal primary would glare, so it sits
/// on the dark surface instead.
class _ProductPanel extends StatelessWidget {
  const _ProductPanel();

  @override
  Widget build(BuildContext context) {
    final p = context.ui;
    final light = Theme.of(context).brightness == Brightness.light;
    final bg = light ? p.primary : p.surface;
    final fg = light ? p.primaryForeground : p.foreground;
    final soft = light ? p.primarySubtle : p.mutedForeground;
    return DecoratedBox(
      decoration: BoxDecoration(color: bg, border: light ? null : Border(right: BorderSide(color: p.border))),
      child: Padding(
        padding: const EdgeInsets.all(NkwaSpace.s10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ExcludeSemantics(child: Text('Nkwa Health', style: NkwaText.display((20, 28), FontWeight.w700, fg))),
          const Spacer(),
          Text('Patient records, queues, wards, lab, pharmacy and billing for Ghanaian hospitals.',
              style: NkwaText.display((28, 36), FontWeight.w600, fg)),
          const SizedBox(height: NkwaSpace.lg),
          for (final line in const [
            'NHIS claims and DHIMS2 reports from the same records',
            'Front desk and wards keep working when the network drops',
            'Every look at a patient record is logged',
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: NkwaSpace.s3),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(padding: const EdgeInsets.only(top: 2), child: Icon(Icons.check, size: 18, color: soft)),
                const SizedBox(width: NkwaSpace.s3),
                Expanded(child: Text(line, style: NkwaText.sans(NkwaType.label, FontWeight.w400, soft))),
              ]),
            ),
          const Spacer(),
          Text('Staff use only. Access is audited.', style: NkwaText.sans(NkwaType.caption, FontWeight.w500, soft)),
        ]),
      ),
    );
  }
}
