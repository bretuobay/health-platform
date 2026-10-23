---
name: flutter
description: Entry point for all Flutter/Dart work in this repo: the staff app (apps/clinic), the patient app (apps/patient) and the shared packages nkwa_core (pure Dart) and nkwa_ui (Emerald design system). Use it whenever you create, change, plan, refactor or review Dart, pubspec or Flutter test files, or answer how something should be built in the Flutter apps, even if the request never says Flutter. It gives the core invariant, what to inspect first, the current drift from the target architecture, and which flutter-* skill to load next.
---

# Flutter: start here

## The invariant

> **One-way data flow:**
> - Views render immutable state and send intents up.
> - ViewModels own screen state and logic.
> - Repositories own application data and return `Result`, never throwing.
> - Local storage is the read source for anything that must work offline.
>
> **Ownership:**
> - Dependencies are injected at the composition root, never looked up globally.
> - Pure Dart (`nkwa_core`) knows nothing about Flutter.
> - The design system (`nkwa_ui`) knows nothing about data.
>
> **Tests:** verify behaviour at those boundaries.

Every flutter-* skill expands on this. When a rule seems to conflict with a task, go back to it.

## Inspect first

1. `docs/architecture.md` (system, event map, UI section) and `docs/decisions.md`.
2. The app README (`apps/clinic/README.md`, `apps/patient/README.md`) and the package READMEs.
3. The feature next to yours (`apps/clinic/lib/features/<x>/`). Copy its shape unless it shows a drift item listed below.
4. `docs/gaps-to-production.md`, so you don't build on a placeholder (dev auth, fake OTP, CSV claims).

## Which skill next

| Task | Skill |
|---|---|
| Where code goes, packages, DI, ViewModel shape, feature boundaries | `flutter-architecture` |
| Widgets, screens, navigation (go_router), state wiring, accessibility | `flutter-ui` |
| Tokens, theme, shared components, dark mode, fonts | `flutter-design-system` |
| Repositories, API client, models and JSON, `Result`/`Failure`, storage | `flutter-data-layer` |
| Anything written while offline, the outbox, sync status | `flutter-offline-sync` |
| Any test, fakes, a11y and screenshot harnesses | `flutter-testing` |

## Rules vs defaults

- **Invariants** are hard rules. Break one only with an entry in `docs/decisions.md`.
- **Defaults** are the normal choice. Deviate when the context justifies it, and say why in the PR or commit.
- **Decide and flag** items need the user's call. Propose them with the trade-off; don't just do them.

## Current drift (targets for the planned refactor)

The code works, and tests pass. These gaps from the target are known; fix them when you touch the area, or in a dedicated refactor.

1. **Mutable public ViewModel fields.** Example: `LabViewModel.items`, `selected`, `busy`, `failure`, `toast`. The target is a single immutable state object per screen (see `flutter-architecture`).
2. **ViewModels start work in their constructor** (`refresh()` in `LabViewModel(...)`). The target is an explicit `load()` called by the screen, so the VM can be constructed in tests without side effects.
3. **One-shot UI events (`toast`) are stored as state and consumed with `takeToast()`.** The target is a separate event stream or callback (see `flutter-ui`).
4. **`AppScope` is one service bag** holding every repository. The target is per-feature dependencies, so a feature declares only what it uses.
5. **Demo data lives inside `apps/clinic/lib/data/`**, as a 758-line `demo_clinic.dart`. The target is fakes in a shared `nkwa_testing`/`nkwa_demo` package, reused by tests, demo mode and the patient app.
6. **Features are folders in one app package.** A split into feature packages is a *decide-and-flag* item (see `flutter-architecture`).
7. **Only registration and vitals are offline.** Reads come from the network, not a local store (see `flutter-offline-sync`).

## Verify (every change)

```sh
flutter analyze                     # repo root: workspace-wide, must be clean
make test                           # Go + nkwa_core + nkwa_ui + clinic + patient
```

For UI changes, also run the screenshot harness and look at the PNGs (see `flutter-testing`).
