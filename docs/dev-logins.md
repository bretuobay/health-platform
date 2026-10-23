# Local development logins

> **Development only.** These accounts exist in `db/seed*.sql` and the demo data. The dev build checks **no
> passwords or codes**: the API runs with `AUTH_MODE=dev` and accepts `dev:<username>` tokens. Never deploy with
> `AUTH_MODE=dev`; production verifies real tokens from Neon Auth / Better Auth.

## Start everything

```sh
make api        # Go API on :8081 (Neon dev DB from .env)
make web        # clinic app on :8080 (staff)
make patient    # patient app on :8082
# or, without the API: make web-demo / make patient-demo (in-memory demo data, same usernames)
```

## Clinic app (staff): http://localhost:8080

1. **Username**: one from the table below. **Password**: anything (e.g. `dev`).
2. **Two-factor code**: any **6 digits** (e.g. `123456`). Fewer than 6 is refused.
3. **Sign out**: click your initials (top right) → **Sign out**.

Tip: the sign-in screen shows each username as a chip; tap one to fill it in.

| Username | Name | Role | Lands on | Can also use |
|---|---|---|---|---|
| `front-desk-1` | Abena Front Desk | Front desk | Front desk | Billing, Bed board, Queue board, consent at check-in |
| `doctor-1` | Dr. Kwame Mensah | Doctor | Consult | Ward round, Queue board, admit/discharge, lab verify, FHIR |
| `nurse-1` | Nurse Efua Owusu | Nurse | Ward round | Consult (vitals/notes), Bed board, MAR |
| `lab-1` | Kojo Lab Scientist | Lab | Laboratory | enter + verify results |
| `lab-2` | Esi Lab Supervisor | Lab | Laboratory | use to **verify** what `lab-1` entered (four-eyes rule) |
| `pharmacist-1` | Adjoa Pharmacist | Pharmacist | Pharmacy | dispense, stock |
| `billing-1` | Akua Billing | Billing | Dashboard | Billing, NHIS claims, Bed board |
| `admin-1` | Yaw Administrator | Admin | Dashboard | Billing, Claims, **Privacy review**, DHIMS2 export |

`doctor-1` has phone `+233244000001`, which receives critical-lab-result SMS (logged, not sent, without Hubtel keys).

### Things that need two people

- **Lab verification**: enter results as `lab-1`, sign out, verify as `lab-2`.
- **Break-the-glass review**: an emergency access by `nurse-1` or `doctor-1` is reviewed by `admin-1` (you cannot
  review your own).

### Shared-tablet idle lock

With the API, the clinic app locks after **5 minutes** idle. The first lock asks you to **set a 4–6 digit PIN**
for that user on that browser; later locks ask for it. Five wrong PINs sign you out. Disable while developing:
`cd apps/clinic && flutter run -d web-server --web-port 8080 --dart-define=API_URL=http://localhost:8081/ --dart-define=IDLE_LOCK_MINUTES=0`.

## Patient app: http://localhost:8082

Sign in with a patient's **mobile number**, then any **6 digits**. Everyone registered on that number appears as a
family profile. **Sign out**: logout icon, top right.

| Phone | Patient(s) | Good for |
|---|---|---|
| `024 412 3456` | Ama Mensah (NHIS, amoxicillin allergy, admitted) | verified critical FBC result, NHIS-covered bills, privacy log |
| `027 111 2223` | Kofi Boateng (cash) | cash bills to pay by MoMo, prescriptions |
| `026 333 4445` | Kwesi Appiah | break-the-glass access shown in "Who looked at your record" |

Register a new patient at the front desk with your own number to see a fresh profile.
Demo mode (`make patient-demo`) adds a second family member (Akosua Boateng) with a live queue number and a bill.

## Calling the API directly

```sh
H='Authorization: Bearer dev:doctor-1'
curl -H "$H" localhost:8081/v1/me

# Simulate weaker sign-ins (tests MFA enforcement and step-up):
curl -H 'Authorization: Bearer dev:doctor-1#nomfa' localhost:8081/v1/me          # 401: two-factor required
curl -H 'Authorization: Bearer dev:admin-1#stale'  localhost:8081/fhir/metadata   # 401: step-up (2nd factor > 15 min old)

# Patient portal: patient token + hospital header
curl -H 'Authorization: Bearer dev:patient:0244123456' \
     -H 'X-Nkwa-Tenant: 00000000-0000-0000-0000-0000000000a1' localhost:8081/portal/v1/profiles
```

| Thing | Value |
|---|---|
| Hospital (tenant) id | `00000000-0000-0000-0000-0000000000a1` (Asafo Hospital Group) |
| Facility id | `00000000-0000-0000-0000-0000000000a2` (Asafo Hospital, Main) |
| Second tenant (isolation tests) | `00000000-0000-0000-0000-0000000000b1`, user `other-1` |
| Payments | Sandbox: every MoMo/card payment auto-approves (no Paystack/Hubtel keys) |
| SMS | Logged to the API console and stored in `sms_messages`; nothing is sent |

## Going live

Replace `StaffSession._issueToken` (`apps/clinic/lib/app/session.dart`) and the patient app's `connect`
(`apps/patient/lib/main.dart`) with Neon Auth / Better Auth sign-in, run the API with `AUTH_MODE=jwks`,
`AUTH_JWKS_URL`, `AUTH_ISSUER` (and keep `AUTH_REQUIRE_MFA=true`), and remove `#nomfa`/`#stale` from any scripts.
