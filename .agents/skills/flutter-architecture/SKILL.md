---
name: flutter-architecture
description: Layering and boundaries for the Flutter apps (apps/clinic, apps/patient) and packages (nkwa_core, nkwa_ui). Covers MVVM with one-way data flow, one ViewModel per screen with immutable state, repositories as the data boundary, when a use case is justified, package dependency direction in the pub workspace, feature boundaries, and dependency injection without a service locator. Use when adding a feature or screen, deciding where code belongs, creating packages, wiring dependencies, refactoring or modularising the apps, or reviewing Flutter code for architectural problems (includes a review checklist).
---

# Flutter architecture

## Goal

Keep the structure predictable: View → screen ViewModel → (optional use case) → repository → data source. Every piece of state has one obvious owner, and core logic is testable with `dart test`, without Flutter.

## Inspect first

- The root `pubspec.yaml` (the workspace members) and each package's `pubspec.yaml` dependencies.
- `apps/clinic/lib/main.dart`, the composition root: how repositories are built (HTTP or demo) and injected through `AppScope`.
- `packages/nkwa_ui/lib/src/view_model_builder.dart`: the whole MVVM glue.

## Invariants

1. **Dependency direction:** `nkwa_core` (pure Dart) ← `nkwa_ui` (Flutter, no data) ← `apps/*`.
   - `nkwa_core` never imports `package:flutter`. Its tests run with `dart test`.
   - `nkwa_ui` never imports `nkwa_core` or any plugin. Persistence is injected (see `ThemeModeController`).
   - Apps depend on both. Packages never depend on apps.
2. **Views never touch data sources.** No `ApiClient`, `http`, `SharedPreferences` or plugin calls in a widget. The chain is always View → ViewModel → repository.
3. **ViewModels hold no `BuildContext`, widgets, `GoRouter`, `ScaffoldMessenger` or animation controllers.**
   - They import `package:flutter/foundation.dart` only (for `ChangeNotifier`/`ValueNotifier`).
   - Navigation and snackbars are View concerns, triggered by state or events.
4. **Features don't import each other's internals.** Files under `features/<a>/` don't import `features/<b>/`.
   - They share through `nkwa_core` and `nkwa_ui`, or through an app-level `lib/app/` module.
   - Cross-feature navigation uses route paths with IDs (`/consult/<encounterId>`), never by passing objects.
   - Known exception: `queue_board_view` imports `servicePoints` from `front_desk`. Move it to `nkwa_core` when you next touch it.
5. **No global singletons or service locators** (`get_it`, top-level mutable instances). Dependencies are created in `main.dart` and passed down through an `InheritedWidget` scope or constructors.
6. **Repositories are interfaces in `nkwa_core`,** with HTTP implementations next to them. Demo and fake implementations live outside production app code (target: a shared demo/testing package).

## Defaults

- **One ViewModel per screen (route).** Reusable widgets get no ViewModel. Create it with `ViewModelBuilder`, which disposes it with the screen.
- **Screen state is one immutable object** exposed read-only. Shape used by the screens:

  ```dart
  sealed class LabState { const LabState(); }
  final class LabLoading extends LabState { const LabLoading(); }
  final class LabReady extends LabState {
    const LabReady({required this.items, this.selected, this.busy = false, this.failure});
    final List<LabWorkItem> items; final LabWorkItem? selected; final bool busy; final Failure? failure;
    LabReady copyWith({...});
  }

  class LabViewModel extends ChangeNotifier {
    LabViewModel(this._lab);
    final LabRepository _lab;
    LabState _state = const LabLoading();
    LabState get state => _state;
    void _emit(LabState s) { _state = s; notifyListeners(); }
    Future<void> load() async { ... }      // the screen calls this; never the constructor
  }
  ```

  - Use a sealed class when the states exclude each other (loading, ready, failed).
  - Use a single class with `copyWith` when several flags can be true at once.
  - Keep `ChangeNotifier` plus `ViewModelBuilder`. Don't add Riverpod, Bloc or Provider without a decision entry: the current glue is about 30 lines and fully testable.
- **ViewModel methods are intents:** `select(item)`, `submit()`, `retry()`. They never throw; failures go into the state. Use `Future<void>` for state-only changes, or return an outcome for one-shot messages, dialogs and navigation.
- **Add a use case only when it earns its place:** it is used by more than one ViewModel, it names a business capability (`CloseConsultation`, `AdmitPatient`), or it coordinates several repositories. A class that forwards one repository call is noise.
- **Composition over inheritance.** No `BaseViewModel`; extract a small collaborator instead (a `Debouncer`, a `PollingTicker`).
- **Typed IDs** where mixing them up would be a bug: `extension type PatientId(String value)`, which costs nothing at runtime.
- **Folder shape per feature:** `features/<feature>/{<screen>_view.dart, <screen>_view_model.dart, widgets/}`. Feature-private widgets are private (`_Foo`) or live in `widgets/`.

## Decide and flag

- **Splitting features into packages** (for example `packages/feature_lab`). Worth it if build times grow, if a second app reuses a feature (the patient app already reuses nothing from the clinic), or for team ownership. Propose it with the dependency graph.
- **A new state-management or DI package.** Needs a decision entry.
- **Separate DTO, domain and UI models.** Do it only where API JSON shapes would otherwise leak into widgets.
- **A new package** (`nkwa_device` for plugin adapters, `nkwa_demo` for fakes). Both are already anticipated in `docs/decisions.md` #12.

## Review checklist

Flag these unless the context justifies them:

- A widget calling `ApiClient`, an HTTP repository, `SharedPreferences` or a plugin directly.
- A ViewModel holding a `BuildContext`, a widget, `GoRouter` or `ScaffoldMessenger`, or importing `material.dart`.
- Public mutable fields on a ViewModel; a mutable `List` or `Map` exposed from a ViewModel or repository.
- A ViewModel doing I/O in its constructor.
- One feature folder importing another's files.
- `nkwa_core` importing Flutter; `nkwa_ui` importing `nkwa_core` or a plugin.
- A repository throwing instead of returning `Err(Failure)`.
- Business rules in a widget's `build` (pricing, eligibility, dose checks).
- Navigation that passes whole objects instead of IDs.
- A new `BaseX` class, a `utils.dart` dumping ground, or a global singleton.

## Verify

- `cd packages/nkwa_core && dart test` passes, so the package is still Flutter-free.
- `grep -rn "package:flutter/material" apps/*/lib/features/*/*_view_model.dart` returns nothing.
- ViewModel tests use fake repositories and no widgets (see `flutter-testing`).
