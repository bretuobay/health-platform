# Gaps to a usable hospital system

Status 2026-10-23. This is an honest list of what stands between today's prototype and a system a real hospital can run on. Use it with `docs/roadmap.md`, which covers what *is* built. Tick items off here as they close.

> **Summary.** The architecture is sound and the main workflows run end to end. But no clinician has used it, no real money or SMS has gone through it, it has never been deployed, and nobody else has reviewed it. Most of the remaining work is not code: clinical sign-off, NHIA, legal work and a pilot.

## 1. Hard blockers (cannot go live without these)

- [ ] **Real identity.**
  - Staff and patients sign in with `dev:` tokens (`AUTH_MODE=dev`). Neon Auth / Better Auth is not wired, and the patient phone OTP is not real.
  - Confirm that Neon Auth emits `amr` and `auth_time`, because MFA enforcement depends on them.
- [ ] **Admin screens.** There are none. Staff accounts, roles, tariffs, the drug formulary, the lab catalogue, wards and beds, and note templates all come from seed SQL.
- [ ] **Payments.**
  - The Paystack and Hubtel adapters have never been exercised against the real services.
  - Hubtel callbacks are unsigned. Add an IP allowlist and a status check.
- [ ] **SMS.** Messages are logged, not sent. Verify against Hubtel or Arkesel with real keys.
- [ ] **NHIS.**
  - The interim CSV export must be replaced with the official NHIA claim-it format.
  - Placeholders to replace: G-DRG codes, rejection codes, and the starter drug-interaction list. Use a licensed dataset for interactions.
  - Add an eligibility check at registration.
- [ ] **Operations.**
  - Never deployed: `terraform apply` has not been done.
  - CI runs on every PR (2026-12-04): `flutter` and `infra` pass. `api` fails at Neon branch creation until the `NEON_API_KEY` secret and `NEON_PROJECT_ID` variable are set in GitHub Actions.
  - No monitoring, alerting or SLOs.
  - The backup restore has never been rehearsed.
  - The data-residency decision is still open: Neon EU or `africa-south1`.
- [ ] **Legal and compliance.**
  - Register under the Data Protection Act, 2012 (Act 843) with the Data Protection Commission, and complete a DPIA.
  - External penetration test (PRD Gate 2).
  - Check whether NHIA requires accreditation of claims software.

## 2. Clinical safety (highest risk)

- [ ] **Clinical review.** Clinicians must review the workflows, lab reference ranges, critical limits, MAR rules and the drug-interaction content.
- [ ] **Medication safety.** Add dose-range checks, weight-based paediatric dosing, coded allergies (they are free text today), and an override workflow.
- [ ] **Record integrity.**
  - Patient merge and unmerge in the MPI.
  - Correction of results after verification.
  - Note amendments that never delete the original.
- [ ] **Downtime.** Write paper procedures for when the system is down, plus back-entry after recovery.

## 3. Missing modules

- [ ] Emergency and triage
- [ ] Maternity, ANC and immunisation
- [ ] Theatre
- [ ] Radiology results and PACS
- [ ] Referrals
- [ ] Booked appointments and doctor schedules
- [ ] Finance:
  - Cashier shift close and end-of-day reconciliation
  - Deposits as a ledger entry
  - Pre-authorisation
- [ ] Private HMOs as a second payer type
- [ ] Purchase orders and pharmacy returns
- [ ] Printing: receipts, wristbands, sample barcodes and QR patient cards
- [ ] More DHIMS2 forms beyond OPD morbidity
- [ ] Birth and death registration
- [ ] Nursing care plans and fluid charts
- [ ] HL7/ASTM import from lab analysers
- [ ] HR rosters (P2)

## 4. Ghana operating conditions

- [ ] **Offline coverage is thin.**
  - Only registration and vitals queue offline. Issuing a queue token needs the network.
  - Consider an on-prem edge node per hospital that syncs to the cloud.
- [ ] **Devices and bandwidth.** Measure the Flutter web first load (several MB) and performance on low-end Android tablets and slow mobile data.
- [ ] **Hardware.** Test the printers, barcode scanners and queue TVs in use.
- [ ] **Data migration.** Bring records in from paper or legacy systems.
- [ ] **Market fit.** Public facilities are moving to the national LHIMS, so the first customers are likely private or CHAG hospitals.

## 5. Verification debt

- [ ] Tests run on demo data. Still missing:
  - Load and performance tests at 500 beds with years of data
  - E2E in real browsers and devices (headless Chromium could not run Flutter web in the dev environment)
  - Usability sessions with front-desk staff, nurses and records officers
- [ ] Human code review and an independent security review.

## Recommended path: one narrow pilot

1. **Pilot site and scope.** One private or mission hospital of 50–100 beds. Run **OPD only**: registration → queue → consult → billing → pharmacy. Wards, lab and claims come after.
2. **Before the pilot:**
   - Real identity and staff admin
   - Configuration admin for tariffs, drugs and the lab catalogue
   - Deployment with monitoring and a restore drill
   - Live, signed payment callbacks
   - Printing
   - MPI merge
   - Act 843 registration
   - Workshops with a doctor, a nurse and a records officer
3. **Parallel run.** Run alongside paper for 4–6 weeks. Measure against the PRD metrics (OPD wait, charge leakage, claim denial) from a paper baseline.

**Effort:** the remaining engineering is a few focused weeks. Clinical sign-off, NHIA, legal work and the pilot take months of calendar time.
