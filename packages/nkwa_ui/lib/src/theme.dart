import 'package:flutter/material.dart';

import 'tokens.dart';

/// Gives widgets the raw Baobab palette (Material's ColorScheme has no
/// "surface vs background" or "*-subtle" slots that match the web tokens).
@immutable
class BaobabTheme extends ThemeExtension<BaobabTheme> {
  const BaobabTheme(this.palette);
  final BaobabPalette palette;

  @override
  BaobabTheme copyWith({BaobabPalette? palette}) => BaobabTheme(palette ?? this.palette);

  @override
  BaobabTheme lerp(BaobabTheme? other, double t) => t < .5 ? this : (other ?? this);
}

extension NkwaThemeX on BuildContext {
  BaobabPalette get ui => Theme.of(this).extension<BaobabTheme>()!.palette;
}

/// Material theme dressed as `@baobab-web/ui`: flat, bordered, system font.
abstract final class NkwaTheme {
  static ThemeData light() => _build(BaobabPalette.light, Brightness.light);
  static ThemeData dark() => _build(BaobabPalette.dark, Brightness.dark);

  static TextStyle _t((double, double) s, FontWeight w, Color c) =>
      TextStyle(fontSize: s.$1, height: s.$2 / s.$1, fontWeight: w, color: c);

