import 'package:flutter/material.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

import 'session_view_model.dart';

class SignInView extends StatefulWidget {
  const SignInView({super.key, required this.vm, required this.hospital, required this.demo});
  final SessionViewModel vm;
  final String hospital;
  final bool demo;

  @override
  State<SignInView> createState() => _SignInViewState();
}

class _SignInViewState extends State<SignInView> {
  final _phone = TextEditingController(), _code = TextEditingController();

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vm = widget.vm;
    final t = Theme.of(context).textTheme;
    final codeStep = vm.step == SignInStep.code;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(NkwaSpace.lg),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Center(child: BrandLogo(size: 44)),
                const SizedBox(height: NkwaSpace.xl),
                Text(codeStep ? 'Enter your code' : 'Welcome', style: t.headlineMedium),
                const SizedBox(height: NkwaSpace.xs),
                Text(
                  codeStep
                      ? 'We sent a 6-digit code to ${vm.phone}.'
                      : 'Sign in with the mobile number you gave ${widget.hospital}. Your family members on the same number appear too.',
                  style: t.bodyMedium,
                ),
                const SizedBox(height: NkwaSpace.lg),
                if (!codeStep)
                  TextField(
                    controller: _phone,
                    autofocus: true,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(labelText: 'Mobile number', prefixText: '🇬🇭 ', hintText: '024 412 3456'),
                    onSubmitted: vm.submitPhone,
                  )
                else
                  TextField(
                    controller: _code,
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    decoration: const InputDecoration(labelText: '6-digit code', counterText: ''),
                    onSubmitted: vm.submitCode,
                  ),
                if (vm.failure case final f?) ...[
                  const SizedBox(height: NkwaSpace.sm),
                  Text(f.message, style: TextStyle(color: context.ui.danger)),
                ],
                const SizedBox(height: NkwaSpace.lg),
                FilledButton(
                  onPressed: vm.busy ? null : () => codeStep ? vm.submitCode(_code.text) : vm.submitPhone(_phone.text),
                  child: vm.busy
                      ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(codeStep ? 'Sign in' : 'Send code'),
                ),
                if (codeStep) TextButton(onPressed: vm.back, child: const Text('Use a different number')),
                if (widget.demo) ...[
                  const SizedBox(height: NkwaSpace.lg),
                  Text('Demo: any Ghana number and any 6 digits.', style: t.bodySmall, textAlign: TextAlign.center),
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
