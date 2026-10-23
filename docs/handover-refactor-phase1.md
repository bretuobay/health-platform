# Handover: Flutter refactor, phase 1 (ViewModel state, loading, events)

Written 2026-10-24, from repo state `425b3d9`. It's self-contained: read it top to bottom before you touch code.

## 1. Context in one paragraph

Nkwa Health is a hospital management system for Ghana. It has a Go API in `apps/api`, a Flutter staff app in `apps/clinic` and a Flutter patient app in `apps/patient`, plus two shared Dart packages: `packages/nkwa_core` (pure Dart) and `packages/nkwa_ui` (the design system). Every feature works and `make test` is green. This refactor changes **structure only, not behaviour**. The goal is to bring the ViewModels in line with the target architecture before the apps are modularised further.

## 2. Read first, in order

1. `AGENTS.md`, then `.agents/skills/flutter/SKILL.md`. Its **Current drift** list is the source of this work.
2. `.agents/skills/flutter-architecture/SKILL.md`, which has the target ViewModel shape and the review checklist.
3. `.agents/skills/flutter-ui/SKILL.md`. Invariants 1–4 cover one-shot events and `context.mounted`.
4. `.agents/skills/flutter-testing/SKILL.md`.
5. `packages/nkwa_ui/lib/src/view_model_builder.dart`, the whole MVVM glue (about 30 lines). Keep it.

## 3. Scope

This phase covers drift items **1–3** from the `flutter` skill. Items 4–7 are out of scope and listed in §8.

| # | Drift today | Target |
|---|---|---|
| 1 | Public mutable fields on ViewModels (`items`, `selected`, `busy`, `failure`, …) | One immutable state object per screen: `State get state`, changed only through a private `_emit`. Use a sealed class when the states exclude each other, or one class with `copyWith` when flags can combine. |
| 2 | I/O started in the constructor (`LabViewModel(this._lab) { refresh(); }`) | The constructor has no side effects. The screen calls `load()` from the `create:` callback (`create: (c) => LabViewModel(repo)..load()`). |
| 3 | One-shot messages stored as state (`String? toast`) and read with `takeToast()` | An intent returns its outcome (`Future<String?>` or a small result), and the **view** shows the snackbar after `await`, checking `context.mounted`. No toast field on the ViewModel. |

### Files (inventory as of `425b3d9`)

| ViewModel | Lines | I/O in constructor | Toast | Notes |
|---|---|---|---|---|
| `clinic/features/lab/lab_view_model.dart` | 106 | ✓ | ✓ | **Do this one first (the pilot)** |
| `clinic/features/pharmacy/pharmacy_view_model.dart` | 59 | ✓ | ✓ | |
| `clinic/features/claims/claims_view_model.dart` | 88 | ✓ | ✓ | |
| `clinic/features/billing/billing_view_model.dart` | 104 | ✓ | | |
| `clinic/features/dashboard/dashboard_view_model.dart` | 42 | ✓ | | |
| `clinic/features/beds/bed_board_view_model.dart` | 41 | | | Live stream (SSE). Check that subscribe and dispose stay correct. |
| `clinic/features/queue/queue_board_view_model.dart` | 52 | | | Live stream |
| `clinic/features/front_desk/front_desk_view_model.dart` | 161 | | | Multi-step flow. Has an existing unit test. |
| `clinic/features/ward/ward_view_models.dart` | — | check | ✓ | Ward round + chart (MAR) |
| `clinic/features/consult/consult_view_model.dart` | 267 | ✓ | ✓ | **Largest and most clinical: do it last** |
| `patient/features/home_view_model.dart` | 80 | ✓ | ✓ | Polling via `pollEvery:`; toast shown via `addPostFrameCallback` in `home_view.dart` |
| `patient/features/session_view_model.dart` | 77 | | | Sign-in steps; low priority |

Views that read the toast: the `lab`, `pharmacy`, `claims`, `consult` and `ward/chart` views in the clinic app, and `patient/features/home_view.dart`.

## 4. Method

1. **Pilot on lab**, end to end: the state class, `load()`, outcomes in place of the toast, the view updated, plus a new `test/lab_view_model_test.dart`. The test constructs the ViewModel with the demo repository (`World().ops`) and no widgets, calls `load()`, and asserts the state transitions.
2. **Stop and review the pilot diff** against the `flutter-architecture` review checklist. If the pattern needs adjusting (for example, how outcomes are typed), adjust it here once, not later in ten places.
3. **Roll out one ViewModel per commit**, in the table order. Each commit:
   - `refactor(clinic): <feature> view model → immutable state, explicit load, no toast state`
   - adds or updates a ViewModel unit test;
   - keeps `make test` green.
4. **Finish by updating the docs:**
   - Remove items 1–3 from the **Current drift** list in `.agents/skills/flutter/SKILL.md`.
   - Note the pattern in `docs/architecture.md`, under the Flutter MVVM bullet.

### Target sketch (adapt; don't paste blindly)

```dart
final class LabState {
  const LabState({this.items = const [], this.selected, this.report, this.busy = false, this.failure, this.loaded = false});
  final List<LabWorkItem> items; final LabWorkItem? selected; final LabReport? report;
  final bool busy, loaded; final Failure? failure;
  LabState copyWith({...}); // use a sentinel, or explicit clear flags, for nullable fields
}

class LabViewModel extends ChangeNotifier {
  LabViewModel(this._lab);                 // no side effects
  final LabRepository _lab;
  LabState _state = const LabState();
  LabState get state => _state;
  void _emit(LabState s) { _state = s; notifyListeners(); }

  Future<void> load() async { ... }
  /// Returns the message for the view to show, or null on failure (the failure is in state).
  Future<String?> verify() async { ... }
}

// view
onPressed: () async {
  final msg = await vm.verify();
  if (msg != null && context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
}
```

