# Nkwa Health: Roadmap

Status 2026-10-23. What stands between this and a live hospital: [`gaps-to-production.md`](gaps-to-production.md). Maps the PRD's P0/P1/P2 modules to build phases. **Phases 0–5 are built**; each phase's status note lists what it deliberately left out.

## Where we are (Phase 0: foundation) ✅

| PRD item | State |
|---|---|
| Patient registration & MPI (P0) | Search, register, Ghana Card / NHIS / phone dedupe, MRN numbering. **Missing:** QR card printing, insurance details, consents, allergies |
| Appointments & queue (P0) | Walk-in tokens, priority lanes, live board (SSE), clinician worklist. **Missing:** doctor schedules, booked appointments, SMS |
| Cross-cutting | RLS multi-tenancy, audit of reads/writes, JWKS auth port, Baobab UI, demo mode |
| Infra | None: no seed script, no CI, no deploy |

## Phase 1: "Doctor can see a patient end to end" (OPD journey 1, steps 3–4)

**Status 2026-10-23: exit criteria met** on the Neon dev DB (walk-in → token → vitals/note/ICD-10/orders → auto-charges with NHIS/cash split → allergy block → MoMo sandbox payment → zero balance).
Done: 1 (seed, Makefile, CI, DB integration tests), 2, 3, 4, 5 (consult + billing screens), plus:
close-consultation (diagnosis required, token auto-done via `encounter.closed`), patient SMS (token issued with
position/ETA, "your turn, Room N", payment receipt) via a `notify` context with an SMS log, Hubtel payments + SMS
adapters behind the same ports, and the Flutter offline outbox (registration + vitals, device UUIDv7, survives
restarts, parks server rejections for review).
**Needs your credentials to verify live:** Paystack test keys, Hubtel payment + SMS keys. Adapters follow the
documented APIs but have not been exercised against the real services.
**Known limits:** issuing a queue token still needs the network; Hubtel callbacks are unsigned (IP-allowlist + status check TODO).

Goal: the PRD's outpatient journey works with no paper and no re-keying, from token to a paid bill. This proves the most important cross-context seam: **order placed → charge created**.

### Scope
1. **Dev foundation** (do first, it unblocks everything)
   - `db/seed.sql`: one tenant, two facilities, a staff user per role, `role_permissions`. `make dev` runs Postgres (docker) + migrate + seed + API + Flutter.
   - Migration runner (`golang-migrate`) and CI (GitHub Actions: `go test`, `flutter analyze/test`, migrations against a Neon branch per PR).
   - API integration tests on a real Postgres (testcontainers), including an **RLS leak test**: tenant A must never read tenant B.
2. **`encounter` context (OPD/EMR)**
   - Encounter opens when a token is called (`queue.TokenCalled` → `encounter.Open`).
   - Vitals (BP, temp, pulse, SpO₂, weight; flags out-of-range values), clinical notes using **SOAP templates** configurable per hospital, ICD-10 diagnosis search (WHO ICD-10 seeded table, trigram search).
   - History timeline: previous encounters, diagnoses and vitals for this patient.
3. **Orders**
   - Lab and imaging orders (catalogue per hospital) and e-prescriptions (drug catalogue, dose/frequency/duration).
   - Allergy check on prescribe (blocks, with an override reason). Drug-interaction checks wait for Phase 2 pharmacy.
4. **`billing` context v1**
   - The **outbox pattern** lands here: `encounter.OrderPlaced` → outbox row in the same transaction → relay → `billing.CaptureCharge`. A unit test proves no order can exist without its charge.
   - Tariffs per hospital (cash vs NHIS price), patient bill per encounter, cash payments, receipts.
   - Paystack MoMo/card behind a `payments.Provider` port (Hubtel adapter later, same pattern as `@eco/billing`).
5. **Flutter**
   - Consult screen for **tablets**: patient banner (age, allergies, NHIS status), vitals, note, diagnosis, orders, all on one screen in ≤ 3 taps per action.
   - Billing desk screen: open bills, take a payment, print a receipt.
   - **Offline outbox v1:** registration and vitals queue locally (UUIDv7 IDs) and sync when back online. Uses the existing `OfflineBanner`.

