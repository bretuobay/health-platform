import 'package:flutter/material.dart';

import 'theme.dart';
import 'tokens.dart';

enum PillTone {
  neutral,
  info,
  success,
  warning,
  critical,

  /// Brand emphasis that is not a status (selected, occupied, "yours").
  brand,
}

/// Port of `@baobab-web/ui` Badge (Emerald): pill, caption/500, subtle fill,
/// 20% tinted border. Always pairs colour with text (WCAG 1.4.1).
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
      PillTone.brand => (p.primarySubtle, p.primary, p.primary.withValues(alpha: .2)),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2), // px-2.5 py-0.5
      decoration: BoxDecoration(
          color: bg, borderRadius: BorderRadius.circular(NkwaRadius.full), border: Border.all(color: border)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (icon != null) ...[Icon(icon, size: 12, color: fg), const SizedBox(width: NkwaSpace.xs)],
        // Shrinks with ellipsis in tight rows (phones) instead of overflowing.
        Flexible(
          child: Text(label,
              overflow: TextOverflow.ellipsis,
              softWrap: false,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: fg)),
        ),
      ]),
    );
  }
}

/// The Baobab mark: monogram on primary, `rounded-lg rounded-bl-sm` (Emerald's
/// 16px radius on a 32px mark gives the leaf shape), shadow-sm.
class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 32, this.monogram = 'N', this.label = 'Nkwa Health'});
  final double size;
  final String monogram, label;

  @override
  Widget build(BuildContext context) {
    final p = context.ui;
    final r = Radius.circular(size / 2);
    return Semantics(
      label: label,
      image: true,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: p.primary,
          boxShadow: NkwaShadow.sm,
          borderRadius: BorderRadius.only(topLeft: r, topRight: r, bottomRight: r, bottomLeft: const Radius.circular(NkwaRadius.sm)),
        ),
        child: ExcludeSemantics(
          child: Text(monogram, style: NkwaText.display((size * .5, size * .6), FontWeight.w700, p.primaryForeground)),
        ),
      ),
    );
  }
}

/// Port of `BrandLogo`: mark + wordmark whose accent word is in primary.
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
    final mark = BrandMark(size: size, monogram: monogram, label: name);
    if (markOnly) return mark;
    final style = NkwaText.display((size * .45, size * .6), FontWeight.w700, p.foreground);
    final accent = accentWord;
    return Semantics(
      label: name,
      container: true,
      child: ExcludeSemantics(
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          mark,
          const SizedBox(width: NkwaSpace.sm + 2),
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
        ]),
      ),
    );
  }
}

/// The big queue number: designed to be read from across a waiting hall.
class TokenNumber extends StatelessWidget {
  const TokenNumber(this.number, {super.key, this.size = 40, this.emphasis = false, this.color});
  final String number;
  final double size;
  final bool emphasis;
  final Color? color;

  @override
  Widget build(BuildContext context) => Text(
        number,
        style: NkwaText.display((size, size * 1.1), FontWeight.w700,
                color ?? (emphasis ? context.ui.primary : context.ui.foreground))
            .copyWith(letterSpacing: 0.5, fontFeatures: NkwaText.tabular),
      );
}

/// Port of `EmptyState`: wash disc with a primary icon, title, message, action.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.message, this.action});
  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final p = context.ui;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(NkwaSpace.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 380),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: NkwaSpace.s12,
              height: NkwaSpace.s12,
              decoration: BoxDecoration(color: p.wash, shape: BoxShape.circle),
              child: Icon(icon, size: 22, color: p.primary),
            ),
            const SizedBox(height: NkwaSpace.md),
            Text(title, style: t.titleLarge, textAlign: TextAlign.center),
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
        padding: const EdgeInsets.symmetric(horizontal: NkwaSpace.md, vertical: NkwaSpace.s3),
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
              style: Theme.of(context).textTheme.labelMedium?.copyWith(color: context.ui.warning),
            ),
          ),
        ]),
      );
}

/// Port of `PageHeader`: optional eyebrow, display title, muted description,
/// actions bottom-aligned on the right (stacked under the title on phones).
class PageHeader extends StatelessWidget {
  const PageHeader({super.key, required this.title, this.eyebrow, this.description, this.leading, this.actions = const []});
  final String title;
  final String? eyebrow, description;
  final Widget? leading;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final p = context.ui;
    final heading = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (eyebrow != null) ...[
        Text(eyebrow!.toUpperCase(), style: NkwaText.eyebrow(p.mutedForeground)),
        const SizedBox(height: NkwaSpace.xs),
      ],
      Semantics(header: true, child: Text(title, style: t.headlineMedium)),
      if (description != null) ...[
        const SizedBox(height: NkwaSpace.xs),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 672), // max-w-2xl
          child: Text(description!, style: t.bodyLarge?.copyWith(color: p.mutedForeground)),
        ),
      ],
    ]);
    return Padding(
      padding: const EdgeInsets.only(bottom: NkwaSpace.lg),
      child: LayoutBuilder(builder: (context, c) {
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
        return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          if (leading != null) ...[leading!, const SizedBox(width: NkwaSpace.sm)],
          Expanded(child: heading),
          if (actions.isNotEmpty) ...[
            const SizedBox(width: NkwaSpace.md),
            Wrap(spacing: NkwaSpace.sm, runSpacing: NkwaSpace.sm, crossAxisAlignment: WrapCrossAlignment.center, children: actions),
          ],
        ]);
      }),
    );
  }
}

