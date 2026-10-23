import 'package:flutter/material.dart';

import 'theme.dart';
import 'tokens.dart';

/// The user's appearance choice (System / Light / Dark), remembered per device.
///
/// Storage is injected as a `read`/`write` pair so the design system stays
/// free of plugins: the shape matches both nkwa_core's `KeyValueStore` and
/// `SharedPreferencesAsync.getString/setString`.
class ThemeModeController extends ValueNotifier<ThemeMode> {
  ThemeModeController([super.value = ThemeMode.system, this._write]);

  static const storageKey = 'nkwa.theme_mode';

  final Future<void> Function(String key, String value)? _write;

  /// Loads the saved choice; an unknown or missing value means [ThemeMode.system].
  static Future<ThemeModeController> restore({
    required Future<String?> Function(String key) read,
    required Future<void> Function(String key, String value) write,
  }) async {
    final saved = await read(storageKey);
    return ThemeModeController(ThemeMode.values.asNameMap()[saved] ?? ThemeMode.system, write);
  }

  Future<void> select(ThemeMode mode) async {
    if (mode == value) return;
    value = mode;
    await _write?.call(storageKey, mode.name);
  }
}

/// Puts a [ThemeModeController] in the tree; MaterialApps read [modeOf].
class ThemeModeScope extends InheritedNotifier<ThemeModeController> {
  const ThemeModeScope({super.key, required ThemeModeController controller, required super.child})
      : super(notifier: controller);

  static ThemeModeController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ThemeModeScope>()?.notifier;

  /// The chosen mode, or [ThemeMode.system] when no scope is installed (tests, previews).
  static ThemeMode modeOf(BuildContext context) => maybeOf(context)?.value ?? ThemeMode.system;
}

const _choices = [
  (ThemeMode.system, 'Match device', Icons.brightness_auto_outlined),
  (ThemeMode.light, 'Light', Icons.light_mode_outlined),
  (ThemeMode.dark, 'Dark', Icons.dark_mode_outlined),
];

/// Appearance entries for any popup menu (generic so they mix into menus of
/// any value type; selection is handled by each item's onTap). Empty without a scope.
List<PopupMenuEntry<T>> themeModeMenuItems<T>(BuildContext context) {
  final controller = ThemeModeScope.maybeOf(context);
  if (controller == null) return const [];
  final p = context.ui;
  final t = Theme.of(context).textTheme;
  return [
    PopupMenuItem<T>(
      enabled: false,
      height: 32,
      child: Text('APPEARANCE', style: NkwaText.eyebrow(p.mutedForeground), semanticsLabel: 'Appearance'),
    ),
    for (final (mode, label, icon) in _choices)
      PopupMenuItem<T>(
        onTap: () => controller.select(mode),
        child: Semantics(
          selected: controller.value == mode,
          child: Row(children: [
            Icon(icon, size: 18, color: controller.value == mode ? p.primary : p.mutedForeground),
            const SizedBox(width: NkwaSpace.s3),
            Expanded(
              child: Text(label,
                  style: controller.value == mode ? t.labelLarge?.copyWith(color: p.primary, fontWeight: FontWeight.w600) : null),
            ),
            if (controller.value == mode) Icon(Icons.check, size: 18, color: p.primary),
          ]),
        ),
      ),
  ];
}

/// Icon button that opens the appearance menu; its icon shows the current
/// choice. Renders nothing without a [ThemeModeScope].
class ThemeModeButton extends StatelessWidget {
  const ThemeModeButton({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = ThemeModeScope.maybeOf(context);
    if (controller == null) return const SizedBox.shrink();
    final mode = controller.value;
    return PopupMenuButton<void>(
      tooltip: 'Appearance',
      position: PopupMenuPosition.under,
      icon: Icon(_choices.firstWhere((c) => c.$1 == mode).$3),
      itemBuilder: themeModeMenuItems,
    );
  }
}