### Architecture decisions for Phase 1
- **The event bus starts in-process.** The outbox relay is a goroutine polling `outbox_events` (`FOR UPDATE SKIP LOCKED`). Pub/Sub comes later, once a second service exists. Contexts still only talk through events, so moving to Pub/Sub later is a change to the relay only.
- **Clinical data model is FHIR-shaped but not FHIR-stored.** Observations carry a LOINC code and orders carry a status lifecycle close to FHIR `ServiceRequest`, so the Phase 4 FHIR API is just a mapping layer.
- **Templates are data, not code:** JSON schema rows per hospital, rendered by one generic Flutter form renderer. This is the PRD's "configurable templates without code changes".
- **Money is integer pesewas** (`int64`) with an ISO currency code. No floats, anywhere.

### Critique / risks
- **Scope creep in the EMR** is the biggest risk. Notes, vitals and orders are enough; specialty templates, voice dictation and problem lists are Phase 3.
- **Billing before claims**: NHIS claims (Phase 2) need diagnosis + G-DRG codes on the encounter. Store ICD-10 now and add the G-DRG mapping column now, even though it stays empty, so claims don't need a migration later.
- **Alternative considered:** building billing as charge capture only, with no payments in Phase 1. Rejected, because the PRD's revenue-leakage metric needs "pays once" working early, and MoMo is how Ghanaians pay.

### Exit criteria (demo-able)
Walk-in → token → doctor calls → vitals + note + diagnosis + lab order + prescription → bill shows consultation + lab + drugs automatically → patient pays by MoMo (Paystack test mode) → receipt. Everything appears in the patient's timeline and the audit log.

## Phase 2: Lab, pharmacy, NHIS (finishes the outpatient P0 modules)

**Status 2026-10-23: built and verified on Neon** (API + Flutter screens + demo mode). Lab: accession on
collection, ranges/critical limits, critical SMS to the ordering clinician, four-eyes verification, results on the
consult, results-ready SMS. Pharmacy: FEFO dispensing (expired stock never issued), stock alerts, goods receipt,
bill balance shown at the window. Prescribing: drug-interaction check (starter list). Claims: auto-created on NHIS
close, pre-submission validation, monthly CSV export, outcome + reason codes. Role-aware navigation via `GET /v1/me`.
**Placeholders to replace before go-live:** NHIA claim-it export format (CSV adapter now), official G-DRG tariff
codes (several lab items intentionally uncoded to exercise validation), licensed drug-interaction dataset, NHIA
rejection code list (local R01–R99), lab reference ranges reviewed by the lab lead.
**Not done:** analyser HL7/ASTM import, purchase orders, pharmacy returns, NHIS eligibility check at registration.
- **LIS:** order worklist, sample barcodes (print + scan), result entry with reference ranges, critical-value alerts (push + SMS to the ordering doctor), doctor sign-off. Analyzer HL7/ASTM import as a separate Cloud Run job for the top 2 analyzers.
- **Pharmacy & inventory:** dispense against e-prescriptions, batch/expiry (FEFO), stock levels, reorder alerts, purchase orders, drug-interaction checks (open dataset, e.g. DDInter), returns.
- **NHIS claims:** eligibility check at registration, G-DRG mapping, monthly claim batch export in the NHIA claim-it format, a denial worklist with reason codes. Private HMOs as a second payer type.
- **SMS** (Hubtel / Arkesel via the `@eco/sms` pattern): token issued, almost your turn, results ready.

## Phase 3: Inpatient (IPD, P0)

**Status 2026-10-23: built and verified on Neon** (API + Flutter + demo). Live bed board (SSE) with guarded bed
states; admit from consult (row-locked beds, one active admission per bed/patient); transfers; nightly
accommodation charges (idempotent accrual → billing); MAR at fixed ward rounds with give/hold/refuse, overdue and
too-early guards; discharge with drafted summary, checklist (diagnosis, signed summary, take-home meds, bill) and
minutes-to-discharge (PRD ≤ 90). **Architecture change:** the outbox now tracks delivery per named consumer
(`outbox_deliveries`), so no relay, old build or narrower worker can swallow an event for a consumer it lacks.
**Not done:** NHIS pre-authorisation, deposits as a distinct ledger entry (today: a normal payment), nursing
care plans/fluid charts, theatre.
- ADT: admission from OPD/ER, transfer, discharge; a **live bed board** by ward and class, with bed status flowing occupied → cleaning → available in real time.
- Deposits and pre-authorization at admission; daily accruals (room, nursing, consumables).
- Nursing on tablets: vitals rounds, **medication administration record** (scheduled doses, missed-dose alerts), nursing notes, handover. Offline-first, append-only writes.
- Discharge workflow targeting ≤ 90 min: summary, final bill, pharmacy returns, all tracked on a discharge checklist.

