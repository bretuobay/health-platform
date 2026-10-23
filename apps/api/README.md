# apps/api: Go API

A modular monolith, deployed as one container on Cloud Run. Architecture, the event map and the contexts are described in [`docs/architecture.md`](../../docs/architecture.md).

**Status:** Phases 0–5 are built and tested against the Neon dev and test branches. It has **never been deployed**. It runs with dev auth only. Payments and SMS run in sandbox and log-only modes until keys are set. See [`docs/gaps-to-production.md`](../../docs/gaps-to-production.md).

## Run

```sh
make db-migrate db-seed   # from the repo root; .env holds DATABASE_URL etc.
make api                  # :8081, AUTH_MODE=dev → bearer tokens `dev:<username>`
curl -H 'Authorization: Bearer dev:doctor-1' localhost:8081/v1/me
```

## Layout

- `cmd/api/main.go`: wiring. Builds the context services, mounts the HTTP routes and registers the outbox consumers.
- `internal/<context>/`: one folder per context, split into `domain.go` (pure), `service.go` (use cases and ports), `postgres.go` (pgx) and `http.go` (chi).
  - Clinical: `patient`, `queue`, `encounter`, `lab`, `pharmacy`, `ipd`.
  - Money: `billing`, `claims`.
  - Patient-facing and admin: `portal`, `staff`, `consent`, `access`, `audit`.
  - Reporting and messaging: `reports`, `notify`, `fhir`.
- `internal/platform/`: shared code. `auth` (JWKS or dev verifier, MFA, step-up), `db`, `dbtest` (integration tests on the Neon test branch), `httpx`, `outbox`, `security`, `tenant` (RLS).
- `Dockerfile`: distroless image. Deploying is covered in [`docs/runbooks/deploy.md`](../../docs/runbooks/deploy.md).

## Configuration

| Env | Purpose |
|---|---|
| `DATABASE_URL`, `DATABASE_LISTEN_URL` | Pooled connection; direct connection (for LISTEN/NOTIFY, used by SSE) |
| `AUTH_MODE` (`dev` or `jwks`), `AUTH_JWKS_URL`, `AUTH_ISSUER`, `AUTH_AUDIENCE`, `AUTH_REQUIRE_MFA` | Identity. **Never deploy with `dev`.** |
| `PAYSTACK_SECRET_KEY`, `HUBTEL_*`, `PAYMENTS_PROVIDER` | Payments. Without keys, payments are sandboxed and auto-approve. |
| `HUBTEL_SMS_CLIENT_ID`/`SECRET`, `SMS_SENDER_ID` | SMS. Without keys, messages are logged and stored in `sms_messages`. |
| `CORS_ORIGIN`, `PORT`, `FHIR_BASE_URL` | HTTP |

## Test

`go vet ./... && go test ./...`. The DB tests need `TEST_DATABASE_URL`; they include the RLS leak, outbox and concurrency tests.

## Known limits

- No admin API for tariffs, catalogues, wards or staff; seed SQL only.
- Hubtel callbacks are unsigned.
- NHIS claim export is an interim CSV.
- Lab analyser (HL7/ASTM) import is not built.
