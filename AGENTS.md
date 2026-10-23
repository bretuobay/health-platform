# AGENTS.md

Nkwa Health is a hospital management system for Ghanaian hospitals. It has:
- a Go modular-monolith API (`apps/api`);
- Flutter staff and patient apps (`apps/clinic`, `apps/patient`);
- shared Dart packages: `packages/nkwa_core` (pure Dart) and `packages/nkwa_ui` (the Emerald design system);
- Postgres (Neon for dev and test).

This file summarises the references below. Keep it consistent when they change.

- `docs/README.md` is the docs index:
  - `architecture.md`: system, event map, contexts, UI, tests.
  - `decisions.md`: why, and when to revisit.
  - `roadmap.md`: what is built.
  - `gaps-to-production.md`: go-live checklist.
  - `dev-logins.md`.
- Each app and package has a README with its status and known limits.
- `.agents/skills/flutter*/SKILL.md` holds the rules for all Flutter and Dart code. Start with `flutter`: it lists the invariant, the current drift and which focused skill to load next.

## Hard rules

- **Go:** contexts talk only through outbox events (`outbox.On(...)` in `cmd/api/main.go`). Never import another context's service. Every table has `tenant_id` with RLS. Money is `int64` pesewas.
- **Flutter:**
  - Dependencies flow `nkwa_core` ← `nkwa_ui` ← `apps/*`; `nkwa_core` has no Flutter, and `nkwa_ui` has no data or plugins.
  - Views → ViewModel → repository. Repositories return `Result` and never throw.
- **Never deploy `AUTH_MODE=dev`.** Dev logins are development only.
- **`make test` must be green** before committing: Go, `flutter analyze`, and every package and app.
