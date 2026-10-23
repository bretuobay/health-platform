# nkwa_ui

The Baobab **Emerald** design system for Flutter. Its source of truth is `ecommerce-platform/packages/ui/src/tokens/themes/emerald.css`. Change values there first, then in `tokens.dart`.

| File | Contents |
|---|---|
| `tokens.dart` | `BaobabPalette` (light and dark), spacing, radius, type scale, fonts, breakpoints, `kNkwaTapTarget` (44 px) |
| `theme.dart` | `NkwaTheme.light()` and `dark()`, `NkwaText` helpers, `context.ui` (the palette) |
| `theme_mode.dart` | `ThemeModeController` (persistence injected), `ThemeModeScope`, `themeModeMenuItems`, `ThemeModeButton` |
| `widgets.dart` | `PageHeader`, `SectionHeader`, `StatTile`/`StatGrid`, `StatusPill`, `SidebarItem`, `BrandLogo`/`BrandMark`, `EmptyState`, `OfflineBanner`, `TokenNumber` |
| `charts.dart` | Bar and line charts (validated series colours, hover, table view) |
| `testing.dart` | `loadRealFonts()` for widget tests (not exported from the main library) |

`fonts/` holds the bundled Inter and Plus Jakarta Sans, under the OFL licence.

**Rules:**
- No plugins and no `nkwa_core` dependency.
- Screens compose these widgets rather than defining private copies.
- `test/contrast_test.dart` must pass for every token pair.
