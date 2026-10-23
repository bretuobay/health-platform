---
name: flutter-data-layer
description: Data-layer rules for the Flutter apps. Covers repositories as the boundary (interfaces in nkwa_core, HTTP implementations, demo fakes), ApiClient headers and timeouts, JSON models and fromJson/toJson, Result/Failure instead of exceptions, failure categories, money as integer pesewas, typed IDs, device storage through the KeyValueStore port, and data minimisation on shared devices. Use when creating or changing a repository, model, API call, JSON mapping, error handling, or anything that stores data on the device.
---

# Data layer

## Goal

Repositories own the app's data and the rules for changing it. Infrastructure types and exceptions never reach a ViewModel or widget, and the app's models agree with the Go API's JSON.

## Inspect first

- `packages/nkwa_core/lib/src/`:
  - `result.dart` (`Result`, `Ok`, `Err`, the `Failure` types)
  - `api_client.dart`
  - `repositories.dart`, `clinical_repositories.dart`
  - the model files
- The Go handler you're calling (`apps/api/internal/<context>/http.go`) and its DTOs. The API is the source of truth for wire shapes.

## Invariants

1. **Repositories return `Future<Result<T>>` and never throw.** Network, decoding and HTTP errors become a `Failure` subtype at the repository or ApiClient edge. ViewModels `switch` on `Ok`/`Err`.
2. **Failures are categorised.** The UI decides behaviour from the category, never from status codes or exception types:
   - `NetworkFailure`: transient, retry or queue offline.
   - `AuthFailure`: sign in again, or step-up.
   - Validation and conflict: show them inline.
   - Not found.
   - Permanent server error.
3. **Money is `int` pesewas** wrapped in a money type (`.cedis` for display). Never `double`.
4. **Models are immutable** (`final` fields, `const` constructors, unmodifiable lists). `fromJson` tolerates unknown fields, so new API fields never break old apps.
5. **`nkwa_core` stays pure Dart:** the `http` package only, no Flutter, no plugins. Device storage goes through the `KeyValueStore` port, and apps provide the adapter (`PrefsStore`).
6. **Store only what the device needs** on shared devices:
   - The offline outbox, the idle-lock PIN hash and UI preferences.
   - Never cache clinical records, results or patient lists in device storage without a decision entry: shared tablets, Act 843.
   - Never log patient data.
7. **Every request is tenant-scoped and authenticated** through `ApiClient` (bearer token plus the `X-Nkwa-Tenant` header for the portal). Never build headers by hand in a repository.

## Defaults

- **One repository per bounded context**, matching the API contexts: `PatientRepository`, `QueueRepository`, `EncounterRepository`, `LabRepository` and so on. An interface comes first, then `Http<X>Repository`, then a demo/fake.
- **Explicit timeouts** for Ghanaian networks (connect around 10 s, read around 30 s). Retry idempotent GETs once at most. Never silently retry POSTs; use the outbox for writes that must survive.
- **Pagination and filtering happen server-side.** Don't fetch everything and filter in Dart.
- **Live data** (queue board, bed board) uses SSE through the repository, exposed as a `Stream`. The ViewModel subscribes and the screen disposes it.
- **Mapping:**
  - Keep `fromJson` next to the model.
  - Add a separate DTO only when the wire shape differs from what the UI needs.
  - Write enums with an explicit wire value and parse unknown values to a fallback, never a crash.

## Decide and flag

- **A new device-stored field** (privacy).
- **Code generation** (`json_serializable`, `freezed`). It would reduce boilerplate but adds build_runner to every change. Propose it for the whole of `nkwa_core` or not at all.
- **A local database** (drift or sqflite) for offline reads. A big change: see `flutter-offline-sync`.
- **Breaking API changes.** Change the Go DTO and the Dart model in the same commit, with a test on each side.

## Verify

- `cd packages/nkwa_core && dart test`.
- Model tests decode a realistic API JSON sample, including an unknown extra field and a missing optional field.
- Repository tests use a fake HTTP client (`MockClient` from `package:http/testing.dart`) to cover success, 401, 5xx and a network exception, each producing the right `Failure`.