  static ThemeData _build(BaobabPalette p, Brightness b) {
    final scheme = ColorScheme(
      brightness: b,
      primary: p.primary,
      onPrimary: p.primaryForeground,
      primaryContainer: p.primarySubtle,
      onPrimaryContainer: p.primary,
      secondary: p.mutedForeground,
      onSecondary: p.background,
      secondaryContainer: p.surface,
      onSecondaryContainer: p.foreground,
      error: p.danger,
      onError: p.onStatus,
      errorContainer: p.dangerSubtle,
      onErrorContainer: p.danger,
      surface: p.background,
      onSurface: p.foreground,
      onSurfaceVariant: p.mutedForeground,
      surfaceContainerLowest: p.background,
      surfaceContainerLow: p.surface,
      surfaceContainer: p.surface,
      surfaceContainerHigh: p.surface,
      surfaceContainerHighest: p.border,
      outline: p.muted,
      outlineVariant: p.border,
      shadow: Colors.black,
    );

    // System font stack, like --ui-font-sans. Sizes follow --ui-text-*.
    final text = TextTheme(
      displaySmall: _t((36, 40), FontWeight.w700, p.foreground),
      headlineMedium: _t((24, 32), FontWeight.w700, p.foreground),
      headlineSmall: _t(NkwaType.heading, FontWeight.w600, p.foreground),
      titleLarge: _t(NkwaType.heading, FontWeight.w600, p.foreground),
      titleMedium: _t(NkwaType.body, FontWeight.w600, p.foreground),
      titleSmall: _t(NkwaType.label, FontWeight.w600, p.foreground),
      bodyLarge: _t(NkwaType.body, FontWeight.w400, p.foreground),
      bodyMedium: _t(NkwaType.body, FontWeight.w400, p.mutedForeground),
      bodySmall: _t(NkwaType.caption, FontWeight.w400, p.muted),
      labelLarge: _t(NkwaType.label, FontWeight.w500, p.foreground),
      labelMedium: _t(NkwaType.label, FontWeight.w500, p.foreground),
      labelSmall: _t(NkwaType.caption, FontWeight.w500, p.mutedForeground),
    );

    const buttonShape = RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(NkwaRadius.md)));
    const buttonSize = Size(kNkwaTapTarget, kNkwaTapTarget);
    const buttonPadding = EdgeInsets.symmetric(horizontal: NkwaSpace.md);
    final buttonText = text.labelLarge;
    final border = BorderSide(color: p.border);
    OutlineInputBorder inputBorder(Color c, [double w = 1]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(NkwaRadius.md), borderSide: BorderSide(color: c, width: w));

    return ThemeData(
      useMaterial3: true,
      brightness: b,
      colorScheme: scheme,
      textTheme: text,
      scaffoldBackgroundColor: p.background,
      canvasColor: p.background,
      dividerColor: p.border,
      splashFactory: NoSplash.splashFactory, // web parity: hover/press colour, no ripple
      hoverColor: p.surface,
      highlightColor: Colors.transparent,
      extensions: [BaobabTheme(p)],
      dividerTheme: DividerThemeData(color: p.border, thickness: 1, space: 1),
      appBarTheme: AppBarTheme(
        backgroundColor: p.surface,
        foregroundColor: p.foreground,
        elevation: 0,
        scrolledUnderElevation: 0,
        toolbarHeight: kNkwaTapTarget + NkwaSpace.md,
        shape: Border(bottom: border),
        titleTextStyle: text.titleMedium,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: p.background,
        shadowColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NkwaRadius.lg), side: border),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.background,
        isDense: true,
        constraints: const BoxConstraints(minHeight: kNkwaTapTarget),
        contentPadding: const EdgeInsets.symmetric(horizontal: NkwaSpace.s3, vertical: NkwaSpace.s3),
        border: inputBorder(p.border),
        enabledBorder: inputBorder(p.border),
        focusedBorder: inputBorder(p.primary, 2),
        errorBorder: inputBorder(p.danger),
        focusedErrorBorder: inputBorder(p.danger, 2),
        labelStyle: text.labelMedium?.copyWith(color: p.mutedForeground),
        floatingLabelStyle: text.labelMedium?.copyWith(color: p.foreground),
        hintStyle: text.bodyLarge?.copyWith(color: p.muted),
        helperStyle: text.bodySmall,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.primary,
          foregroundColor: p.primaryForeground,
          minimumSize: buttonSize,
          padding: buttonPadding,
          shape: buttonShape,
          textStyle: buttonText,
          elevation: 0,
        ).copyWith(
          overlayColor: WidgetStatePropertyAll(p.primaryForeground.withValues(alpha: .1)), // hover:bg-primary/90
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.foreground,
          side: border,
          minimumSize: buttonSize,
          padding: buttonPadding,
          shape: buttonShape,
          textStyle: buttonText,
        ).copyWith(overlayColor: WidgetStatePropertyAll(p.surface)),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.foreground,
          minimumSize: buttonSize,
          padding: buttonPadding,
          shape: buttonShape,
          textStyle: buttonText,
        ).copyWith(overlayColor: WidgetStatePropertyAll(p.surface)),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          foregroundColor: p.foreground,
          minimumSize: buttonSize,
          shape: buttonShape,
        ).copyWith(overlayColor: WidgetStatePropertyAll(p.surface)),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: SegmentedButton.styleFrom(
          backgroundColor: p.background,
          foregroundColor: p.foreground,
          selectedBackgroundColor: p.primarySubtle,
          selectedForegroundColor: p.primary,
          side: border,
          minimumSize: buttonSize,
          shape: buttonShape,
          textStyle: buttonText,
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: p.background,
        selectedColor: p.primarySubtle,
        side: border,
        labelStyle: text.labelMedium,
        secondaryLabelStyle: text.labelMedium?.copyWith(color: p.primary),
        checkmarkColor: p.primary,
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: NkwaSpace.s3, vertical: NkwaSpace.sm),
      ),
      switchTheme: SwitchThemeData(
        trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.primary : p.border),
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      listTileTheme: ListTileThemeData(
        shape: buttonShape,
        selectedColor: p.primary,
        selectedTileColor: p.primarySubtle,
        iconColor: p.mutedForeground,
        titleTextStyle: text.bodyLarge,
      ),
      drawerTheme: DrawerThemeData(
        backgroundColor: p.background,
        width: 288, // w-72
        shape: Border(right: border),
        scrimColor: p.foreground.withValues(alpha: .4), // bg-foreground/40
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.background,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NkwaRadius.lg)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: p.foreground,
        contentTextStyle: text.labelLarge?.copyWith(color: p.background),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NkwaRadius.md)),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: p.primary),
      dropdownMenuTheme: DropdownMenuThemeData(textStyle: text.labelLarge),
    );
  }
}
