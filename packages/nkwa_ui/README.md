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
## Web icons

Run `make icons` from the repository root to regenerate the staff and patient
apps' favicons, Apple touch icons and install icons. `make icons-check` verifies
that the committed assets match their definition.

The generator in `tool/generate_web_icons.dart` follows Baobab web UI's favicon
pipeline: an outlined monogram on an Emerald mark with a tighter bottom-left
corner, a browser-colour-scheme SVG, and full-bleed Apple/maskable variants.
Nkwa uses the bundled Plus Jakarta Sans Bold “N”, matching `BrandMark`.
Colours come directly from `BaobabPalette`; the outline is stored as vectors,
so generation needs no system fonts, extra dependencies or network access.