enum SectionStyle {
  /// `.ui-eyebrow`: small caps-style group label (form groups, list groups).
  eyebrow,

  /// `ui-display text-heading font-bold`: a section heading within a page.
  heading,
}

class SectionHeader extends StatelessWidget {
  const SectionHeader(this.title, {super.key, this.trailing, this.style = SectionStyle.eyebrow});
  final String title;
  final Widget? trailing;
  final SectionStyle style;

  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.only(bottom: style == SectionStyle.heading ? NkwaSpace.s3 : NkwaSpace.sm),
        child: Row(children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                style == SectionStyle.eyebrow ? title.toUpperCase() : title,
                semanticsLabel: title, // read as words, not spelled-out capitals
                style: style == SectionStyle.eyebrow
                    ? NkwaText.eyebrow(context.ui.mutedForeground)
                    : Theme.of(context).textTheme.headlineSmall,
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ]),
      );
}

/// KPI tile (Emerald earnings pattern): muted label, display tabular value,
/// optional hint and trailing status. No trend chips.
class StatTile extends StatelessWidget {
  const StatTile({super.key, required this.label, required this.value, this.hint, this.status, this.valueColor, this.width});
  final String label, value;
  final String? hint;
  final Widget? status;
  final Color? valueColor;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final p = context.ui;
    final tile = Card(
      child: Padding(
        padding: const EdgeInsets.all(NkwaSpace.md),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
          Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.labelMedium?.copyWith(color: p.mutedForeground)),
          const SizedBox(height: NkwaSpace.xs),
          Text(value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: NkwaText.display((22, 28), FontWeight.w600, valueColor ?? p.foreground)
                  .copyWith(fontFeatures: NkwaText.tabular)),
          // One line, so every tile in a row keeps the same height.
          if (hint != null || status != null) ...[
            const SizedBox(height: NkwaSpace.sm),
            Row(children: [
              Expanded(child: Text(hint ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.bodySmall)),
              if (status != null) ...[const SizedBox(width: NkwaSpace.sm), status!],
            ]),
          ],
        ]),
      ),
    );
    return width == null ? tile : SizedBox(width: width, child: tile);
  }
}

/// Even grid of [StatTile]s: as many columns of at least [minTileWidth] as fit,
/// stretched to fill the row (one column on phones), so edges line up with the
/// cards below instead of leaving a ragged right margin.
class StatGrid extends StatelessWidget {
  const StatGrid({super.key, required this.children, this.minTileWidth = 232});
  final List<Widget> children;
  final double minTileWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        const gap = NkwaSpace.md;
        final cols = ((c.maxWidth + gap) / (minTileWidth + gap)).floor().clamp(1, children.length);
        final w = (c.maxWidth - gap * (cols - 1)) / cols;
        return Wrap(spacing: gap, runSpacing: gap, children: [for (final t in children) SizedBox(width: w, child: t)]);
      });
}

/// Sidebar nav item (Emerald): label 14/500; hover = page tint; active = mint
/// wash, primary text/icon at 600 and a 3px primary indicator; keyboard focus
/// shows the focus ring.
class SidebarItem extends StatefulWidget {
  const SidebarItem({super.key, required this.icon, required this.label, required this.selected, required this.onTap});
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<SidebarItem> createState() => _SidebarItemState();
}

class _SidebarItemState extends State<SidebarItem> {
  bool _focused = false, _hovered = false;

  @override
  Widget build(BuildContext context) {
    final p = context.ui;
    final light = Theme.of(context).brightness == Brightness.light;
    final active = widget.selected ? (light ? p.primary : p.foreground) : p.foreground;
    final bg = widget.selected ? p.wash : (_hovered ? p.background : Colors.transparent);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Semantics(
        selected: widget.selected,
        button: true,
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(NkwaRadius.md),
            side: _focused ? BorderSide(color: p.focusRing, width: 2) : BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: widget.onTap,
            onHover: (v) => setState(() => _hovered = v),
            onFocusChange: (v) => setState(() => _focused = v),
            hoverColor: Colors.transparent,
            focusColor: Colors.transparent,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: kNkwaTapTarget),
              child: Row(children: [
                // Active indicator: not colour alone; the bar + weight + fill all change.
                AnimatedContainer(
                  duration: NkwaMotion.fast,
                  width: 3,
                  height: 20,
                  margin: const EdgeInsets.only(right: NkwaSpace.s3 - 3),
                  decoration: BoxDecoration(
                    color: widget.selected ? p.primary : Colors.transparent,
                    borderRadius: const BorderRadius.horizontal(right: Radius.circular(2)),
                  ),
                ),
                Icon(widget.icon, size: 20, color: widget.selected ? active : p.mutedForeground),
                const SizedBox(width: NkwaSpace.s3),
                Expanded(
                  child: Text(widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: active, fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w500)),
                ),
                const SizedBox(width: NkwaSpace.sm),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
