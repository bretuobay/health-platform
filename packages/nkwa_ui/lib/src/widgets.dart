import 'package:flutter/material.dart';

import 'theme.dart';
import 'tokens.dart';

enum PillTone { neutral, info, success, warning, critical }

/// Compact status label. Always pairs colour with text (WCAG 1.4.1).
class StatusPill extends StatelessWidget {
  const StatusPill(this.label, {super.key, this.tone = PillTone.neutral, this.icon});
  final String label;
  final PillTone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = switch (tone) {
      PillTone.neutral => scheme.onSurfaceVariant,
      PillTone.info => scheme.primary,
      PillTone.success => context.status.success,
      PillTone.warning => context.status.warning,
      PillTone.critical => context.status.critical,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: NkwaSpace.sm, vertical: 2),
      decoration: BoxDecoration(
        color: fg.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: fg.withValues(alpha: 0.35)),
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 14, color: fg), const SizedBox(width: 4)],
        Text(label, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: fg, fontWeight: FontWeight.w700)),
      ]),
    );
  }
}

/// The big queue number: designed to be read from across a waiting hall.
class TokenNumber extends StatelessWidget {
  const TokenNumber(this.number, {super.key, this.size = 40, this.emphasis = false});
  final String number;
  final double size;
  final bool emphasis;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Text(
      number,
      style: Theme.of(context).textTheme.displaySmall?.copyWith(
            fontSize: size,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.5,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: emphasis ? scheme.primary : scheme.onSurface,
          ),
    );
  }
}

/// Titled empty / zero state with an optional action.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.message, this.action});
  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(NkwaSpace.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 40, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: NkwaSpace.md),
            Text(title, style: t.titleMedium, textAlign: TextAlign.center),
            if (message != null) ...[
              const SizedBox(height: NkwaSpace.sm),
              Text(message!, style: t.bodyMedium, textAlign: TextAlign.center),
            ],
            if (action != null) ...[const SizedBox(height: NkwaSpace.lg), action!],
          ]),
        ),
      ),
    );
  }
}

/// Banner shown while the device is offline; work continues and syncs later.
class OfflineBanner extends StatelessWidget {
  const OfflineBanner({super.key, required this.pending});
  final int pending;

  @override
  Widget build(BuildContext context) => Material(
        color: context.status.warning.withValues(alpha: 0.15),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: NkwaSpace.md, vertical: NkwaSpace.sm),
          child: Row(children: [
            Icon(Icons.cloud_off_rounded, size: 18, color: context.status.warning),
            const SizedBox(width: NkwaSpace.sm),
            Expanded(
              child: Text(
                pending == 0 ? 'Offline. You can keep working.' : 'Offline. $pending change(s) will sync when you reconnect.',
              ),
            ),
          ]),
        ),
      );
}

/// Section header used on dense clinical screens.
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: NkwaSpace.sm),
        child: Row(children: [
          Expanded(
            child: Text(title.toUpperCase(),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      letterSpacing: 1.1,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      fontWeight: FontWeight.w700,
                    )),
          ),
          if (trailing != null) trailing!,
        ]),
      );
}
