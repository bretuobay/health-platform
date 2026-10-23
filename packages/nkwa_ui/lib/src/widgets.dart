import 'package:flutter/material.dart';

import 'theme.dart';
import 'tokens.dart';

enum PillTone { neutral, info, success, warning, critical }

/// Port of `@baobab-web/ui` Badge: subtle fill, 20% tinted border, caption text.
/// Always pairs colour with text (WCAG 1.4.1).
class StatusPill extends StatelessWidget {
  const StatusPill(this.label, {super.key, this.tone = PillTone.neutral, this.icon});
  final String label;
  final PillTone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final p = context.ui;
    final (bg, fg, border) = switch (tone) {
      PillTone.neutral => (p.surface, p.foreground, p.border),
      PillTone.info => (p.infoSubtle, p.info, p.info.withValues(alpha: .2)),
      PillTone.success => (p.successSubtle, p.success, p.success.withValues(alpha: .2)),
      PillTone.warning => (p.warningSubtle, p.warning, p.warning.withValues(alpha: .2)),
      PillTone.critical => (p.dangerSubtle, p.danger, p.danger.withValues(alpha: .2)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2), // px-2.5 py-0.5
      decoration: BoxDecoration(
          color: bg, borderRadius: BorderRadius.circular(NkwaRadius.full), border: Border.all(color: border)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 12, color: fg), const SizedBox(width: NkwaSpace.xs)],
        // Shrinks with ellipsis in tight rows (phones) instead of overflowing.
        Flexible(
          child: Text(label, overflow: TextOverflow.ellipsis, softWrap: false,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: fg)),
        ),
      ]),
    );
  }
}

/// Port of `BrandLogo`: monogram mark (rounded-lg, rounded-bl-sm, shadow-sm)
/// plus a wordmark whose accent word is extrabold in primary.
class BrandLogo extends StatelessWidget {
  const BrandLogo({
    super.key,
    this.name = 'Nkwa Health',
    this.monogram = 'N',
    this.accentWord = 'Health',
    this.markOnly = false,
    this.size = 40,
  });
  final String name, monogram;
  final String? accentWord;
  final bool markOnly;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = context.ui;
    final mark = Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: p.primary,
        boxShadow: NkwaShadow.sm,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(NkwaRadius.lg),
          topRight: Radius.circular(NkwaRadius.lg),
          bottomRight: Radius.circular(NkwaRadius.lg),
          bottomLeft: Radius.circular(NkwaRadius.sm),
        ),
      ),
      child: Text(monogram,
          style: TextStyle(color: p.primaryForeground, fontWeight: FontWeight.w800, fontSize: size * .5)),
    );
    if (markOnly) return Semantics(label: name, child: mark);
    final style = TextStyle(
        color: p.foreground, fontWeight: FontWeight.w800, fontSize: size * .45, letterSpacing: -0.4);
    final accent = accentWord;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      mark,
      const SizedBox(width: NkwaSpace.sm),
      // The wordmark yields space in tight app bars; the mark never shrinks.
      Flexible(
        child: accent != null && name.endsWith(accent)
            ? Text.rich(
                TextSpan(style: style, children: [
                  TextSpan(text: name.substring(0, name.length - accent.length)),
                  TextSpan(text: accent, style: TextStyle(color: p.primary)),
                ]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis)
            : Text(name, style: style, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    ]);
  }
}

/// The big queue number: designed to be read from across a waiting hall.
class TokenNumber extends StatelessWidget {
  const TokenNumber(this.number, {super.key, this.size = 40, this.emphasis = false});
  final String number;
  final double size;
  final bool emphasis;

  @override
  Widget build(BuildContext context) => Text(
        number,
        style: TextStyle(
          fontSize: size,
          height: 1.1,
          fontWeight: FontWeight.w800,
          letterSpacing: 1,
          fontFeatures: const [FontFeature.tabularFigures()],
          color: emphasis ? context.ui.primary : context.ui.foreground,
        ),
      );
}