## Phase 4: Visibility & patients (P1)

**Status 2026-10-23: built and verified on Neon.** Management dashboard (PRD success metrics as met/missed tiles,
operations, revenue, 3 trend charts with table view; palette validated for CVD/contrast in light + dark), DHIMS2
OPD morbidity export (GHS age bands × sex), FHIR R4 read API (Patient/Encounter/Condition/Observation/
MedicationRequest, audited), patient app (`apps/patient`: phone sign-in, family profiles on a shared phone, live
queue, verified results, medicines, bills + MoMo). **Not done:** real phone OTP (dev token until Neon Auth/Better
Auth phone OTP is wired), appointment booking (needs doctor schedules), scheduled report e-mails, FHIR write/
SMART-on-FHIR auth, read replica for reporting.
- Admin dashboards: occupancy, OPD wait times (straight from queue timestamps, i.e. the PRD's headline metric), revenue, leakage (orders without charges should be 0 by design), claim denial rate. Scheduled CSV/PDF reports, DHIMS2 monthly exports.
- **Patient app** (`apps/patient`, Flutter, reusing `nkwa_core`/`nkwa_ui`): booking, live token tracking, results and prescriptions, MoMo bill payment, family profiles. Phone OTP via eco `apps/accounts`.
- FHIR R4 read API (Patient, Encounter, Observation, MedicationRequest).

## Phase 5: Hardening & GA

**Status 2026-10-23: built and verified on Neon.** Staff MFA enforced from the token's `amr` claim + 15-minute
step-up for exports/FHIR/break-the-glass; need-to-know on clinical records with break-the-glass (reason, 12 h,
audited) and a privacy-officer review queue; consent per purpose (SMS, record sharing) honoured by SMS and FHIR;
patients see who viewed their record; security headers + rate limiting; shared-tablet idle lock (hashed PIN);
govulncheck clean (Go 1.26.10); distroless image + Terraform for Cloud Run in africa-south1 (`terraform
validate` passes); STRIDE threat model, backup/DR and deploy runbooks in `docs/`.
**Needs you / outside this repo:** confirm Neon Auth emits `amr` + `auth_time` (else move to self-hosted
Better Auth with the two-factor + passkey plugins); `terraform apply` in your GCP project; external penetration
test (PRD Gate 2); Cloud Armor; real phone OTP for the patient app; audit export to write-once storage.
- Terraform: Cloud Run, Pub/Sub, Secret Manager, Cloud Armor; uptime SLOs; RPO 15 min (Neon PITR) / RTO 4 h runbook.
- Break-the-glass flow + audit review queue, consent capture/withdrawal, session timeout on shared terminals, MFA for staff.
- External penetration test (PRD Gate 2). Data-residency decision executed (Neon EU vs Cloud SQL `africa-south1`).
- P2: HR rosters, leave, credential-expiry alerts.

## Decisions (confirmed 2026-10-23)
1. **Database:** Neon for dev and testing (a branch per PR in CI). **Self-hosted Postgres for production later.** The rule that follows: no Neon-only features in app code (plain pgx, standard extensions only: `pg_trgm`, `pgcrypto`). Local dev uses Postgres in Docker, so the self-hosted path gets exercised every day.
2. **Payments:** Paystack first, Hubtel second, both behind one `payments.Provider` port.
3. **Staff identity:** Neon Auth (managed Better Auth) now; **self-hosted Better Auth later.** Both issue JWTs verifiable via JWKS, so the switch is `AUTH_JWKS_URL` / `AUTH_ISSUER` config only. Staff roles stay in Nkwa's database, never in the IdP.
