---
name: crle-money-path
description: Use before building or changing anything in catl-hub or catl-order-tracker that touches estimates, deals, orders, Moly orders, bills, invoices, QuickBooks, lead replies or anything sent to a customer. How a CATL equipment sale moves, the only QuickBooks writes allowed and how each is made, that nothing reaches a customer without a staff button press, and the rollback, guarded write, read-back pattern for every data write.
---

> CRLE skill (CRLE-SKILLS-1 CS2). Master copy: catl-hub/.claude/skills/crle-money-path. Change it there, then
> re-copy in the same PR. Built only from rules already written; every rule line ends with its source in
> brackets, keyed at the foot. Where this file and a repo's `CLAUDE.md` or `docs/ENGINEERING-STANDARDS.md`
> disagree, those win. Open questions between sources are in catl-hub
> `docs/handoff/CRLE-SKILLS-1-CONFLICTS.md`; do not settle them here.

# CRLE Money Path

## The paper chain for one unit

- Every unit sold has six papers: the customer's order, CATL's estimate, CATL's order to Moly, Moly's sales
  order confirming the specs, Moly's invoice, and CATL's bill. [ruling 23 Nov]
- A screen or robot that shows where a unit stands reads these papers; it never guesses a step that has no
  paper behind it. [ruling 23 Nov; HUB rule 3]

## How a sale moves in the Hub

- Order of events: a website build or a phone call, a Hub estimate, Send to QuickBooks, email from
  QuickBooks, the customer accepts, then the unit comes from stock or a Moly order is placed. [ruling 25 Nov;
  HUB CLAUDE.md J2-J4b]
- An accepted estimate is NOT automatically an order. A person turns it into one. [ruling 25 Nov]
- Versions of one deal share a `deal_id` and the same `estimate_number`; a new version is `version_number`
  plus one. [HUB CLAUDE.md "Estimates screens" J3]
- One open version per deal at a time: emailing a version while another is open in QuickBooks means "Close
  older and email" first. [HUB CLAUDE.md "Email / PDF / accept" J4b]
- Saves are guarded by `updated_at`: if someone else saved first, the save is refused, never overwritten.
  [HUB CLAUDE.md J3]
- A saved change after sending flips `qb_sync_status` to `out_of_sync`, and emailing is blocked until it is
  sent again. [HUB CLAUDE.md J4, J4b]

## Prices freeze

- A price is frozen when the estimate or configured unit is saved. Catalog repricing never reaches back into
  saved estimates or configured units. [HUB rule 5]
- Added catalog items keep the price they had at save; staff may change quantity and price on each line.
  [HUB CLAUDE.md "Add items"]
- Where the numbers come from, and the money math: read `crle-pricing-and-freight`. [CS2 item 2]

## QuickBooks writes

- QuickBooks is read-only except these approved writes, each only from a staff button: create or update an
  estimate and create a missing customer (J4, 25 Nov), email, PDF and accept on an estimate (J4b), and create
  ONE catalog product with `confirm: true` (C3, decision D2, 30 Nov). Nothing else writes. [HUB rule 6;
  HUB CLAUDE.md J4, J4b, C3]
- Every write is logged with its before-values: `estimate_qb_pushes` for estimates, `catalog_qb_link_log` for
  catalog links and products. The before-values are the rollback. [HUB CLAUDE.md J4, C3]
- The Hub never invents a QuickBooks-style number. DocNumber is the next free number after the highest
  `<year>EST-NNN` already in QuickBooks; it is saved BEFORE sending, so a timed-out send is found again by its
  PrivateNote marker and linked. [HUB CLAUDE.md J4]
- QuickBooks lines map to products by the engine's line `code` (builder lines) or by catalog row id (added
  items), never by name. A line with no product is listed as unmapped unless staff tick "Miscellaneous".
  [HUB CLAUDE.md J4, "Add items"]
- `ItemRef` always carries both `value` (the QuickBooks item id) and `name`. Name alone makes QuickBooks drop
  the line into its default "Services" item. [TRACKER project-memory.md 2026-03-29]
