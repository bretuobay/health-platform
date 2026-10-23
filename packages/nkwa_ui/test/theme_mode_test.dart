import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nkwa_ui/nkwa_ui.dart';

void main() {
  test('restore reads the saved mode; unknown values fall back to system', () async {
    final store = <String, String>{ThemeModeController.storageKey: 'dark'};
    Future<String?> read(String k) async => store[k];
    Future<void> write(String k, String v) async => store[k] = v;

    final c = await ThemeModeController.restore(read: read, write: write);
    expect(c.value, ThemeMode.dark);
    await c.select(ThemeMode.light);
    expect(store[ThemeModeController.storageKey], 'light');

    store[ThemeModeController.storageKey] = 'sepia';
    expect((await ThemeModeController.restore(read: read, write: write)).value, ThemeMode.system);
  });

  testWidgets('choosing Dark from the button repaints the app dark', (tester) async {
    final c = ThemeModeController(ThemeMode.light);
    await tester.pumpWidget(ThemeModeScope(
      controller: c,
      child: Builder(
        builder: (context) => MaterialApp(
          theme: NkwaTheme.light(),
          darkTheme: NkwaTheme.dark(),
          themeMode: ThemeModeScope.modeOf(context),
          home: const Scaffold(body: Center(child: ThemeModeButton())),
        ),
      ),
    ));
    BuildContext ctx() => tester.element(find.byType(ThemeModeButton));
    expect(Theme.of(ctx()).brightness, Brightness.light);

    await tester.tap(find.byTooltip('Appearance'));
    await tester.pumpAndSettle();
    expect(find.text('Match device'), findsOneWidget);
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();

    expect(c.value, ThemeMode.dark);
    expect(Theme.of(ctx()).brightness, Brightness.dark);
  });

  testWidgets('button renders nothing without a scope', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: ThemeModeButton()));
    expect(find.byTooltip('Appearance'), findsNothing);
  });
}
