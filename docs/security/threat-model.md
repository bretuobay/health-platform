# Threat model (STRIDE, v1)

Scope: Go API (Cloud Run), clinic + patient Flutter apps, Postgres, IdP (Neon Auth → self-hosted Better Auth),
payment/SMS providers. Data: special-category health data (Ghana Data Protection Act 2012, Act 843).

| # | Threat | Where | Control in place | Residual / next |
|---|---|---|---|---|
| S1 | Stolen staff password | Login | MFA required for all staff (`AUTH_REQUIRE_MFA`, `amr` claim); step-up (2nd factor ≤ 15 min) for exports, FHIR, break-the-glass | Confirm IdP emits `amr`/`auth_time`; enforce passkeys/TOTP over SMS at the IdP |
| S2 | Forged/replayed tokens | API | JWKS signature, issuer, audience, expiry checks | Short token lifetime at IdP (≤ 15 min, refresh) |
| S3 | Patient impersonation (portal) | Patient app | Session bound to a phone; every route checks profile ownership | Real phone OTP (dev token today); SIM-swap: money still needs the MoMo PIN |
| T1 | Tampering with audit trail | DB | `audit_events` append-only for `nkwa_app` (UPDATE/DELETE revoked); writes in the same tx as the action | Ship audit to write-once storage (BigQuery/GCS bucket lock) |
| T2 | Webhook forgery (payments) | `/webhooks/*` | Paystack HMAC-SHA512; idempotent settlement by unique reference | Hubtel callbacks unsigned: IP allowlist + status re-check before go-live |
| R1 | "I didn't open that record" | API | Every read/write/export/print audited with actor; patients see who viewed their record | — |
| I1 | Cross-hospital data leak | DB | Postgres RLS on every tenant table; app role cannot bypass; tested (tenant B sees nothing) | Periodic RLS coverage check in CI (every table has a policy) |
| I2 | Curious staff browsing records | API | Need-to-know gate on clinical records; break-the-glass with reason, 12 h grant, review queue, self-review blocked | Tune care-relationship rules with the pilot's privacy officer |
| I3 | Data leaving without consent | FHIR / SMS | Consent per purpose; FHIR blocked on withdrawn `record_sharing`; SMS honours consent | Consent capture UX on paper forms for low-literacy patients |
| I4 | Sensitive data in caches/logs | HTTP / logs | `Cache-Control: no-store`; search queries not logged; SMS minimised (first name + initial, MRN) | Log redaction review before go-live |
| I5 | Data residency | Infra | Secrets pinned to `africa-south1`; DB behind a URL seam | Pilot DB on Neon EU (decided for testing); production on self-hosted Postgres in-region |
| D1 | Request floods | API | Per-user/IP token bucket (10 req/s, burst 120); body size limits; timeouts | Cloud Armor in front of Cloud Run for L7 DDoS |
| D2 | Poison events stall work | Outbox | Per-consumer delivery with attempt cap; other consumers unaffected | Alert on `outbox_deliveries.attempts >= 10` |
| E1 | Privilege escalation | API | Permission per route; roles → permissions in DB; patient sessions carry no staff permissions | Admin UI for role changes with 4-eyes approval |

Dependency hygiene: `govulncheck` clean (Go 1.26.10, deps updated 2026-10-23). Run in CI on every PR.

**Before Gate 2 (PRD): external penetration test.** Hand the tester this file, the route list (`cmd/api/main.go`) and
staging credentials for each role.
