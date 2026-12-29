# CLAUDE.md — catl-order-tracker (CRLE robot fleet)

Operating rulebook for the edge-function fleet behind the CRLE Supabase project
(`dubzwbfqlwhkpmpuejsy`). Keep it LEAN: rules and structural facts only. Deeper
history lives in `project-memory.md` / `CATL-PROJECT-MEMORY.md`.

## Before you build (CRLE-SKILLS-1 CS3, 2 Dec 2026; the skills are in `.claude/skills/`)

- Read Chandy's business rulings first: catl-hub `docs/knowledge/` (start at its README; on GitHub at CATL-Resources/catl-hub, branch master), above all `RULINGS-PRODUCT-AND-PRICING.md`, `RULINGS-HUB-AND-WORKFLOW.md` and `QUICKBOOKS.md`. Where a skill here and a ruling disagree, the newer ruling wins. `AGENTS.md` carries the same pointer for other AI tools; CI checks both still point there.
- `vibe-security` before any robot, door, secret, upload or row-security change; every robot calls ONE door from `supabase/functions/_shared/doors.ts` first (see "Robot doors" below).
- `crle-money-path` before anything touching estimates, orders, bills, invoices, QuickBooks or anything sent to a customer; `crle-pricing-and-freight` before anything that stores or sends a price; `crle-catalog` before anything about products.
- `supabase` and `supabase-postgres-best-practices` before any migration, database function, cron job or edge function; data writes are rollback, guarded write, read-back.
- Every change is a PR labeled `automerge` that merges itself on green (HER 1 Dec 2026 18:03 MT); a robot change goes live on that merge.
- `verification-before-completion` before calling a piece done. The CRLE build list for all three repos is catl-hub `docs/handoff/QUEUE-OPEN.md`.

## Engineering standards (every session, every PR)

Full rules, and the definition of done: @docs/ENGINEERING-STANDARDS.md

Commands for this repo. All of these run automatically in GitHub Actions on every
PR and every push to the default branch (`.github/workflows/ci.yml`); a red check blocks the merge.

| Gate | Command | Note |
|---|---|---|
| Typecheck | `npm run typecheck` | `tsc -p tsconfig.app.json --noEmit` (never bare `tsc --noEmit`: the root tsconfig is references-only and checks zero files). Turning it on (2026-09-02) found 4 real type errors: `OverviewTab.tsx` passes `customer_id` where the type forbids it, and `Memos.tsx` reads `.notes` three times on a `Memo` type that has no `notes` field. Ratchet: CI fails only if the count rises above `.typecheck-baseline` (4). Fix them first when touching those screens. Google Maps types are referenced from `src/types/google-maps.d.ts`; do not delete it |
| Lint | `npm run lint` | Ratchet: CI fails only if the error count rises above `.lint-baseline` (668 pre-existing, almost all `no-explicit-any`). Lower that number whenever you clean some up |
| Tests | `npm test` | vitest, jsdom. Only the scaffold placeholder test exists; the 55 edge functions have no tests |
| Build | `npm run build` | `vite build` |
| Robot doors | `node scripts/check-robot-doors.mjs` | SEC-0 S4: every `supabase/functions/<name>/index.ts` imports `../_shared/doors.ts` and calls `requireStaff(`, `requireCronSecret(` or `publicDoor(` (comments do not count; `_` folders skipped). No baseline: one robot without a door is red. Same file in catl-hub; keep them identical |

Non-negotiables:

