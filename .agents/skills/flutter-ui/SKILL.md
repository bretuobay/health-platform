---
name: flutter-ui
description: Flutter widget and screen rules for apps/clinic and apps/patient. Covers screen widgets versus stateless components, state flowing down and intents up, ViewModelBuilder wiring, one-shot events (snackbars, navigation), effects and lifecycles, go_router with permission-gated routes, responsive layout (desk, tablet, phone), accessibility (semantics, 44px targets, contrast), user-facing text, and clinical ergonomics (shared tablets, gloves, glare, interruptions). Use whenever you write, change or review a widget, a screen, routes, or UI state wiring.
---

# Flutter UI

## Goal

Screens render immutable state, send intents up, and stay usable on a shared ward tablet, a front-desk PC and a patient's low-end phone, by staff who get interrupted mid-task.

## Inspect first

- The `nkwa_ui` components (`PageHeader`, `SectionHeader`, `StatTile`/`StatGrid`, `StatusPill`, `EmptyState`, `OfflineBanner`, `TokenNumber`, `SidebarItem`). Reuse or extend them before writing new ones (see `flutter-design-system`).
- `apps/clinic/lib/app/shell.dart` (navigation groups, `destinationsFor`, `homeFor`) and `buildRouter` in `main.dart`.
- A sibling screen's view file.

## Invariants

1. **The ViewModel is bound at the screen boundary only.** `ViewModelBuilder` sits in the screen widget, and child widgets receive plain values and callbacks. A widget below the screen never takes a ViewModel parameter, because that couples it, breaks reuse and makes widget tests heavier.
2. **No work in `build`.** No I/O, no `vm.load()`, no `setState` or `notifyListeners` during build.
   - Start loading from the ViewModel creation callback (`create: (c) => Vm(repo)..load()`) or `initState`.
   - Subscribe and unsubscribe in `initState`/`dispose`.
   - For post-frame work use `WidgetsBinding.instance.addPostFrameCallback` sparingly.
3. **One-shot events are not state.** Snackbars, navigation and dialogs after an action are triggered from the intent's result (`final ok = await vm.pay(); if (ok && context.mounted) ...`) or from a `Stream` of events the screen listens to.
   - Never render them from a field that `build` reads and clears.
   - The current `takeToast()` is drift (see the `flutter` skill).
4. **Always check `context.mounted` after an `await`,** before using the context.
5. **Status is an icon plus a label,** using `StatusPill` and its `PillTone` mapping. Never colour alone, and never a raw enum name (`b.status.name` in UI text is drift).
6. **Accessibility is tested** (see `flutter-testing`):
   - Every tappable is at least 44×44 (`kNkwaTapTarget`).
   - Every icon-only control has a `tooltip` or semantics label.
   - Headings use `Semantics(header: true)`, which `PageHeader` and `SectionHeader` already do.
   - Live changes (errors, "your turn") use `liveRegion`.
7. **Colours, type and spacing come only from the theme and tokens** (`context.ui`, `Theme.of(context).textTheme`, `NkwaSpace`, `NkwaRadius`). No `Color(0x…)`, `Colors.red`, `colorScheme.*Container` or magic numbers in features.
8. **Routes are permission-gated in one place** (`destinationsFor` + `buildRouter` redirects). Hiding a nav item is for clarity only; the API enforces access.
9. **Route parameters are IDs** (`/ward/:admissionId`). The destination screen loads its own data.

## Defaults

- **Responsive:** branch with `LayoutBuilder` on `NkwaBreakpoint` values (sm 640, md 768, lg 1024), not on `Platform`.
  - The sidebar shows at `md` and above; a drawer below that.
  - Check every new screen at 1366×900 and 390×844.
- **Lists:** `ListView.builder` for anything that can grow; `ListView(children: …)` only for short, fixed content.
- **Forms:**
  - `TextField` labels are visible, not placeholders only.
  - Use the right `keyboardType` and `autofillHints`.
  - Validate inline beside the field, and validate in `nkwa_core` (validators) so the API and app agree.
- **Loading, empty and error states:**
  - Every async screen has all three. Use `EmptyState` for empty.
  - Errors show the `Failure.message` with an icon, plus a retry for transient failures.
  - Don't show a full-page spinner when stale data is already on screen.
- **Destructive or clinical-commit actions** (discharge, verify, dispense, void) need a confirmation that names the patient and the action.
- **Clinical ergonomics:**
  - Primary action bottom-right of its card.
  - Allergies and critical flags are always visible, never behind a tap.
  - The patient banner shows name, MRN, age and payer on every patient-scoped screen.
  - Interrupted work isn't lost: keep drafts in the ViewModel or the outbox, not in widget state that disappears.
- **Text:**
  - Sentence case, plain words ("Collect sample", not "Submit").
  - Numbers use tabular figures (`NkwaText.tabular`); money uses `.cedis`.
  - Patient app helper text is at least 14 px.
- **Keys:** pass a `ValueKey` when the same widget type swaps identity (per patient or profile), so state doesn't leak between records.

## Decide and flag

- **Localisation** (Twi, Ga, Ewe, French). Strings are inline English today. Introducing `flutter_localizations` + ARB is a project-wide change; propose it, don't start it piecemeal.
- **New navigation patterns** (nested shells, tabs as routes, deep links into the patient app).
- **Animations beyond `NkwaMotion` durations,** on low-end devices.

## Verify

- `flutter test` passes, including `accessibility_test.dart`.
- Screenshot the new screen in light and dark, at desk and phone sizes, and look at it (see `flutter-testing`).
- No hard-coded colours: `grep -rnE "Color\(0x|Colors\.[a-z]" apps/*/lib/features` returns nothing new.
