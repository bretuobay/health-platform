# apps/patient: patient app (Flutter)

A mobile-first app for patients and their families: live queue position, verified results, medicines, bills paid by MoMo, and privacy settings.

**Status:** built and working against the portal API (`/portal/v1`) or demo data. Phone OTP is **fake**: any 6 digits work, and the app sends a `dev:patient:<phone>` token. It has not been tested with patients yet.

## Run

```sh
make patient        # :8082 against the local API (make api first)
make patient-demo   # :8082, demo data (includes a child with a live token and a bill)
```

To sign in, use `024 412 3456` (Ama), `027 111 2223` (Kofi) or `026 333 4445` (Kwesi), then any 6 digits. Details are in [`docs/dev-logins.md`](../../docs/dev-logins.md).

## What's in it

- **Family profiles:** everyone registered on the same phone. Switch between them from the app bar.
- **Tabs:** Queue (live polling, a "your turn" state), Results (verified only, with abnormal flags), Medicines, and Bills (pay with MoMo).
- **Privacy:** SMS and record-sharing consent, and "Who looked at your record" (the access log, including emergency access).
- **Appearance:** match device, light or dark (stored with `shared_preferences`).

`lib/features/` holds the views and view models. `lib/data/demo_portal.dart` provides the demo data. API config: `--dart-define=API_URL=…`, `TENANT=<uuid>` and `HOSPITAL=…`.

## Test

```sh
flutter test   # sign-in, queue polling, MoMo payment, tabs, a11y guidelines, light/dark, phone/tablet
NKWA_SCREENSHOTS=1 flutter test test/screenshots_test.dart --update-goldens
```

## Known limits

- No real OTP.
- No appointment booking (doctor schedules don't exist yet).
- No push notifications; patients get SMS only.
- No offline cache.
