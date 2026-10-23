# Nkwa Health — Architecture (v0)

> *Nkwa* (Twi): life. A Baobab product. Hospital management for Ghanaian hospitals, 50–500 beds.

## 1. Scope & assumptions

- **Market v1 = Ghana.** Answers PRD open question #1. Compliance: Data Protection Act 2012 (Act 843, DPC registration), NHIA claims rules, GRA e-VAT invoicing, MoH/GHS DHIMS2 reporting.
- **Identity anchors:** Ghana Card PIN (`GHA-XXXXXXXXX-X`) as the national identifier, NHIS membership number as the insurance identifier, phone in E.164 (`+233…`) as the contact key. This matches the rest of the Baobab ecosystem, which keys people on phone numbers.
- **Payments:** cash, MoMo (MTN, Telecel, AT) and card through Paystack. Hubtel sits behind the same port as a swappable adapter, the same provider-factory pattern used in `@eco/billing`.
- **Insurance:** NHIS first (G-DRG tariffs, claim-it e-claims), private HMOs (Acacia, Apex, Glico…) as a second payer type.
- **Connectivity is unreliable.** Offline-first is a core design rule: registration, queueing and bedside charting must keep working through an ECG outage.
- **Cloud-only v1** on GCP. On-prem is out of scope (PRD open question #2).

## 2. Architecture

```
apps/
  api/            Go modular monolith (Cloud Run)   → cmd/api, internal/<context>/
  clinic/         Flutter: staff app (desktop/tablet/mobile; one app, role-based shells)
  patient/        Flutter: patient app (P1; shares packages)
packages/
  nkwa_ui/        Flutter port of @baobab-web/ui (ecommerce-platform/packages/ui): tokens, shell, Badge, BrandLogo
  nkwa_core/      Flutter domain models + API client + offline outbox (pure Dart)
db/migrations/    SQL migrations: one source of truth for the schema
infra/            Terraform (Cloud Run, Pub/Sub, Secret Manager, Artifact Registry)
```

**Go API: modular monolith, DDD bounded contexts.** Each context lives under `internal/<context>/`:

| Layer | File | Rule |
|---|---|---|
| domain | `domain.go` | Pure Go types and invariants. No I/O, no imports from other contexts. |
| application | `service.go` | Use cases. Depends on ports (interfaces) and owns transactions + audit. |
| infrastructure | `postgres.go` | pgx repositories that implement the ports. |
| transport | `http.go` | chi handlers mapping DTOs to use cases. |

Contexts: `patient` (MPI), `queue` (appointments + tokens), `encounter` (OPD/IPD/EMR), `lab`, `pharmacy`, `billing` (charges → bill → payment → claim), `bed` (ADT), `audit`. They share `internal/platform` (tenant, auth, db, httpx, clock, ids).

- **Cross-context communication** goes through domain events written to an outbox table in the same transaction. Each consumer is a named subscription (`outbox.On(type, name, handler)`) with its own delivery record, so every consumer gets every event exactly once regardless of which instance relays it. Relayed in-process today, Pub/Sub later. Example: `encounter.OrderPlaced` → `billing` creates a Charge. This is how the PRD's "auto-charge capture" works: billing never has to remember to bill.
- **Multi-tenancy:** a `tenant_id` column on every row plus Postgres RLS (`SET LOCAL app.tenant_id`), so a missed `WHERE` cannot leak data across tenants. `facility_id` covers multi-site groups.
- **Auth:** Neon Auth (Better Auth under the hood) issues the JWT now; self-hosted Better Auth later (decided 2026-10-23). The Go API only verifies it against JWKS. Auth sits behind an `auth.Verifier` port, so moving to the ecosystem's `apps/accounts` (EdDSA + JWKS) later is a config change. Roles and permissions belong to Nkwa (`staff_roles`), not to the identity provider.
- **Audit:** an append-only `audit_events` table (with the UPDATE/DELETE privilege revoked) records every read, write, print and export of patient data, written in the same transaction as the use case. Break-the-glass access is an audit event with a mandatory `reason` and goes to a review queue.
- **Realtime** (queue display, bed board): Server-Sent Events from Cloud Run, fed by Postgres `LISTEN/NOTIFY`. No extra infrastructure in v1.
- **Interop seam:** `internal/fhir` maps domain models to FHIR R4 resources (Patient, Encounter, Observation). HL7 v2 for analyzers runs as a separate Cloud Run job later.
- **Flutter MVVM:** View (widget) → ViewModel (`ChangeNotifier`, no Flutter imports beyond foundation) → Repository (in `nkwa_core`) → ApiClient / local outbox. No state-management framework, the same thinking as `mvvm-core`.

## 3. Critical review

- **Decided 2026-10-23:** Neon for dev/test, self-hosted Postgres for production. **Data residency is the real blocker, not tech.** Neon has no African region; the closest are EU regions (Frankfurt). Act 843 allows cross-border transfer with safeguards, but public hospitals and NHIA may push back. *Mitigation:* the DB sits behind the `platform/db` seam with plain pgx and no Neon-specific features, so a tenant can move to Cloud SQL in `africa-south1` (Johannesburg) without code changes. Decide before the first public-hospital pilot.
- **Modular monolith vs microservices:** for a solo or small team, a monolith is correct. The risk is contexts reaching into each other's tables. *Enforce:* a Go `internal/` import lint (`go-arch-lint`) plus per-context table prefixes.
- **Offline-first adds real cost.** Conflict resolution for clinical data is hard. v1 limits offline writes to *append-only* records (new patient, vitals, nursing notes, MAR entries) with client-generated UUIDv7 IDs. Edits need a network connection, which avoids merge logic.
- **Better Auth vs Neon Auth:** Better Auth needs a TS runtime, so with a Go backend it would be a second service. Neon Auth is managed Better Auth and costs no extra service. Phone OTP is the gap: if Neon Auth's phone support is weak, use `apps/accounts` from the ecosystem.
- **Alternative structure:** "thin core + vertical feature slices" (each module a full stack from Flutter screen to SQL) ships faster but loses the shared Encounter hub, which the PRD makes central. Rejected.

## 4. Vertical slice (this commit)

OPD journey, steps 1–2: **find-or-register a patient in under 3 minutes**, with duplicate detection on Ghana Card, NHIS number, phone and fuzzy name+DOB → **issue a queue token** → **live queue board**. All patient reads and writes are audited, every query is tenant-scoped, and the Flutter clinic app has the Baobab theme.
