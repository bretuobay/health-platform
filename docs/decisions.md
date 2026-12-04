# Decision log

One line per decision, newest last. To change a decision, add a new entry that supersedes the old one. Never edit an old entry.

| # | Date | Decision | Why | Revisit when |
|---|---|---|---|---|
| 1 | 2026-10-23 | Go modular monolith with DDD contexts (`internal/<context>/{domain,service,postgres,http}`) | A small team gets one deployable unit with clear seams. Contexts talk only through outbox events. | A context needs independent scaling or a separate team |
| 2 | 2026-10-23 | Flutter for staff (desktop, tablet, web) and the patient app, using MVVM with no state framework | One codebase for every device. Matches `mvvm-core` thinking. | — |
| 3 | 2026-10-23 | Postgres with RLS on `tenant_id`; Neon for dev/test, **self-hosted for production** | A missed `WHERE` can't leak data across tenants. No Neon-only features, so the database is portable. | Data residency (Neon has no African region) |
| 4 | 2026-10-23 | Transactional outbox with **per-consumer delivery** (`outbox_deliveries`) | Each consumer gets each event exactly once, regardless of instance or build. Proves "no order without a charge". | Moving the relay to Pub/Sub |
| 5 | 2026-10-23 | Staff identity via Neon Auth now, self-hosted Better Auth later; API verifies JWKS only | Switching is a config change (`AUTH_JWKS_URL`, `AUTH_ISSUER`). Roles stay in Nkwa's database. | Neon Auth lacks `amr`/`auth_time` or phone OTP |
| 6 | 2026-10-23 | Payments: Paystack first, Hubtel second, behind one `payments.Provider` port | MoMo is how Ghanaians pay. Same factory pattern as `@eco/billing`. | — |
| 7 | 2026-10-23 | Money as `int64` pesewas plus an ISO currency code | No floating-point rounding in bills or claims. | — |
| 8 | 2026-10-23 | Offline writes are **append-only** (registration, vitals), with client UUIDv7 IDs | Avoids merge logic for clinical data. Edits need the network. | Pilot shows queueing or ward work must survive outages (see gaps §4) |
| 9 | 2026-10-23 | Clinical model is FHIR-shaped but not stored as FHIR; `internal/fhir` maps to R4 | Keeps the domain model simple, and interop is a mapping layer. | — |
| 10 | 2026-10-23 | MFA enforced from the token's `amr` claim; 15-minute step-up for exports, FHIR and break-the-glass | Health data falls under Act 843. Shared terminals are common. | — |
| 11 | 2026-10-23 | UI is the Baobab **Emerald** theme (not the base `tokens.css`); sidebar kept; dark mode follows the device with a user override | One brand across Baobab apps. Contrast and a11y are enforced by tests. | — |
| 12 | 2026-10-23 | `nkwa_ui` stays plugin-free: persistence is injected (`read`/`write` pair) | Keeps the design system portable and testable. | The patient app needs the outbox → extract a `nkwa_device` adapters package |
| 13 | 2026-12-04 | Pin the Flutter SDK in CI (`flutter-version` in `.github/workflows/ci.yml`) to the version used locally, 3.47.7 | Unpinned `stable` pulled 3.50.1, which deprecates `package:flutter/material.dart` in favour of `package:material_ui`. `flutter analyze` treats the 45 resulting infos as fatal, so CI broke without a code change. SDK upgrades must be deliberate. | Migrating to `material_ui`: bump the CI pin and the local SDK in the same PR |
