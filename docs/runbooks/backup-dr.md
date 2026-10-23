# Backup & disaster recovery

PRD targets: **RPO ≤ 15 min, RTO ≤ 4 h, availability 99.9 %.**

## Pilot (Neon)
- Neon keeps a WAL-based history (project setting `history_retention_seconds`, 1 day on the dev project — raise to
  **7 days** for the pilot). Point-in-time restore = create a branch at a timestamp → RPO ≈ seconds.
- Nightly logical dump to a GCS bucket in `africa-south1` (bucket lock 35 days) for independence from Neon:
  `pg_dump --format=custom "$DATABASE_LISTEN_URL" | gsutil cp - gs://nkwa-backups/$(date +%F).dump`
  (Cloud Run Job + Cloud Scheduler 01:00 Accra).

## Production (self-hosted Postgres, decided)
- Primary + synchronous standby in `africa-south1`, **pgBackRest** (or WAL-G) archiving WAL to GCS every 60 s
  (`archive_timeout = 60`) → RPO ≤ 1 min, comfortably inside 15 min.
- Full backup weekly, differential daily; retention 35 days; encrypted (AES-256) at rest.

## Restore drill (quarterly, timed — must finish ≤ 4 h)
1. Declare incident; freeze writes (scale Cloud Run to 0 or set maintenance flag).
2. Restore to a new instance/branch at the target time; run `db/migrate.sh` (no-op if current).
3. Verify: row counts vs. last dump, latest `audit_events.at`, `outbox_deliveries` pending count.
4. Point `DATABASE_URL`/`DATABASE_LISTEN_URL` secrets at the restored DB; deploy a new revision.
5. Smoke: `/healthz`, sign-in, open a patient, issue a token, post a payment in sandbox.
6. Record actual RPO/RTO in the drill log.

## Offline continuity
Ward tablets queue registrations and vitals locally (offline outbox) and sync on reconnect, so a short outage does
not stop registration or bedside charting (PRD offline requirement).
