---
name: flutter-offline-sync
description: Offline-first rules for the clinic app. Covers the OfflineOutbox (append-only writes, client UUIDv7 IDs, replay, park-on-reject), which writes may go offline, idempotency with the Go API, sync triggers, sync status UI (OfflineBanner, needs-attention sheet), shared-device and session rules, and the path to offline reads. Use whenever code writes data that must survive a network drop, touches OfflineOutbox or KeyValueStore, shows sync state, or proposes making another workflow work offline. Use it even for small changes: sync bugs silently lose clinical data.
---

# Offline and sync

## Goal

The front desk and wards keep working through network drops and power cuts. Nothing a clinician records is lost, duplicated or silently overwritten when the device reconnects.

## Inspect first

- `packages/nkwa_core/lib/src/offline.dart` (`OfflineOutbox`, `PendingWrite`, `KeyValueStore`).
- Which repositories accept an outbox: `HttpPatientRepository(api, outbox:)` and `HttpEncounterRepository(api, outbox:)` in `apps/clinic/lib/main.dart`.
- `_SyncStatus` in `apps/clinic/lib/app/shell.dart`; `docs/decisions.md` #8; `docs/gaps-to-production.md` §4.

## Invariants

1. **Only append-only, idempotent writes go offline.** Today that is new patient and vitals; nursing notes and MAR entries are the next candidates. Edits, deletes, payments, dispensing, verification and anything with a state transition need the network. These avoid merge logic for clinical data.
2. **Client-generated IDs (UUIDv7)** for every offline write. A retry reuses the same ID, and the API treats a repeated ID as a duplicate, not a new record.
3. **Saved means saved locally, and the UI says so.** "Saved offline: syncing" (`StatusPill` warning), never "saved" for something the server hasn't accepted.
4. **Never drop unsynced work.**
   - A server rejection parks the write as `needsAttention`, shown in the sync sheet with its reason.
   - Only the user's explicit Dismiss removes it.
   - Sign-out, an app restart and a 401 keep the outbox.
5. **Durable state lives in `KeyValueStore`,** never only in memory or a timer. The process can die between any two lines.
6. **Sessions on shared devices.**
   - The outbox replays with the *current* session's token, and the API audits and authorises it as that user.
   - Never replay one user's queued write under another user without a decision entry. Today the outbox is device-wide: a known gap to close before pilots on shared tablets.

## Defaults

- **Triggers:** a periodic flush every 15 s while someone is signed in, plus a manual "Retry now" in the sync sheet. Add flush-on-connectivity-regained when a connectivity adapter exists.
- **Status UI:**
  - `OfflineBanner` with the pending count.
  - A danger banner when anything needs attention.
  - Never a blocking "No internet" screen for screens that can work offline.
- **Ordering:** replay in creation order. A write that depends on an earlier one (vitals for an offline-registered patient) must carry the dependency, or wait until that write succeeds.
- **Observability:** log the write ID, type and state changes, never the payload.

## Decide and flag

- **Making another workflow offline**, such as queue-token issuing. Needs a server-side design (token numbering without coordination), plus a decision entry.
- **Offline reads:** a local database (drift with SQLCipher) as the read source, which means the clinic app moves from network-first to store-first reads. A large change. Compare it with the alternative in `gaps-to-production.md` §4: an on-prem edge node.
- **A per-user outbox partition** on shared devices.
- **Retention or pruning** of parked writes.

## Verify

Write a test for each scenario your change affects, using a `MemoryStore` and a fake API:

- A write while offline is queued, survives a "restart" (a new outbox over the same store) and is sent on reconnect.
- A transient failure retries with the same ID; a duplicate on the server is treated as success.
- A permanent rejection is parked with its reason, and later writes still flush.
- Sign-out with pending writes loses nothing.
- The UI shows a pending count and never claims "saved" for a queued write.
