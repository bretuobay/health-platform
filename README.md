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
cd apps/clinic && flutter run -d chrome            # demo data, no backend
psql "$DATABASE_URL" -f db/migrations/0001_init.up.sql
cd apps/api && AUTH_MODE=dev DATABASE_URL=... go run ./cmd/api
flutter run -d chrome --dart-define=API_URL=http://localhost:8080/ --dart-define=DEV_TOKEN=dev:<idp_subject>
```

## Next

Full phase plan: [`docs/roadmap.md`](docs/roadmap.md).

1. Offline outbox (append-only writes, UUIDv7) for registration and bedside charting
2. `encounter` context: notes, vitals, ICD-10, orders → outbox event → `billing` auto-charge
3. Billing: NHIS G-DRG tariffs + claim-it export; Paystack MoMo/card behind the payments port
4. Terraform for Cloud Run + Pub/Sub; decide data residency (Neon EU vs Cloud SQL `africa-south1`)