- Fresh container: `npm ci` before anything else.
- Never merge a PR with a red check. Never push straight to the default branch.
- The PR body uses the four headings in `.github/pull_request_template.md`. CI fails the PR without them.
- A new check is proven by planting a bug and watching it go red before it is trusted.
- Every Supabase call checks `error` before touching `data`. A `catch` that swallows has a comment saying why.
- Merging to main with a change under `supabase/functions/` deploys that function to PRODUCTION immediately (`.github/workflows/deploy-edge-functions.yml`). The PR gates are the only thing between a typo and the live robots.
- Automatic merge (CS0, 2026-12-01, Chandy: "just merges everything"): label `automerge` on a PR = CI's `automerge` job squash-merges it once gates, lint and PR summary are all green, then starts `deploy-edge-functions.yml` by hand-off (`workflow_dispatch` with the merged sha), because merges made by GitHub's own token never fire the push trigger. Label `hold` stops it; removing `hold` re-runs and merges. Claude labels every PR it opens `automerge`. Open PRs with `gh api repos/.../pulls` (GraphQL is blocked in Claude sessions), then add the label with `gh api repos/.../issues/<n>/labels -f 'labels[]=automerge'`.
- This repo is being made PRIVATE (Chandy's call 2026-09-02). Still PUBLIC on 2026-12-01: Claude's GitHub access cannot change repo settings, so the switch is Chandy's click (catl-hub `docs/handoff/BLOCKED.md`, SEC-0 S1). Never commit a service-role key, a QuickBooks secret, or a customer's data.
- Secret scan (SEC-0 S1, 2026-12-01, all 596 commits, every branch): the only keys ever committed are the Supabase anonymous key (`.env`, `src/integrations/supabase/client.ts`, migration `20261122010000_qb_refresh_daily_cron.sql`; public by design) and one Google Maps browser key hard-coded in `src/components/EquipmentMap.tsx` and `FreightMap.tsx` (retired app; restrict or delete it in Google Cloud, BLOCKED.md). No service-role, QuickBooks, Google client, Resend, Deepgram, Anthropic or Notion secret. Nothing (Hub, website, Vercel) reads this repo anonymously, so going private breaks nothing.
- Error monitoring: the Sentry loader lives inline in `src/main.tsx` (inert until `VITE_SENTRY_DSN` is set in Vercel). Do not remove it. Fleet alarm (2026-11-21): `robot_health_run()` runs seven checks into `robot_heartbeats`, and the `robot-health-check` function emails equipment@catlresources.com every morning (pg_cron `robot-health-check-daily`, 13:10 UTC) only when a check fails. A new robot or pipeline gets a check added there in the same PR. Hub robots (repo catl-hub) that write their own `robot_heartbeats` row are watched by the `hub_robots` check through
  `hub_robot_problems()` (2026-12-01: lead-auto-status 45 min, qb-estimate-status 45 min, catalog-qb-check 36 h); a new Hub robot = one row in its list.

## Structural facts
- Edge functions are Deno on Supabase, source under `supabase/functions/<slug>/`.
- **Lovable is gone (finished 2026-11-21).** Its GitHub app is uninstalled, its
  project is deleted, and `.lovable/` and `lovable-tagger` are removed. The React
  app in `src/` is the retired first version and is hosted nowhere. Screens live
  in `CATL-Resources/catl-hub` (catlapp.com). Always commit the correct source to
  `supabase/functions/*/index.ts`; never leave a fix live-only.
- The deploy job publishes ONLY the functions whose folders changed in the merged
  commit, and stops with an error if it cannot tell. It never deploys everything.
- Retiring a robot (SEC-0 S2, 2026-12-01): move its folder to `supabase/retired-functions/`. On merge the deploy job
  deletes the live copy and goes red if it is still live. Moving it back redeploys it. 46 old Lovable/one-time robots
  were retired that day (list + what each did: `supabase/retired-functions/README.md`). Never delete: the Hub's robots
  and `notify-web-lead` (called by the `web_leads_notify` trigger; source in git since SEC-0 S3).
- Robot doors (SEC-0 S3, 2026-12-02): every robot calls ONE door from `supabase/functions/_shared/doors.ts` first:
  `requireStaff(req)` (signed in + `is_staff()`), `requireCronSecret(req)` (header `x-robot-secret`, checked by
  `public.robot_secret_ok()` against Vault secret `robot_cron_secret`; the secret never leaves the database), or
  `publicDoor(reason)` (outsiders must reach it; the robot's own narrow check sits next to the call). Schedules and the
  lead trigger read the secret from `vault.decrypted_secrets` in their `net.http_post` headers (migration
  `20261202140000_robot_doors_secret.sql`). A new scheduled robot = its cron command sends that header. Never create a
  database function that RETURNS the secret (public functions are callable by the anonymous key).
  Public robots' own checks: qb-auth-callback (state cookie from qb-auth-start + only CATL's QuickBooks company),
  google-oauth-callback (saves only a Google account on `auth_allowed_emails`), freight-share (one run per token,
  read-only), process-inbound-email (Resend signature when `RESEND_WEBHOOK_SECRET` is set), process-call-recording
  (`x-upload-secret`, fails closed). A change to `_shared/` redeploys every robot that imports it.
- QuickBooks: the app's own sign-in lives in `qb_tokens` and is renewed daily by
  pg_cron `qb-refresh-token-daily` (09:17 UTC). It is separate from the QuickBooks
  connector inside Claude. The app may CREATE ESTIMATES in QuickBooks and nothing
  else (Chandy, 2026-11-21); estimates are sent, accepted, and invoiced in QuickBooks.
- Applying a migration through the Supabase connector: statements with DROP or
  REVOKE (and DELETE, even inside a function body) raise an approval prompt that times out when nobody
  is watching; the claude.ai "Always allow" setting does not skip it. Write them another way or hand
  Chandy the SQL to paste in the SQL Editor (she is fine doing that). Write
  them another way (an existence check, a guard inside the function) or expect to wait.
- Notion mirror + QuickBooks comparison (2026-11-23): `notion-mirror` (every 15 min, secret
  `NOTION_API_KEY`, read-only on Notion) fills `notion_equipment` and links `orders.notion_id`.
  `qb-order-compare` (hourly, read-only on QuickBooks) fills `qb_docs` + `qb_doc_lines`, creates Daniels/Rawhide
  orders from POs (`origin = 'qb_po'`), builds `unit_spec_lines`, rebuilds `qb_mismatches`. Both are in `robot_health_run`.
- Drive folder preview (DOC-1, 20 Dec 2026, NOT released): `drive-folder-preview` (staff door) proposes one existing
  Drive folder per unit and writes nothing (rules: `_shared/drive-folder-preview.mjs`, decision record
  `docs/decisions/2026-12-20-doc-1-drive-folder-preview.md`). Linking for real is a separate approved step.
  Tests for robot logic live next to it as `supabase/functions/**/*.test.mjs`; vitest runs them (before 20 Dec they never ran).
- Search Console (2026-11-23): `gsc-pull` (daily 14:37 UTC, pg_cron `gsc-pull-daily`, read-only on Google) fills
  `search_console_daily` and logs `gsc_pull_runs`. Its Google sign-in is `google_tokens_gsc`, made by
  `google-oauth-callback?action=auth_url&purpose=gsc` (Hub button) — it never replaces `google_tokens` (Tim's Drive/Gmail).
  Needs "Google Search Console API" enabled in the Google Cloud project that owns GOOGLE_CLIENT_ID. robot_health_run has
  `gsc_pull` (only alarms once connected) and `site_visits` (no website visit counted in 48h, from 2026-11-27).
- Gmail drafts sign-in (2026-12-01): `google-oauth-callback?action=auth_url&purpose=compose` (Hub button on Leads) asks
  only for `gmail.compose` and saves into `google_tokens_compose` (robot-only), ONLY for timselect@gmail.com (any other
  account is refused, nothing saved), then sends the person back to catlapp.com/equipment/leads?gmail=<result>. It never
  touches `google_tokens`. Used by the Hub robot `hub-gmail-draft` (source in catl-hub) to put reply drafts in Tim's Gmail.
- Equipment calendar sign-in (2026-12-29, Tim's request 8): `google-oauth-callback?action=auth_url&purpose=calendar` (Hub button on Rentals) asks
  only to read calendar events and saves into `google_tokens_calendar` (robot-only), for any staff Google account that can open the Equipment
  calendar (it is opened once before anything is saved). Used by the Hub robot `rentals-calendar` (source in catl-hub). Test: `index.test.mjs` beside it.
- Build plan and phase prompts: `EQUIPMENT-MANAGER-PLAN.md`.
- Schema changes go through migration files in `supabase/migrations/`, additive
  only; every data write follows rollback → guarded write → read-back.

## Calls & memos — canonical ownership (never violate)
- **`call_log` is canonical for calls; `voice_memos` is for memos only.** One
  recording must NEVER produce two transcripts.
- `drive-watch-memos` must never write a duplicate `voice_memos` row for a call —
  calls route to `call_log` only. The **idempotency guard stays** — a calls-only
  recording-key code check (memo filenames repeat, so they're keyed by
  `drive_file_id` instead) plus the DB unique index on
  `voice_memos(drive_file_id)`. Do not remove either layer.
- Storage reality: both calls and memos live in the `voice-memos` bucket (calls
  under the `calls/` prefix). The `call-recordings` bucket is unused. The intended
  long-term call owner is `process-call-recording`, but it is currently dormant —
  `drive-watch-memos` is the live call source. Do not make drive-watch-memos skip
  calls entirely until process-call-recording is reactivated, or calls stop
  landing in `call_log`.
