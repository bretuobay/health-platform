---
name: flutter-design-system
description: Rules for packages/nkwa_ui, the Baobab Emerald design system for Flutter. Covers tokens (BaobabPalette light/dark, spacing, radius, type, breakpoints), NkwaTheme, bundled fonts, the appearance switcher (ThemeModeController/Scope), shared components (PageHeader, SectionHeader, StatTile/StatGrid, StatusPill, SidebarItem, BrandLogo, EmptyState, charts), contrast rules and when to add a component. Use when changing tokens, the theme or a shared widget, adding a component, styling a new screen, or when someone reaches for a hard-coded colour, font or private copy of an existing component.
---

# Design system (nkwa_ui)

## Goal

Every Baobab app looks like one product (Emerald), every screen composes the same components, and contrast and accessibility hold in both light and dark mode.

## Inspect first

- `packages/nkwa_ui/README.md` and `lib/src/tokens.dart` (the comments explain the semantics).
- The source of truth: `ecommerce-platform/packages/ui/src/tokens/themes/emerald.css` (not the base `tokens.css`).
- `docs/architecture.md`, the UI section; `docs/decisions.md` #11 and #12.

## Invariants

1. **Emerald is upstream.** Change `emerald.css` first, then port the value into `tokens.dart`. Nkwa-only tokens are commented as such: `fieldBorder`, the series colours, `PillTone.brand`.
2. **Surface semantics:**
   - `background` is the tinted page.
   - `surface` is the white plane: cards, header, sidebar, dialogs.
   - Subtle fills inside a card (code blocks, note bubbles, hover) use `background`.
   - Elevation comes from borders, not shadows.
3. **Contrast:**
   - Text is at least 4.5:1; large text and control boundaries at least 3:1. `test/contrast_test.dart` must pass for every pair in light and dark.
   - `mint` is never text. `border` is decorative; control outlines use `fieldBorder`.
4. **No plugins and no `nkwa_core` import.** Anything stateful takes injected callbacks, as `ThemeModeController.restore(read:, write:)` does.
5. **Fonts are bundled** (Inter for UI; Plus Jakarta Sans for display) with their OFL licences. No `google_fonts` and no runtime fetches. Jakarta lacks ɛ/ɔ, so it falls back to Inter.
6. **Status colours are reserved** for status (info, success, warning, critical). Brand emphasis that isn't a status uses `PillTone.brand` or `primarySubtle`/`wash`.
7. **Chart colours come from `palette.series` in fixed order.** Any new series colour must pass the dataviz validator (CVD ΔE ≥ 8, contrast ≥ 3:1 on `surface`) in both modes.

## Defaults

- **Build screens from the existing components:**
  - `PageHeader(eyebrow:, title:, description:, actions:)` for page titles.
  - `SectionHeader(style: SectionStyle.heading)` inside pages; `eyebrow` for group labels.
  - `StatGrid` of `StatTile`s for KPIs. Never private `_Tile` or `_Stat` copies.
  - `StatusPill` for any state; `EmptyState` for empty lists.
- **Add a component when:** a second screen needs the same thing, or a pattern exists in Emerald web (`@baobab-web/ui`). Port the web API's names and props.
- **Text styles:**
  - `Theme.of(context).textTheme.*` for standard roles.
  - `NkwaText.display` / `sans` / `eyebrow` for anything else.
  - Tabular figures for numbers.
- **Dark mode:**
  - Every new colour needs a dark value chosen deliberately, not an automatic inversion.
  - Wide filled panels in dark mode use `surface`, not the light-teal primary (see the sign-in panel).
- **Appearance:** apps install `ThemeModeScope` at the root and pass `ThemeModeScope.modeOf(context)` to every `MaterialApp`. Menus use `themeModeMenuItems<T>()`.

## Decide and flag

- **Changing an Emerald value**: it affects every Baobab app, so do it upstream first.
- **A new token or tone.** Explain why the existing ones don't fit.
- **Removing or renaming a public widget**: both apps break.

## Verify

- `cd packages/nkwa_ui && flutter test` (contrast and theme mode).
- Both apps' `accessibility_test.dart` pass.
- Screenshots in light and dark (see `flutter-testing`).
