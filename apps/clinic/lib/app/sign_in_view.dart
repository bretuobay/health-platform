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
          return Scaffold(
            backgroundColor: context.ui.surface,
            body: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(NkwaSpace.lg),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 400),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(NkwaSpace.lg),
                      child: AutofillGroup(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                          const Center(child: BrandLogo(size: 40)),
                          const SizedBox(height: NkwaSpace.lg),
                          Text(mfa ? 'Two-factor check' : 'Staff sign in', style: t.headlineSmall),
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
                            Text(f.message, style: TextStyle(color: context.ui.danger)),
                          ],
                          const SizedBox(height: NkwaSpace.lg),
                          FilledButton(
                            onPressed: s.busy ? null : () => mfa ? s.submitCode(_code.text) : s.submitCredentials(_user.text, _pass.text),
                            child: s.busy
                                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                                : Text(mfa ? 'Verify' : 'Continue'),
                          ),
                          if (mfa) TextButton(onPressed: s.back, child: const Text('Back')),
                          if (widget.devHint) ...[
                            const SizedBox(height: NkwaSpace.md),
                            const Divider(),
                            const SizedBox(height: NkwaSpace.sm),
                            Text('Development sign-in: any password and any 6-digit code. Users:',
                                style: t.bodySmall),
                            const SizedBox(height: NkwaSpace.xs),
                            Wrap(spacing: NkwaSpace.xs, runSpacing: NkwaSpace.xs, children: [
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
                  ),
                ),
              ),
            ),
          );
        },
      );
}
