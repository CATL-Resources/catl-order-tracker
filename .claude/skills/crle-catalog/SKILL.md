---
name: crle-catalog
description: Use before building or changing anything in catl-hub, catl-order-tracker or catl-equipment-website that lists, adds, links or describes a product - the catalog, catalog-to-QuickBooks links, the SILENCER builder and its build rules, the Estimate Builder, equipment pages, photos of products. Which manufacturers and lines CATL sells, how catalog rows link to QuickBooks, the SILENCER build rules and the standard build.
---

> CRLE skill (CRLE-SKILLS-1 CS2). Master copy: catl-hub/.claude/skills/crle-catalog. Change it there, then
> re-copy in the same PR. Built only from rules already written; every rule line ends with its source in
> brackets, keyed at the foot. Where this file and a repo's `CLAUDE.md` or `docs/ENGINEERING-STANDARDS.md`
> disagree, those win. Open questions between sources are in catl-hub
> `docs/handoff/CRLE-SKILLS-1-CONFLICTS.md`; do not settle them here.

# CRLE Catalog

## What CATL sells

- Manufacturers: Moly (SILENCER), Daniels, Rawhide, MJE, LEM, Linn, Sydell, Tru-Test. [rulings 19, 23, 25,
  30 Nov]
- Linn: gates and VAL6 heaters only; no continuous fence. [rulings 19-30 Nov]
- Tru-Test: S3, XR5000, HD5T and XRS2i only. [rulings 19-30 Nov]
- Rupp calf tables are gone. The Rupp power unit is still sold. [rulings 19-30 Nov]
- Daniels and Rawhide units can be created from QuickBooks POs (`orders.origin = 'qb_po'`), not from Notion.
  [HUB CLAUDE.md "Unit specs"]

## Catalog rows and QuickBooks

- QuickBooks links go by catalog row id (`modelsById` / `optionsById`, every manufacturer), never by code:
  codes repeat across manufacturers. [HUB CLAUDE.md "Add items"]
- The SILENCER builder maps Moly codes only (`catalog.models/options` by code). [HUB CLAUDE.md "Add items"]
- No two rows of the same kind (model or option) and the same manufacturer may share a code, case-insensitive.
  Changing a linked Moly code asks first. [HUB CLAUDE.md "Catalog table view" C1]
- Catalog changes add; they never rewrite. Repricing never touches configured units. [HUB rule 5]
- Sizes must agree when matching a catalog item to a QuickBooks product: a 10-foot gate never matches a
  12-foot one. Matching rules live in `supabase/functions/catalog-qb-link/match.js`. [HUB CLAUDE.md "Link to
  QuickBooks" C3]
- A QuickBooks product linked from several catalog items (every Circular Fencing size, for one) is never a
  price difference. A different QuickBooks name alone is not a problem. [HUB CLAUDE.md C2]
- New QuickBooks products: one at a time, with confirm, only through `catalog-qb-link` `create`; an existing
  QuickBooks product is never changed. [HUB CLAUDE.md C3; HUB rule 6]

## SILENCER

- SILENCER is always written in all caps. [rulings 19 Nov-1 Dec]
- No tilt chutes in the builder. [rulings 19 Nov-1 Dec; see CONFLICTS item 3]
- No manual squeeze: hydraulic or Xtra Power, Xtra Power the default. [rulings 19 Nov-1 Dec]
- On a standard length chute, one side cannot have both a side exit and a walk-through door; that build needs
  an extended chute. [WEB README "Rules Built Into The Worksheet"; CS2 item 3]
- Two walk-through doors on one side need an extended length chute (walk-through door quantity is per side).
  [WEB README; CS2 item 3]
- Hydraulic neck extender bars, hydraulic head restraint and de-horner head restraint: only one of the three.
  Neck extender bars come with 2 neck bars, so regular neck bars cannot be picked with them. [WEB README]
- The hydraulic head restraint goes on the side the buyer picks; a stationary neck bar is added on the other
  side automatically. [WEB README]
- The option is called "Rear Frame Hook-Up". [rulings 19 Nov-1 Dec]
- The build rules live in ONE place, the website's engine `assets/silencer-engine.v1.js`. The Hub's
  `components/estimates/SilencerBuilder.jsx` mirrors the website builder's change handler and never adds a
  rule of its own. [HUB CLAUDE.md "Estimates" J2, "Estimates screens" J3]

## The standard build

- Ranch Wide Body, standard length, rubber-belted louvers, neck access both sides, hydraulic lower squeeze,
  rear frame hook-up, at least one walk-through door, and usually a pump. [rulings 23 and 30 Nov]

## Pictures

- Every catalog item gets several pictures. [ruling 1 Dec]
- Photo categories are ONE list in `website_photo_groups`, read by the Hub and the website; never a second
  hard-coded list. [HUB CLAUDE.md "Photo categories"]

## Before the PR

- [ ] No new code that maps a catalog item to QuickBooks by name or by a code shared across makers.
- [ ] No build rule added outside the engine.
- [ ] No catalog row rewritten in place; changes add.
- [ ] Product names spelled as above (SILENCER, Rear Frame Hook-Up).

## Source key

- **ruling <date>** / **rulings <dates>**: Chandy's rulings of those dates, as recorded in catl-hub
  `docs/handoff/2026-12-01-crle-skills-1-build-it-right-the-first-time.md` (CS2 item 3) from the CRLE Analysis
  project memory. That handoff groups them; it does not say which date each line came from.
- **CS2 item n**: that handoff, piece CS2, item n.
- **HUB rule n** / **HUB CLAUDE.md "<name>"**: catl-hub `CLAUDE.md`, hard rule n or the structural fact of
  that name.
- **WEB README**: catl-equipment-website `README.md`, "Rules Built Into The Worksheet".
