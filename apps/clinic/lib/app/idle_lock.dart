import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:nkwa_core/nkwa_core.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

/// Shared-terminal session timeout (PRD): after [timeout] without touch the
/// screen locks; the user's personal PIN unlocks it. The PIN is a quick
/// re-entry on a device already signed in with two factors, not a login.
/// Stored salted + SHA-256 hashed on the device only.
class IdleLock extends StatefulWidget {
  const IdleLock({super.key, required this.store, required this.userKey, required this.timeout, required this.child, this.onGiveUp});
  final KeyValueStore store;
  final String userKey; // per staff member, so a colleague's PIN doesn't unlock
  final Duration timeout;
  final Widget child;
  /// Called after 5 wrong PINs: the session ends and a full sign-in is needed.
  final VoidCallback? onGiveUp;

  static String hash(String salt, String pin) => sha256.convert(utf8.encode('$salt:$pin')).toString();

  @override
  State<IdleLock> createState() => _IdleLockState();
}

class _IdleLockState extends State<IdleLock> {
  Timer? _timer;
  bool _locked = false;
  String? _savedHash, _salt;
  final _pin = TextEditingController();
  String? _error;
  int _attempts = 0;

  String get _k => 'nkwa.pin.${widget.userKey}';

  @override
  void initState() {
    super.initState();
    _loadPin();
    _arm();
  }

  Future<void> _loadPin() async {
    final raw = await widget.store.read(_k);
    if (raw != null && raw.contains(':')) {
      final [salt, h] = raw.split(':');
      setState(() {
        _salt = salt;
        _savedHash = h;
      });
    }
  }

  void _arm() {
    _timer?.cancel();
    if (widget.timeout > Duration.zero) _timer = Timer(widget.timeout, () => setState(() => _locked = true));
  }

  Future<void> _submit() async {
    final pin = _pin.text;
    if (!RegExp(r'^\d{4,6}$').hasMatch(pin)) {
      setState(() => _error = 'PIN is 4–6 digits');
      return;
    }
    if (_savedHash == null) {
      // First lock on this device: the PIN typed now becomes this user's PIN.
      final salt = base64Url.encode(List<int>.generate(12, (_) => Random.secure().nextInt(256)));
      await widget.store.write(_k, '$salt:${IdleLock.hash(salt, pin)}');
      _salt = salt;
      _savedHash = IdleLock.hash(salt, pin);
    } else if (IdleLock.hash(_salt!, pin) != _savedHash) {
      _attempts++;
      setState(() => _error = _attempts >= 5 ? 'Too many attempts. Sign in again.' : 'Wrong PIN');
      _pin.clear();
      if (_attempts >= 5) widget.onGiveUp?.call();
      return;
    }
    _pin.clear();
    _attempts = 0;
    setState(() {
      _locked = false;
      _error = null;
    });
    _arm();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerDown: (_) => _locked ? null : _arm(),
        child: Stack(children: [
          widget.child,
          if (_locked)
            Positioned.fill(
              child: Material(
                color: context.ui.background,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 320),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const BrandLogo(size: 40),
                      const SizedBox(height: NkwaSpace.lg),
                      Icon(Icons.lock_outline, size: 32, color: context.ui.mutedForeground),
                      const SizedBox(height: NkwaSpace.sm),
                      Text(_savedHash == null ? 'Set a PIN for this tablet' : 'Locked for privacy',
                          style: Theme.of(context).textTheme.titleLarge),
                      const SizedBox(height: NkwaSpace.md),
                      TextField(
                        controller: _pin,
                        autofocus: true,
                        obscureText: true,
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        maxLength: 6,
                        decoration: InputDecoration(labelText: 'PIN', counterText: '', errorText: _error),
                        onSubmitted: (_) => _submit(),
                      ),
                      const SizedBox(height: NkwaSpace.md),
                      SizedBox(width: double.infinity,
                          child: FilledButton(onPressed: _attempts >= 5 ? null : _submit, child: const Text('Unlock'))),
                    ]),
                  ),
                ),
              ),
            ),
        ]),
      );
}
