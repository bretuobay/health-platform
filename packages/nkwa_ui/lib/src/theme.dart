import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import 'tokens.dart';

/// Semantic colours Material's ColorScheme lacks.
@immutable
class NkwaStatusColors extends ThemeExtension<NkwaStatusColors> {
  const NkwaStatusColors({required this.success, required this.warning, required this.critical});
  final Color success, warning, critical;

  static const light =
      NkwaStatusColors(success: NkwaColors.success, warning: NkwaColors.warning, critical: NkwaColors.critical);
  static const dark =
      NkwaStatusColors(success: Color(0xFF4FC08D), warning: NkwaColors.warningBright, critical: Color(0xFFFF6B78));

  @override
  NkwaStatusColors copyWith({Color? success, Color? warning, Color? critical}) => NkwaStatusColors(
      success: success ?? this.success, warning: warning ?? this.warning, critical: critical ?? this.critical);

  @override
  NkwaStatusColors lerp(NkwaStatusColors? other, double t) => other == null
      ? this
      : NkwaStatusColors(
          success: Color.lerp(success, other.success, t)!,
          warning: Color.lerp(warning, other.warning, t)!,
          critical: Color.lerp(critical, other.critical, t)!,
        );
}

extension NkwaThemeX on BuildContext {
  NkwaStatusColors get status => Theme.of(this).extension<NkwaStatusColors>()!;
}

abstract final class NkwaTheme {
  static ThemeData light() => _build(Brightness.light);
  static ThemeData dark() => _build(Brightness.dark);

  static ThemeData _build(Brightness b) {
    final isDark = b == Brightness.dark;
    final scheme = ColorScheme.fromSeed(
      seedColor: NkwaColors.primary,
      brightness: b,
      primary: isDark ? NkwaColors.primaryDark : NkwaColors.primary,
      onPrimary: isDark ? NkwaColors.night : NkwaColors.onPrimary,
      error: isDark ? NkwaStatusColors.dark.critical : NkwaColors.critical,
      surface: isDark ? NkwaColors.night : NkwaColors.paper,
    );
    // Atkinson Hyperlegible: designed for low-vision readers; distinguishes
    // 1/l/I and 0/O, which matters for MRNs, Ghana Card PINs and drug doses.
    final text = GoogleFonts.getTextTheme('Atkinson Hyperlegible', ThemeData(brightness: b).textTheme);
    const shape = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(NkwaRadius.md)));
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      textTheme: text,
      scaffoldBackgroundColor: scheme.surface,
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      extensions: [isDark ? NkwaStatusColors.dark : NkwaStatusColors.light],
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: scheme.surfaceContainerLowest,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(NkwaRadius.lg),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerLowest,
        border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(NkwaRadius.md))),
        contentPadding: const EdgeInsets.symmetric(horizontal: NkwaSpace.md, vertical: 14),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(minimumSize: const Size(0, kNkwaTapTarget), shape: shape),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(minimumSize: const Size(0, kNkwaTapTarget), shape: shape),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        indicatorColor: scheme.primaryContainer,
      ),
    );
  }
}
