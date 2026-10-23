import 'package:flutter/material.dart';

import 'tokens.dart';

/// Gives widgets the raw Baobab palette (Material's ColorScheme has no
/// "surface vs background", "*-subtle" or brand-extra slots).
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

/// Text styles outside the Material TextTheme slots.
abstract final class NkwaText {
  /// Plus Jakarta Sans for display text. Jakarta lacks Ghanaian ɛ/ɔ, so it
  /// falls back to Inter glyph-by-glyph (names like "Kɔfi" never show tofu).
  static TextStyle display((double, double) s, FontWeight w, Color? c) => TextStyle(
        fontFamily: NkwaFonts.display,
        package: NkwaFonts.package,
        fontFamilyFallback: const [NkwaFonts.sans],
        fontSize: s.$1,
        height: s.$2 / s.$1,
        fontWeight: w,
        letterSpacing: -0.01 * s.$1, // -0.01em, as .ui-display
        color: c,
      );

  static TextStyle sans((double, double) s, FontWeight w, Color? c) => TextStyle(
        fontFamily: NkwaFonts.sans,
        package: NkwaFonts.package,
        fontSize: s.$1,
        height: s.$2 / s.$1,
        fontWeight: w,
        color: c,
      );

  /// `.ui-eyebrow`: caption, 600, 0.06em tracking, uppercase (apply toUpperCase on the string).
  static TextStyle eyebrow(Color c) => sans(NkwaType.caption, FontWeight.w600, c).copyWith(letterSpacing: 0.72);

  /// Figures that line up in columns (money, counts, vitals).
  static const tabular = [FontFeature.tabularFigures()];
}

/// Material theme dressed as the Baobab Emerald theme: slate on a mint-tinted
/// page, white bordered cards, deep emerald primary, Inter + Plus Jakarta Sans.
abstract final class NkwaTheme {
  static ThemeData light() => _build(BaobabPalette.light, Brightness.light);
  static ThemeData dark() => _build(BaobabPalette.dark, Brightness.dark);