Drafts the user is typing (lab result values, SOAP fields) can stay as an unmodifiable map inside the state, updated through an intent (`setDraft(analyteId, value)`). Don't move them into widget state, because interrupted work must survive rebuilds.

## 5. Constraints (must hold)

- **No behaviour change.** Same screens, the same text, the same permission rules. Existing flow tests (`apps/clinic/test/*_flow_test.dart`, `dashboard_test.dart`, `sign_in_test.dart`, `apps/patient/test/patient_app_test.dart`) must pass **without edits**, unless a test reached into a ViewModel field. In that case update it to `vm.state.x` and say so in the commit.
- **No new packages.** No Riverpod, Bloc, freezed or equatable. Hand-written `copyWith` is fine (decision #2 and the `flutter-architecture` skill).
- **ViewModels import `package:flutter/foundation.dart` only,** never `material.dart`.
- **Accessibility tests stay green** (`accessibility_test.dart` in both apps). Don't weaken them.
- **Don't touch:**
  - the Go API;
  - `nkwa_ui` tokens and theme;
  - `AppScope`;
  - the demo data files, except to add a test helper.
- **Formatting:** don't run `dart format` over whole files. The repo isn't formatter-clean, and full-file reformatting buries the diff. Match the surrounding style (lines up to about 120 characters).

## 6. Environment

- Toolchains: `export PATH=~/sdk/go/bin:~/sdk/flutter/bin:~/sdk/shim:$PATH` (Go 1.26, Flutter 3.47).
- `make test` from the repo root runs everything. The Go DB tests use `TEST_DATABASE_URL` from the gitignored `.env`.
- Per app: `cd apps/clinic && flutter test test/<file>.dart`.
- Visual check: `NKWA_SCREENSHOTS=1 flutter test test/screenshots_test.dart --update-goldens`, then open the PNGs in `test/screenshots/`.
- **A live browser check isn't possible here.** Headless Chromium hangs on Flutter web in this WSL environment. Rely on the widget tests and screenshots.
- `make web-demo` runs the clinic with demo data on :8080 if a human wants to click through. Logins are in `docs/dev-logins.md`.
- Commits end with the trailer `Co-Authored-By: <your model> <noreply@anthropic.com>`. The repo is local only: **don't push**, and don't add a remote.

## 7. Done when

- [x] Every ViewModel in §3 exposes a single read-only `state`, has no public mutable fields, and does no I/O in its constructor.
- [x] `grep -rn "takeToast\|toast" apps/*/lib` returns nothing (apart from comments, if you must).
- [x] `grep -rn "package:flutter/material" apps/*/lib/features/**/*view_model*.dart` returns nothing.
- [x] Each refactored ViewModel has a unit test that needs no widgets.
- [x] `make test` is green, and the flow tests are unchanged (or listed in the commits).
- [x] Screenshots of lab, pharmacy, consult and the patient home tab are reviewed with no visual change.
- [x] The drift list and `docs/architecture.md` are updated, with one closing commit.

## 8. Out of scope (later phases, in order)

- **Phase 2:** split `AppScope` into per-feature dependencies (drift 4). Move the demo repositories and fakes into a shared `packages/nkwa_demo`, used by tests, demo mode and the patient app (drift 5). Move `servicePoints` from `front_desk` into `nkwa_core` (the cross-feature import).
- **Phase 3 (decide first):** feature packages (drift 6), and offline reads or other offline workflows (drift 7). Both are decide-and-flag items: propose them to the user with the trade-offs and don't start them.

## 9. If you get stuck

- **A flow test fails after a refactor.** Most likely the view no longer calls `load()`, or an outcome isn't awaited before `pumpAndSettle`. Compare with the pilot.
- **A live stream screen (beds, queue) stops updating.** The subscription moved out of the constructor but isn't started in `load()`, or it's cancelled too early. Keep `dispose()` cancelling it.
- **You're unsure whether something changes behaviour.** Stop and ask the user; don't guess on clinical screens (consult, ward/MAR, lab verify).

## 10. Completion notes (2026-10-24)

- The lab pilot and all 13 ViewModels in §3 now use immutable state and explicit loading, with outcomes returned to the view. Front desk and session remain intent-driven with no initial I/O.
- The final inventory audit also found `PrivacyReviewViewModel` embedded in `privacy_review_view.dart`, outside the original table. It follows the same pattern now and lives in `privacy_review_view_model.dart`, with its own unit test.
- ViewModel tests cover immutable snapshots, action outcomes, failures, delayed refresh timing, offline vitals, stream subscriptions and polling disposal. A consult widget test checks that the allergy prompt opens once and cancellation is reported without replay on rebuild.
- Existing flow-test edits are limited to ViewModel API access in `phase2_flow_test.dart`, `phase3_flow_test.dart`, `consult_billing_flow_test.dart` and `patient_app_test.dart`. Their widget-flow and clinical assertions are retained. The patient test helper reads `session.state.profiles`.
- Screenshot review: lab, pharmacy and patient home (light/dark) are byte-identical to the pre-refactor screenshots. Consult desk (light/dark) and phone differ only in the displayed vitals/note timestamps; the layout is unchanged.
- Final `make test` is green: Go vet/tests, workspace analysis, both shared packages and both apps, including the accessibility suites.
- Go, `AppScope`, shared UI tokens/theme, demo data and dependencies are unchanged. No remote or deployment is involved.
