# apps/clinic: staff app (Flutter)

One app for every staff role, on desktop, tablet, phone and web. What each role sees comes from `GET /v1/me` permissions.

**Status:** all P0 workflows are built and run against the API or in-memory demo data. The app has an Emerald UI, light and dark, and is tested for accessibility. Sign-in is **dev-only**: `StaffSession._issueToken` mints `dev:<user>` tokens. It has not been used by hospital staff yet.

## Run

```sh
make web        # :8080 against the local API (make api first)
make web-demo   # :8080, no backend, demo data
```

Logins: any seeded user (`front-desk-1`, `doctor-1`, `nurse-1`, `lab-1`/`lab-2`, `pharmacist-1`, `billing-1`, `admin-1`), any password, any 6-digit code. Details are in [`docs/dev-logins.md`](../../docs/dev-logins.md).

## What's in it

| Screen (`lib/features/`) | Roles | Does |
|---|---|---|
| `front_desk` | front desk | Search with dedupe, register (offline-capable), check in, issue a queue token |
| `queue` | front desk, doctor | Waiting-hall board (live via SSE), called-number highlight |
| `consult` | doctor, nurse | Worklist, vitals, SOAP note, ICD-10, orders and prescriptions (allergy and interaction checks), admit, close |
| `ward`, `beds` | nurse, doctor | Ward round, MAR (give, hold, refuse), discharge checklist, live bed board |
| `lab` | lab | Accession, results, critical alerts, four-eyes verify |
| `pharmacy` | pharmacist | FEFO dispense, stock and expiry, goods receipt |
| `billing`, `claims` | billing, admin | Bills, MoMo payment, NHIS claim validation and export |
| `dashboard` | billing, admin | PRD targets, operations, revenue, trends, DHIMS2 export |
| `privacy` | admin | Break-the-glass review queue |

Cross-cutting pieces live in `lib/app/`:
- Shell: grouped sidebar, account menu with the appearance switcher, role landing page (`homeFor`).
- Sign-in with MFA.
- Shared-tablet idle lock with a PIN.
- `AppScope`, which injects the repositories.

`lib/data/` holds the demo repositories and `PrefsStore` (device storage for the offline outbox, idle lock and theme).

**Pattern:** View → ViewModel (`ChangeNotifier`) → repository from `nkwa_core`. No state-management framework.

## Test

```sh
flutter test                                                        # flows + a11y (contrast, 44px targets, labels), light/dark, desk/phone
NKWA_SCREENSHOTS=1 flutter test test/screenshots_test.dart --update-goldens   # PNGs → test/screenshots/ (gitignored)
```

## Known limits

- Only registration and vitals work offline; issuing a token needs the network.
- No admin or configuration screens.
- No printing (receipts, wristbands, barcodes).
- Not tested in real browsers or on low-end tablets.