  static ThemeData _build(BaobabPalette p, Brightness b) {
    final scheme = ColorScheme(
      brightness: b,
      primary: p.primary,
      onPrimary: p.primaryForeground,
      primaryContainer: p.primarySubtle,
      onPrimaryContainer: b == Brightness.light ? p.primary : p.foreground,
      secondary: p.accent,
      onSecondary: p.primaryForeground,
      secondaryContainer: p.wash,
      onSecondaryContainer: p.foreground,
      error: p.danger,
      onError: p.onStatus,
      errorContainer: p.dangerSubtle,
      onErrorContainer: p.danger,
      surface: p.surface,
      onSurface: p.foreground,
      onSurfaceVariant: p.mutedForeground,
      surfaceContainerLowest: p.surface,
      surfaceContainerLow: p.background,
      surfaceContainer: p.background,
      surfaceContainerHigh: p.background,
      surfaceContainerHighest: p.border,
      outline: p.fieldBorder,
      outlineVariant: p.border,
      shadow: Colors.black,
    );

    final d = NkwaText.display, s = NkwaText.sans;
    final text = TextTheme(
      displaySmall: d((36, 40), FontWeight.w700, p.foreground),
      headlineMedium: d(NkwaType.title, FontWeight.w600, p.foreground), // page titles (text-2xl ui-display)
      headlineSmall: d(NkwaType.heading, FontWeight.w700, p.foreground), // section headings
      titleLarge: d(NkwaType.heading, FontWeight.w600, p.foreground), // card titles, patient names
      titleMedium: s(NkwaType.body, FontWeight.w600, p.foreground),
      titleSmall: s(NkwaType.label, FontWeight.w600, p.foreground),
      bodyLarge: s(NkwaType.body, FontWeight.w400, p.foreground),
      bodyMedium: s(NkwaType.label, FontWeight.w400, p.mutedForeground), // secondary text
      bodySmall: s(NkwaType.caption, FontWeight.w400, p.mutedForeground), // captions: AA, never `muted`
      labelLarge: s(NkwaType.label, FontWeight.w500, p.foreground), // buttons
      labelMedium: s(NkwaType.label, FontWeight.w500, p.foreground),
      labelSmall: s(NkwaType.caption, FontWeight.w500, p.mutedForeground),
    );

    const controlRadius = BorderRadius.all(Radius.circular(NkwaRadius.md));
    const controlShape = RoundedRectangleBorder(borderRadius: controlRadius);
    const buttonSize = Size(kNkwaTapTarget, kNkwaTapTarget);
    const buttonPadding = EdgeInsets.symmetric(horizontal: NkwaSpace.md);
    final buttonText = text.labelLarge;
    final border = BorderSide(color: p.border);
    final ring = BorderSide(color: p.focusRing, width: 2); // .ui-focus-ring

    bool has(Set<WidgetState> st, WidgetState x) => st.contains(x);
    // Neutral press/hover wash that works on both page and card surfaces.
    final neutralOverlay = WidgetStateProperty.resolveWith<Color?>((st) {
      if (has(st, WidgetState.pressed)) return p.foreground.withValues(alpha: .08);
      if (has(st, WidgetState.hovered) || has(st, WidgetState.focused)) return p.foreground.withValues(alpha: .04);
      return null;
    });
    WidgetStateProperty<BorderSide?> sideOr(BorderSide? base) =>
        WidgetStateProperty.resolveWith((st) => has(st, WidgetState.focused) ? ring : base);

    OutlineInputBorder inputBorder(Color c, [double w = 1]) =>
        OutlineInputBorder(borderRadius: controlRadius, borderSide: BorderSide(color: c, width: w));

    return ThemeData(
      useMaterial3: true,
      brightness: b,
      colorScheme: scheme,
      textTheme: text,
      fontFamily: 'packages/${NkwaFonts.package}/${NkwaFonts.sans}',
      scaffoldBackgroundColor: p.background,
      canvasColor: p.surface,
      dividerColor: p.border,
      splashFactory: NoSplash.splashFactory, // web parity: colour changes, no ripple
      hoverColor: p.foreground.withValues(alpha: .04),
      focusColor: p.focusRing.withValues(alpha: .12),
      highlightColor: Colors.transparent,
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      extensions: [BaobabTheme(p)],
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: p.primary,
        selectionColor: p.primarySubtle,
        selectionHandleColor: p.primary,
      ),
      dividerTheme: DividerThemeData(color: p.border, thickness: 1, space: 1),
      appBarTheme: AppBarTheme(
        backgroundColor: p.surface,
        foregroundColor: p.foreground,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        toolbarHeight: 64, // min-h-16
        shape: Border(bottom: border),
        titleTextStyle: text.titleSmall,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: p.surface,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NkwaRadius.lg), side: border),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.background, // Emerald Input: bg-background inside white cards
        isDense: true,
        constraints: const BoxConstraints(minHeight: kNkwaTapTarget),
        contentPadding: const EdgeInsets.symmetric(horizontal: NkwaSpace.s3, vertical: NkwaSpace.s3),
        border: inputBorder(p.fieldBorder),
        enabledBorder: inputBorder(p.fieldBorder),
        disabledBorder: inputBorder(p.border),
        focusedBorder: inputBorder(p.focusRing, 2),
        errorBorder: inputBorder(p.danger),
        focusedErrorBorder: inputBorder(p.danger, 2),
        labelStyle: text.labelMedium?.copyWith(color: p.mutedForeground),
        floatingLabelStyle: text.labelMedium?.copyWith(color: p.foreground),
        hintStyle: text.bodyLarge?.copyWith(color: p.mutedForeground),
        helperStyle: text.bodySmall,
        errorStyle: text.bodySmall?.copyWith(color: p.danger),
        prefixIconColor: p.mutedForeground,
        suffixIconColor: p.mutedForeground,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((st) {
            if (has(st, WidgetState.disabled)) return p.border;
            if (has(st, WidgetState.pressed) || has(st, WidgetState.hovered)) return p.primaryHover;
            return p.primary;
          }),
          foregroundColor: WidgetStateProperty.resolveWith(
              (st) => has(st, WidgetState.disabled) ? p.mutedForeground : p.primaryForeground),
          overlayColor: const WidgetStatePropertyAll(Colors.transparent),
          side: sideOr(null),
          minimumSize: const WidgetStatePropertyAll(buttonSize),
          padding: const WidgetStatePropertyAll(buttonPadding),
          shape: const WidgetStatePropertyAll(controlShape),
          textStyle: WidgetStatePropertyAll(buttonText),
          elevation: const WidgetStatePropertyAll(0),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStateProperty.resolveWith(
              (st) => has(st, WidgetState.disabled) ? p.mutedForeground : p.foreground),
          backgroundColor: WidgetStatePropertyAll(p.surface),
          overlayColor: neutralOverlay,
          side: sideOr(border),
          minimumSize: const WidgetStatePropertyAll(buttonSize),
          padding: const WidgetStatePropertyAll(buttonPadding),
          shape: const WidgetStatePropertyAll(controlShape),
          textStyle: WidgetStatePropertyAll(buttonText),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStateProperty.resolveWith(
              (st) => has(st, WidgetState.disabled) ? p.mutedForeground : p.primary),
          overlayColor: neutralOverlay,
          side: sideOr(null),
          minimumSize: const WidgetStatePropertyAll(buttonSize),
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: NkwaSpace.s3)),
          shape: const WidgetStatePropertyAll(controlShape),
          textStyle: WidgetStatePropertyAll(buttonText),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(
          foregroundColor: WidgetStatePropertyAll(p.foreground),
          overlayColor: neutralOverlay,
          side: sideOr(null),
          minimumSize: const WidgetStatePropertyAll(buttonSize),
          shape: const WidgetStatePropertyAll(controlShape),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith(
              (st) => has(st, WidgetState.selected) ? p.primarySubtle : p.surface),
          foregroundColor: WidgetStateProperty.resolveWith((st) =>
              has(st, WidgetState.selected) ? (b == Brightness.light ? p.primary : p.foreground) : p.foreground),
          overlayColor: neutralOverlay,
          side: WidgetStateProperty.resolveWith((st) => has(st, WidgetState.focused)
              ? ring
              : BorderSide(color: has(st, WidgetState.selected) ? p.primary : p.fieldBorder)),
          minimumSize: const WidgetStatePropertyAll(buttonSize),
          shape: const WidgetStatePropertyAll(controlShape),
          textStyle: WidgetStatePropertyAll(buttonText),
        ),
      ),
      chipTheme: ChipThemeData(
        // Emerald Chip: selected = solid primary; default = surface with a border.
        color: WidgetStateProperty.resolveWith((st) => has(st, WidgetState.selected) ? p.primary : p.surface),
        labelStyle: text.labelMedium?.copyWith(
            color: WidgetStateColor.resolveWith(
                (st) => has(st, WidgetState.selected) ? p.primaryForeground : p.foreground)),
        secondaryLabelStyle: text.labelMedium?.copyWith(color: p.primaryForeground),
        checkmarkColor: p.primaryForeground,
        side: WidgetStateBorderSide.resolveWith((st) => has(st, WidgetState.focused)
            ? ring
            : BorderSide(color: has(st, WidgetState.selected) ? p.primary : p.border)),
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: NkwaSpace.s3, vertical: NkwaSpace.sm),
      ),
      switchTheme: SwitchThemeData(
        trackColor: WidgetStateProperty.resolveWith((st) => has(st, WidgetState.selected) ? p.primary : p.surface),
        thumbColor: WidgetStateProperty.resolveWith(
            (st) => has(st, WidgetState.selected) ? p.primaryForeground : p.fieldBorder),
        trackOutlineColor: WidgetStateProperty.resolveWith(
            (st) => has(st, WidgetState.selected) ? p.primary : p.fieldBorder),
        overlayColor: WidgetStatePropertyAll(p.focusRing.withValues(alpha: .12)),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((st) => has(st, WidgetState.selected) ? p.primary : Colors.transparent),
        side: BorderSide(color: p.fieldBorder, width: 1.5),
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(NkwaRadius.sm))),
      ),
      listTileTheme: ListTileThemeData(
        shape: controlShape,
        selectedColor: b == Brightness.light ? p.primary : p.foreground,
        selectedTileColor: p.wash,
        iconColor: p.mutedForeground,
        titleTextStyle: text.bodyLarge,
        subtitleTextStyle: text.bodyMedium,
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: p.primary,
        unselectedLabelColor: p.mutedForeground,
        labelStyle: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
        unselectedLabelStyle: text.labelLarge,
        indicatorColor: p.primary,
        indicatorSize: TabBarIndicatorSize.label,
        dividerColor: p.border,
        overlayColor: neutralOverlay,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: p.primarySubtle,
        elevation: 0,
        height: 64,
        labelTextStyle: WidgetStateProperty.resolveWith((st) => text.labelSmall?.copyWith(
            color: has(st, WidgetState.selected) ? p.foreground : p.mutedForeground,
            fontWeight: has(st, WidgetState.selected) ? FontWeight.w600 : FontWeight.w500)),
        iconTheme: WidgetStateProperty.resolveWith((st) => IconThemeData(
            color: has(st, WidgetState.selected) ? (b == Brightness.light ? p.primary : p.foreground) : p.mutedForeground)),
      ),
      badgeTheme: BadgeThemeData(backgroundColor: p.danger, textColor: p.onStatus),
      popupMenuTheme: PopupMenuThemeData(
        color: p.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 2,
        shadowColor: p.foreground.withValues(alpha: .12),
        shape: RoundedRectangleBorder(borderRadius: controlRadius, side: border),
        textStyle: text.labelLarge,
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(p.surface),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: controlRadius, side: border)),
        ),
      ),
      dropdownMenuTheme: DropdownMenuThemeData(textStyle: text.labelLarge),
      drawerTheme: DrawerThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        width: 288, // w-72
        shape: Border(right: border),
        scrimColor: const Color(0xFF0F172A).withValues(alpha: .4), // bg-foreground/40
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(NkwaRadius.lg))),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NkwaRadius.lg)),
        titleTextStyle: text.titleLarge,
        contentTextStyle: text.bodyLarge,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(color: p.foreground, borderRadius: BorderRadius.circular(NkwaRadius.sm)),
        textStyle: text.labelSmall?.copyWith(color: p.surface),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: p.foreground,
        contentTextStyle: text.labelLarge?.copyWith(color: p.surface),
        actionTextColor: p.primarySubtle,
        shape: RoundedRectangleBorder(borderRadius: controlRadius),
      ),
      dataTableTheme: DataTableThemeData(
        // Emerald Table: header row = bottom border only, no fill, no zebra.
        headingTextStyle: text.labelMedium,
        dataTextStyle: text.bodyLarge?.copyWith(fontFeatures: NkwaText.tabular),
        dividerThickness: 1,
        headingRowColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: p.primary, linearTrackColor: p.border),
    );
  }
}