/// Port of `EmptyState`.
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
            Container(
              width: NkwaSpace.s12,
              height: NkwaSpace.s12,
              decoration: BoxDecoration(color: context.ui.surface, shape: BoxShape.circle),
              child: Icon(icon, size: 24, color: context.ui.muted),
            ),
            const SizedBox(height: NkwaSpace.md),
            Text(title, style: t.titleMedium, textAlign: TextAlign.center),
            if (message != null) ...[
              const SizedBox(height: NkwaSpace.xs),
              Text(message!, style: t.bodyMedium, textAlign: TextAlign.center),
            ],
            if (action != null) ...[const SizedBox(height: NkwaSpace.lg), action!],
          ]),
        ),
      ),
    );
  }
}

/// Port of `Alert` (warning tone): shown while offline; work continues and syncs later.
class OfflineBanner extends StatelessWidget {
  const OfflineBanner({super.key, required this.pending});
  final int pending;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(NkwaSpace.md),
        decoration: BoxDecoration(
          color: context.ui.warningSubtle,
          borderRadius: BorderRadius.circular(NkwaRadius.md),
          border: Border.all(color: context.ui.warning.withValues(alpha: .2)),
        ),
        child: Row(children: [
          Icon(Icons.cloud_off_outlined, size: 18, color: context.ui.warning),
          const SizedBox(width: NkwaSpace.sm),
          Expanded(
            child: Text(
              pending == 0 ? 'Offline. You can keep working.' : 'Offline. $pending change(s) will sync when you reconnect.',
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
        ]),
      );
}

/// Port of `PageHeader`: title + optional description and actions.
class PageHeader extends StatelessWidget {
  const PageHeader({super.key, required this.title, this.description, this.leading, this.actions = const []});
  final String title;
  final String? description;
  final Widget? leading;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final heading = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: t.headlineMedium),
      if (description != null) ...[
        const SizedBox(height: NkwaSpace.xs),
        Text(description!, style: t.bodyMedium),
      ],
    ]);
    return Padding(
      padding: const EdgeInsets.only(bottom: NkwaSpace.lg),
      child: LayoutBuilder(builder: (context, c) {
        // Narrow: actions wrap under the heading instead of squeezing it (web: flex-col sm:flex-row).
        if (c.maxWidth < NkwaBreakpoint.sm && actions.isNotEmpty) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (leading != null) ...[leading!, const SizedBox(width: NkwaSpace.sm)],
              Expanded(child: heading),
            ]),
            const SizedBox(height: NkwaSpace.s3),
            Wrap(spacing: NkwaSpace.sm, runSpacing: NkwaSpace.sm, children: actions),
          ]);
        }
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (leading != null) ...[leading!, const SizedBox(width: NkwaSpace.sm)],
          Expanded(child: heading),
          ...actions,
        ]);
      }),
    );
  }
}

/// Section label used on dense clinical screens.
class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: NkwaSpace.sm),
        child: Row(children: [
          Expanded(child: Text(title, style: Theme.of(context).textTheme.titleSmall)),
          if (trailing != null) trailing!,
        ]),
      );
}

/// Sidebar nav item: `rounded-md p-2 hover:bg-surface`; active = primary-subtle.
class SidebarItem extends StatelessWidget {
  const SidebarItem({super.key, required this.icon, required this.label, required this.selected, required this.onTap});
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.ui;
    final fg = selected ? p.primary : p.foreground;
    return Padding(
      padding: const EdgeInsets.only(bottom: NkwaSpace.xs),
      child: Material(
        color: selected ? p.primarySubtle : Colors.transparent,
        borderRadius: BorderRadius.circular(NkwaRadius.md),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(NkwaRadius.md),
          hoverColor: p.surface,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: kNkwaTapTarget),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: NkwaSpace.s3),
              child: Row(children: [
                Icon(icon, size: 20, color: selected ? p.primary : p.mutedForeground),
                const SizedBox(width: NkwaSpace.s3),
                Expanded(
                  child: Text(label,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: fg, fontWeight: selected ? FontWeight.w600 : FontWeight.w500)),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