- QuickBooks has no "convert" call: a bill made from a PO, or an invoice made from an estimate, is a NEW
  record with `LinkedTxn` pointing at the old one. [TRACKER project-memory.md "convert"]
- Every update reads a fresh `SyncToken` first; a stale one is refused by QuickBooks. Void and delete are
  different QuickBooks actions; which one a change uses is decided in its handoff, never by the builder.
  [CS2 item 1, "technical-learnings"; the write-up itself is not in any CRLE repo, CONFLICTS item 5]
- Robots return HTTP 200 with a success flag (`{ ok }` or `{ success }`) and the real error message, so the
  screen can show what went wrong. [TRACKER project-memory.md; HUB CLAUDE.md hub-gmail-draft]
- The old fleet robots that pushed POs, bills and invoices to QuickBooks were retired in SEC-0; do not bring
  them back. [TRACKER CLAUDE.md "Retiring a robot"; SEC-0 S2]
- Every robot calls one door from `supabase/functions/_shared/doors.ts` first (`requireStaff`,
  `requireCronSecret` or `publicDoor`). [TRACKER CLAUDE.md "Robot doors"; HUB CLAUDE.md "Robot doors"]

## Nothing reaches a customer by itself

- Nothing is sent to a customer without a staff member pressing a button for that one send. No robot, job or
  trigger emails, texts or posts to a customer. [CS2 item 1; LAUNCHER step 3]
- Lead replies go as DRAFTS in Tim's Gmail (timselect@gmail.com). The Hub never sends them, and never sends
  from equipment@. [ruling 1 Dec; HUB CLAUDE.md "Put in Tim's Drafts"]
- Estimate emails go through QuickBooks' own send (QuickBooks PDF and Accept button), from a staff button.
  [HUB CLAUDE.md J4b]
- `hub-qb-estimate` never emails the customer on `send`; only the separate `email` action does. [HUB CLAUDE.md J4]
- A build session never sends anything to a customer and never spends money; a piece that needs either goes
  to `docs/handoff/BLOCKED.md`. [LAUNCHER step 3]

## Every data write

- Rollback file of the current values FIRST, then the write with a guard clause that stops a double write,
  then a read-back of the same ids. All three are shown before the write counts as done. [HUB rule 2;
  TRACKER CLAUDE.md "Structural facts"]
- Schema changes only as migration files in `supabase/migrations/`, additive only in the fleet repo.
  [HUB rule 1a; TRACKER CLAUDE.md]
- Every Supabase call checks `error` before touching `data`. [HUB CLAUDE.md; TRACKER CLAUDE.md]
- Source records are never changed; corrections layer on top (calls, memos, transcripts). [HUB CLAUDE.md
  "Corrections model"]

## Before the PR

- [ ] Every QuickBooks write in this change is on the approved list above and behind a staff button.
- [ ] Every QuickBooks write is logged with before-values.
- [ ] Nothing in this change sends to a customer without a button press.
- [ ] Every data write has a rollback file, a guard and a read-back.
- [ ] Saved prices are not changed by anything in this change.

## Source key

- **ruling <date>**: Chandy's ruling of that date, as recorded in catl-hub
  `docs/handoff/2026-12-01-crle-skills-1-build-it-right-the-first-time.md` (CS2) from the CRLE Analysis
  project memory.
- **CS2 item n**: that handoff, piece CS2, item n.
- **HUB rule n**: catl-hub `CLAUDE.md`, "Hard rules", rule n. **HUB CLAUDE.md "<name>"**: the structural fact
  of that name in catl-hub `CLAUDE.md`.
- **TRACKER CLAUDE.md**: catl-order-tracker `CLAUDE.md`. **TRACKER project-memory.md**: catl-order-tracker
  `project-memory.md`, the dated entry named.
- **LAUNCHER**: catl-hub `docs/handoff/LAUNCHER.md`. **SEC-0**: catl-hub
  `docs/handoff/2026-12-01-sec-0-lock-the-old-robots.md`.
