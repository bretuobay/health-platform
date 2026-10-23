# Nkwa Health

Hospital management for Ghanaian hospitals (50–500 beds). A Baobab product.
Go modular monolith + Flutter (desktop / tablet / mobile / web) + Postgres (Neon) on GCP.

Read first: [`docs/architecture.md`](docs/architecture.md). All docs are listed in [`docs/README.md`](docs/README.md).
Local logins (staff + patient app + API tokens): [`docs/dev-logins.md`](docs/dev-logins.md).

| Path | What |
|---|---|
| `apps/api` | Go API: `internal/<context>/{domain,service,postgres,http}.go` |
| `apps/clinic` | Flutter staff app: MVVM (`*_view_model.dart` + `*_view.dart`) |
| `apps/patient` | Flutter patient app: family profiles, live queue, results, medicines, MoMo bills |
| `packages/nkwa_core` | Pure-Dart models, API client, repositories, validators |
| `packages/nkwa_ui` | Baobab Emerald design system: tokens, bundled fonts, theme and appearance switcher, components, charts |
| `db/migrations` | SQL schema with RLS tenant isolation and append-only audit |

## Run

```sh
make web-demo                 # Flutter app with demo data, no backend → http://localhost:8080

# Real stack (Neon dev DB; connection strings live in the gitignored .env)
make db-migrate db-seed       # safe to re-run; migrates dev + test branches
make api                      # terminal 1: Go API on :8081
make web                      # terminal 2: app on :8080 → sign in as any seeded user (dev: any password + any 6 digits)
                              # users: front-desk-1, doctor-1, nurse-1, lab-1, lab-2, pharmacist-1, billing-1, admin-1
make patient                  # patient app on :8082 (sign in with 0244123456, any 6 digits)
make test
```

Integrations fall back to safe dev defaults when keys are absent:

| Env | Effect |
|---|---|
| `PAYSTACK_SECRET_KEY` | Paystack MoMo; webhook `POST /webhooks/paystack` (HMAC-verified) |
| `HUBTEL_API_ID`, `HUBTEL_API_KEY`, `HUBTEL_POS_SALES_ID`, `HUBTEL_CALLBACK_URL` | Hubtel MoMo; webhook `POST /webhooks/hubtel` |
| `PAYMENTS_PROVIDER` | `paystack` or `hubtel` when both are configured (default: Paystack) |
| `HUBTEL_SMS_CLIENT_ID`, `HUBTEL_SMS_CLIENT_SECRET`, `SMS_SENDER_ID` | Real SMS; otherwise messages are logged and recorded in `sms_messages` |

No keys → sandbox payments (auto-approve) and log-only SMS.

Security: `AUTH_REQUIRE_MFA` (default `true`) rejects staff tokens without a second factor; dev tokens
`dev:<staff>#nomfa` / `#stale` simulate password-only and stale sign-ins. Clinic app idle lock:
`--dart-define=IDLE_LOCK_MINUTES=5` (default 5 with the API, off in demo). Deploy: `docs/runbooks/deploy.md`.

`.env` needs `DATABASE_URL` (pooled), `DATABASE_LISTEN_URL` (direct, for LISTEN/NOTIFY), `AUTH_MODE=dev`, `PORT=8081`.

## Status

Phases 0–5 are built: OPD, billing, lab, pharmacy, NHIS claims, IPD, the dashboard, DHIMS2, FHIR, the patient portal and security hardening. See [`docs/roadmap.md`](docs/roadmap.md).
It is **not** production-ready. The go-live checklist is in [`docs/gaps-to-production.md`](docs/gaps-to-production.md).
