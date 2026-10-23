# Nkwa Health

Hospital management for Ghanaian hospitals (50–500 beds). A Baobab product.
Go modular monolith + Flutter (desktop / tablet / mobile / web) + Postgres (Neon) on GCP.

Read first: [`docs/architecture.md`](docs/architecture.md): scope, bounded contexts, critique.

| Path | What |
|---|---|
| `apps/api` | Go API: `internal/<context>/{domain,service,postgres,http}.go` |
| `apps/clinic` | Flutter staff app: MVVM (`*_view_model.dart` + `*_view.dart`) |
| `packages/nkwa_core` | Pure-Dart models, API client, repositories, validators |
| `packages/nkwa_ui` | Flutter port of `@baobab-web/ui` (ecommerce-platform): same tokens, shell, components |
| `db/migrations` | SQL schema with RLS tenant isolation and append-only audit |

## Run

```sh
make web-demo                 # Flutter app with demo data, no backend → http://localhost:8080

# Real stack (Neon dev DB; connection strings live in the gitignored .env)
make db-migrate db-seed       # first time only
make api                      # terminal 1: Go API on :8081
make web                      # terminal 2: app on :8080, signed in as front desk
AS=doctor-1 make web          # …or as another role: front-desk-1, doctor-1, nurse-1, billing-1, admin-1
make test
```

Payments use an auto-approving sandbox unless `PAYSTACK_SECRET_KEY` is set (webhook: `POST /webhooks/paystack`).

`.env` needs `DATABASE_URL` (pooled), `DATABASE_LISTEN_URL` (direct, for LISTEN/NOTIFY), `AUTH_MODE=dev`, `PORT=8081`.

## Next

Full phase plan: [`docs/roadmap.md`](docs/roadmap.md).

1. Offline outbox (append-only writes, UUIDv7) for registration and bedside charting
2. `encounter` context: notes, vitals, ICD-10, orders → outbox event → `billing` auto-charge
3. Billing: NHIS G-DRG tariffs + claim-it export; Paystack MoMo/card behind the payments port
4. Terraform for Cloud Run + Pub/Sub; decide data residency (Neon EU vs Cloud SQL `africa-south1`)
