# nkwa_core

Pure Dart (no Flutter), shared by both apps. Tested with `dart test`.

| File | Contents |
|---|---|
| `models.dart`, `clinical.dart`, `inpatient.dart`, `operations.dart`, `portal.dart`, `reports.dart`, `security.dart` | Domain models and DTOs, matching the API's JSON |
| `repositories.dart`, `clinical_repositories.dart` | Repository interfaces plus their HTTP implementations |
| `api_client.dart` | JSON client: bearer token, tenant header, typed `Failure`s |
| `result.dart` | `Result<T>` = `Ok` or `Err(Failure)`. Repositories never throw. |
| `validators.dart` | Ghana Card, NHIS number, phone (E.164) |
| `offline.dart` | `OfflineOutbox` (append-only writes, UUIDv7, replay and park-on-reject) and the `KeyValueStore` port |

Rule: no Flutter imports here. Device adapters (such as `PrefsStore`) live in the apps.
