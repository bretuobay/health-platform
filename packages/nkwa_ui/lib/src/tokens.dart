import 'package:flutter/material.dart';

/// Baobab **Emerald** theme, ported 1:1 from `@baobab-web/ui`
/// (ecommerce-platform/packages/ui/src/tokens/themes/emerald.css), the theme the
/// Baobab back-office apps ship. Change values there first, then here.
///
/// Semantics follow Emerald: [background] is the tinted page, [surface] is the
/// white plane cards, header, sidebar and dialogs sit on. Subtle fills inside a
/// card (code blocks, note bubbles, hover) use [background].
@immutable
class BaobabPalette {
  const BaobabPalette({
    required this.background,
    required this.surface,
    required this.foreground,
    required this.muted,
    required this.mutedForeground,
    required this.border,
    required this.fieldBorder,
    required this.primary,
    required this.primaryForeground,
    required this.primarySubtle,
    required this.primaryHover,
    required this.accent,
    required this.focusRing,
    required this.wash,
    required this.mint,
    required this.info,
    required this.infoSubtle,
    required this.success,
    required this.successSubtle,
    required this.warning,
    required this.warningSubtle,
    required this.danger,
    required this.dangerSubtle,
    required this.onStatus,
    required this.series,
  });

  final Color background, surface, foreground, muted, mutedForeground, border;

  /// Boundary of form controls (inputs, switch/checkbox tracks). Emerald's
  /// [border] is 1.2:1 on white: fine for decorative card edges, but WCAG 1.4.11
  /// needs 3:1 for the boundary that identifies a control. Nkwa-specific.
  final Color fieldBorder;
  final Color primary, primaryForeground, primarySubtle;

  /// Brand extras (`--brand-*`): pressed/hover primary, accent shade, the mint
  /// wash used for active navigation, and mint for icons/dots on dark surfaces
  /// only (it fails text contrast on white).
  final Color primaryHover, accent, focusRing, wash, mint;

  final Color info, infoSubtle, success, successSubtle, warning, warningSubtle, danger, dangerSubtle;
  final Color onStatus; // text on a filled status colour

  /// Categorical chart colours, fixed order. Validated with the dataviz
  /// validator against [surface] (cards): light CVD ΔE 9.7, dark ΔE 11.7,
  /// contrast ≥ 3:1. Emerald's own primary is too dark/low-chroma for a series.
  final List<Color> series;

  static const light = BaobabPalette(
    background: Color(0xFFF6F8F7),
    surface: Color(0xFFFFFFFF),
    foreground: Color(0xFF0F172A),
    muted: Color(0xFFCBD5E1),
    mutedForeground: Color(0xFF5B6779),
    border: Color(0xFFE2E8F0),
    fieldBorder: Color(0xFF7F8C9F), // 3.4:1 on surface, 3.2:1 on background
    primary: Color(0xFF0B4F48),
    primaryForeground: Color(0xFFFFFFFF),
    primarySubtle: Color(0xFFB2EEE4),
    primaryHover: Color(0xFF083833),
    accent: Color(0xFF0D695F),
    focusRing: Color(0xFF0D695F),
    wash: Color(0xFFE6F7F2),
    mint: Color(0xFF10B981),
    info: Color(0xFF1D4ED8),
    infoSubtle: Color(0xFFDBEAFE),
    success: Color(0xFF047857),
    successSubtle: Color(0xFFE6F7F2),
    warning: Color(0xFF92400E),
    warningSubtle: Color(0xFFFEF3C7),
    danger: Color(0xFF991B1B),
    dangerSubtle: Color(0xFFFEE2E2),
    onStatus: Color(0xFFFFFFFF),
    series: [Color(0xFF008F7A), Color(0xFFE2622C)],
  );

  /// Emerald dark: deep emerald surfaces with a light teal primary.
  static const dark = BaobabPalette(
    background: Color(0xFF071C19),
    surface: Color(0xFF0C2A26),
    foreground: Color(0xFFEEF7F4),
    muted: Color(0xFF3D5A55),
    mutedForeground: Color(0xFFA8C9C2),
    border: Color(0xFF1F3D38),
    fieldBorder: Color(0xFF5B7D77), // 3.4:1 on surface, 3.9:1 on background
    primary: Color(0xFF96D2C8),
    primaryForeground: Color(0xFF00201D),
    primarySubtle: Color(0xFF0C5049),
    primaryHover: Color(0xFFB2EEE4),
    accent: Color(0xFF84BFB6),
    focusRing: Color(0xFF96D2C8),
    wash: Color(0xFF0E3630), // a step above surface so the active nav item reads on the dark sidebar
    mint: Color(0xFF10B981),
    info: Color(0xFF93C5FD),
    infoSubtle: Color(0xFF172554),
    success: Color(0xFF4EDEA3),
    successSubtle: Color(0xFF003824),
    warning: Color(0xFFFFB77D),
    warningSubtle: Color(0xFF4D2600),
    danger: Color(0xFFFFB4AB),
    dangerSubtle: Color(0xFF5C0D0D),
    onStatus: Color(0xFF00201D),
    series: [Color(0xFF12A087), Color(0xFFD4612E)],
  );
}

/// --ui-space-* (4px base, 8px rhythm).
abstract final class NkwaSpace {
  static const xs = 4.0, sm = 8.0, s3 = 12.0, md = 16.0, s5 = 20.0, lg = 24.0, xl = 32.0, s10 = 40.0, s12 = 48.0;
}

/// Emerald shape: 8px controls (rounded-md), 16px cards and sheets (rounded-lg).
abstract final class NkwaRadius {
  static const sm = 4.0, md = 8.0, lg = 16.0, full = 9999.0;
}

/// Emerald type scale (font size, line height) in logical px.
abstract final class NkwaType {
  static const caption = (12.0, 16.0), label = (14.0, 20.0), body = (16.0, 24.0), heading = (17.0, 24.0);
  static const numeric = (15.0, 24.0), title = (24.0, 32.0);
}

/// Bundled fonts (OFL, packages/nkwa_ui/fonts). Inter for UI and figures;
/// Plus Jakarta Sans for display (page titles, section headings, KPI values).
abstract final class NkwaFonts {
  static const package = 'nkwa_ui';
  static const sans = 'Inter';
  static const display = 'PlusJakartaSans';
}

/// Emerald elevation: borders over shadows.
abstract final class NkwaShadow {
  static const sm = [BoxShadow(color: Color(0x0D000000), offset: Offset(0, 1), blurRadius: 2)];
  static const md = [BoxShadow(color: Color(0x0A0F172A), offset: Offset(0, 1), blurRadius: 2)];
  static const overlay = [BoxShadow(color: Color(0x140B4F48), offset: Offset(0, 4), blurRadius: 20, spreadRadius: -2)];
}

/// --ui-size-interactive: 44px.
const kNkwaTapTarget = 44.0;

/// --ui-bp-* (layout breakpoints, logical px). The web shell shows its sidebar at `md`.
abstract final class NkwaBreakpoint {
  static const sm = 640.0, md = 768.0, lg = 1024.0, xl = 1280.0;
}

/// --ui-duration-*.
abstract final class NkwaMotion {
  static const fast = Duration(milliseconds: 150), normal = Duration(milliseconds: 200), slow = Duration(milliseconds: 300);
}
