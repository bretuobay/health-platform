---
name: flutter-testing
description: Testing strategy for the Flutter code. Covers what to test at which level (nkwa_core unit tests with dart test, ViewModels with fake repositories, widget and flow tests through the real app shell, accessibility guidelines, token contrast, the opt-in screenshot harness), deterministic async (fake clocks, no real delays), shared fakes and fixtures (test/support.dart, seeded worlds), and real-font loading. Use when writing or reviewing any test, implementing a feature (every feature ships with tests), fixing a bug (failing test first), or setting up fakes, fixtures or test helpers.
---

# Flutter testing

## Goal

Fast, deterministic tests at the boundaries where behaviour lives: most of them in pure Dart or headless widget tests, with accessibility and visuals checked by machine, not by memory.

## Inspect first

- `apps/clinic/test/support.dart` (`World`, `routed()`, `seeded()`) and `apps/patient/test/support.dart` (`signedIn()`).
- `apps/*/test/accessibility_test.dart` and `screenshots_test.dart`; `packages/nkwa_ui/lib/testing.dart` (`loadRealFonts`).
- `packages/nkwa_core/test`.

## Invariants

1. **Deterministic.** No real network, no real `Future.delayed` waits, no dependence on wall-clock time or test order.
   - Use `tester.pump(duration)` / `pumpAndSettle`.
   - Inject polling intervals (`pollEvery:`) and clocks.
2. **For a bug fix, write the failing test first,** then fix.
3. **Every new screen is added to `accessibility_test.dart`.** The tests check `textContrastGuideline`, `iOSTapTargetGuideline` (44 px) and `labeledTapTargetGuideline`, in light and dark at 1366×900 and 390×844 (phone and tablet for the patient app). A failure is a real bug; don't weaken the check.
4. **Every token change keeps `nkwa_ui/test/contrast_test.dart` green.**
5. **Find widgets by what the user perceives:** `find.text`, `find.byTooltip`, semantics labels. Use keys only when there is no semantic handle. Eyebrow headers render in caps, so match case-insensitively or by semantics label.
6. **Fakes, not mocks.** Use the demo repositories (`World`) or small hand-written fakes that implement the `nkwa_core` interface. No mocking framework is needed.

## Defaults

| Level | Where | What |
|---|---|---|
| Pure Dart | `packages/nkwa_core/test` | Validators, models and JSON, `Result` mapping, outbox replay and parking |
| ViewModel | `apps/*/test/*_view_model_test.dart` | State transitions with fake repositories, constructed with no widgets (requires the explicit `load()` target pattern) |
| Flow / widget | `apps/*/test/*_flow_test.dart` | A role signs in or opens a route through the real shell (`w.routed(user, path)`), acts, and asserts the outcome |
| Accessibility | `apps/*/test/accessibility_test.dart` | Guidelines per role screen, both themes, both sizes |
| Design system | `packages/nkwa_ui/test` | Token contrast, theme mode, component behaviour |
| Visual review | `screenshots_test.dart` (opt-in) | `NKWA_SCREENSHOTS=1 flutter test test/screenshots_test.dart --update-goldens`; PNGs go to the gitignored `test/screenshots/`. Look at them before calling UI work done. |

- **Real fonts:** call `setUpAll(loadRealFonts)` in any test that measures text or renders screenshots. The default test font is Ahem boxes, which hide overflow and contrast problems.
- **Sizes:** set `tester.view.physicalSize` and `devicePixelRatio = 1`, and `addTearDown(tester.view.reset)`.
- **Seeded data:** extend `seeded()` (clinic) or `signedIn()` (patient) rather than building state in each test. Keep the setup realistic: a consult in progress, an admission, a lab order.
- **Go side:** API behaviour (RLS, outbox, permissions) is tested in Go against the Neon test branch. Don't re-test server rules in Flutter; test that the app *reacts* correctly to each `Failure`.

## Decide and flag

- **Golden tests in CI** (pixel comparison). They are brittle across Flutter versions and machines; the screenshots are for review only today.
- **Real-browser E2E** (Playwright or `integration_test`). Headless Chromium could not run Flutter web in the WSL dev environment; it needs a real Chrome or a CI runner.

## Verify

- `make test` is green: `flutter analyze` plus all packages and apps.
- New behaviour has a test at the lowest level that can see it, plus an accessibility entry if it adds a screen.
