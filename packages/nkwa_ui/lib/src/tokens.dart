import 'package:flutter/material.dart';

/// Baobab web UI tokens, ported 1:1 from `@baobab-web/ui`
/// (ecommerce-platform/packages/ui/src/tokens/tokens.css). Every Baobab app,
/// web or Flutter, must look the same: change values there first, then here.
@immutable
class BaobabPalette {
  const BaobabPalette({
    required this.background,
    required this.surface,
    required this.foreground,
    required this.muted,
    required this.mutedForeground,
    required this.border,
    required this.primary,
    required this.primaryForeground,
    required this.primarySubtle,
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
  final Color primary, primaryForeground, primarySubtle;
  final Color info, infoSubtle, success, successSubtle, warning, warningSubtle, danger, dangerSubtle;
  final Color onStatus; // --ui-*-foreground for filled status colours
  /// Categorical chart colours, fixed order (validated with the dataviz
  /// validator against this palette's background: CVD ΔE ≥ 26, contrast ≥ 3:1).
  final List<Color> series;

  static const light = BaobabPalette(
    background: Color(0xFFFFFFFF),
    surface: Color(0xFFF9FAFB),
    foreground: Color(0xFF111827),
    muted: Color(0xFF6B7280),
    mutedForeground: Color(0xFF4B5563),
    border: Color(0xFFE5E7EB),
    primary: Color(0xFF2563EB),
    primaryForeground: Color(0xFFFFFFFF),
    primarySubtle: Color(0xFFEFF6FF),
    info: Color(0xFF0284C7),
    infoSubtle: Color(0xFFF0F9FF),
    success: Color(0xFF16A34A),
    successSubtle: Color(0xFFF0FDF4),
    warning: Color(0xFFD97706),
    warningSubtle: Color(0xFFFFFBEB),
    danger: Color(0xFFDC2626),
    dangerSubtle: Color(0xFFFEF2F2),
    onStatus: Color(0xFFFFFFFF),
    series: [Color(0xFF2563EB), Color(0xFFEB6834)],
  );

  static const dark = BaobabPalette(
    background: Color(0xFF111827),
    surface: Color(0xFF1F2937),
    foreground: Color(0xFFF9FAFB),
    muted: Color(0xFF9CA3AF),
    mutedForeground: Color(0xFFD1D5DB),
    border: Color(0xFF374151),
    primary: Color(0xFF60A5FA),
    primaryForeground: Color(0xFF111827),
    primarySubtle: Color(0xFF1E3A5F),
    info: Color(0xFF38BDF8),
    infoSubtle: Color(0xFF0C2D48),
    success: Color(0xFF4ADE80),
    successSubtle: Color(0xFF0D3320),
    warning: Color(0xFFFBBF24),
    warningSubtle: Color(0xFF3D2E04),
    danger: Color(0xFFF87171),
    dangerSubtle: Color(0xFF3B1111),
    onStatus: Color(0xFF111827),
    series: [Color(0xFF3987E5), Color(0xFFD95926)],
  );
}

/// --ui-space-* (4px base, 8px rhythm).
abstract final class NkwaSpace {
  static const xs = 4.0, sm = 8.0, s3 = 12.0, md = 16.0, s5 = 20.0, lg = 24.0, xl = 32.0, s10 = 40.0, s12 = 48.0;
}

/// --ui-radius-*.
abstract final class NkwaRadius {
  static const sm = 4.0, md = 8.0, lg = 12.0, full = 9999.0;
}

/// --ui-text-* / --ui-leading-* (font size, line height) in logical px.
abstract final class NkwaType {
  static const caption = (12.0, 16.0), label = (14.0, 20.0), body = (16.0, 24.0), heading = (20.0, 28.0);
}

/// --ui-duration-*.
abstract final class NkwaMotion {
  static const fast = Duration(milliseconds: 120), normal = Duration(milliseconds: 200), slow = Duration(milliseconds: 300);
}

/// --ui-shadow-*.
abstract final class NkwaShadow {
  static const sm = [BoxShadow(color: Color(0x0D000000), offset: Offset(0, 1), blurRadius: 2)];
  static const md = [
    BoxShadow(color: Color(0x1A000000), offset: Offset(0, 4), blurRadius: 6, spreadRadius: -1),
    BoxShadow(color: Color(0x1A000000), offset: Offset(0, 2), blurRadius: 4, spreadRadius: -2),
  ];
}

/// --ui-size-interactive: 44px.
const kNkwaTapTarget = 44.0;

/// --ui-bp-* (layout breakpoints, logical px). The web shell shows its sidebar at `md`.
abstract final class NkwaBreakpoint {
  static const sm = 640.0, md = 768.0, lg = 1024.0, xl = 1280.0;
}
