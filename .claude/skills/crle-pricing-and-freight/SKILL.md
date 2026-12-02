---
name: crle-pricing-and-freight
description: Use before building or changing anything in catl-hub, catl-order-tracker or catl-equipment-website that shows, stores, sums or sends a price, a cost, a discount, tax or freight - estimates, the SILENCER builder, the Estimate Builder on the website, catalog prices, inventory listings, packages. Where every number comes from (the price list, never code), what shows when prices cannot load, retail versus dealer cost, freight, and the estimate money math.
---

> CRLE skill (CRLE-SKILLS-1 CS2). Master copy: catl-hub/.claude/skills/crle-pricing-and-freight. Change it
> there, then re-copy in the same PR. Built only from rules already written; every rule line ends with its
> source in brackets, keyed at the foot. Where this file and a repo's `CLAUDE.md` or
> `docs/ENGINEERING-STANDARDS.md` disagree, those win. Open questions between sources are in catl-hub
> `docs/handoff/CRLE-SKILLS-1-CONFLICTS.md`; do not settle them here.

# CRLE Pricing and Freight

## One source for every price

- Prices come from ONE place: `public_price_list()` and the catalog tables in the CRLE database
  (`dubzwbfqlwhkpmpuejsy`). Never a price written into code. [ruling 25 Nov, "must come from the price list,
  not be hard-coded"; HUB CLAUDE.md "Estimates" J2]
- The Hub never copies prices. Prices and build rules come only from the website's shared engine
  `https://www.catlresources.com/assets/silencer-engine.v1.js`, priced through `public_price_list()`.
  [HUB CLAUDE.md "Estimates" J2]
- The website's Equipment & Prices page reads retail prices live from `public_catalog()`. [WEB README]
- Hiding a price row from the website (`base_models.show_on_website`) filters `public_catalog()` only;
  `public_price_list()` ignores it, so a hidden item still prices. [HUB CLAUDE.md "Website switches" E1]
- The same dollar amount written twice is two sources of truth; one of them is wrong. [STANDARDS 6]

## When prices cannot load

- Show that prices are unavailable and price nothing. Never fall back to the engine's built-in prices.
  [HER 1 Dec 2026 18:03 MT; HUB CLAUDE.md "Estimates screens" J3, red box]
- In the Hub: engine or price list fails to load = red box, nothing priced. [HUB CLAUDE.md J3]
- On the website: the build can still be sent so the lead is never lost; the wording of the box is set in
  CS4a. [CS4a]

## Retail, cost and who sets what

- Retail on a Moly item = Moly's list price. CATL sets its own price for tax, freight, tarp racks, winches and
  some non-Moly items. [ruling 19 Nov]
- Dealer cost is 80% of Moly list. Dealer cost is never sent to the website. [ruling 19 Nov; WEB README]
- A unit available now carries today's list price, whatever it cost. [ruling 24 Nov]
- Tru-Test items follow Tru-Test's list price. [ruling 30 Nov]
- A package price is the sum of its parts' current prices. [ruling 30 Nov]
- Sydell cost = the QuickBooks vendor cost. [ruling 30 Nov]
- Catalog changes are additive; repricing never touches saved estimates or configured units, which carry
  frozen price snapshots. [HUB rule 5]
- A catalog price that differs from QuickBooks is shown as a mark, never fixed by a robot; what to do about
  it is Chandy's decision D1 (on hold). [HUB CLAUDE.md "Catalog vs QuickBooks marks" C2]

## Freight

- Standard freight is $1,000: $750 to CATL's yard plus $250. It is never lowered. [ruling 30 Nov]
- Delivered freight depends on where the customer is. [ruling 30 Nov]
- An estimate made from a website build carries the website's freight. [HUB CLAUDE.md "Estimate from a
  website build"]
- Freight is not taxed. [HUB `src/lib/estimateMath.js`]

## The money math (Hub estimates)

- Discount comes off equipment only: a dollar amount or a percent of equipment, never more than equipment,
  never negative. [HUB `src/lib/estimateMath.js`]
- Tax = (equipment minus discount) times the rate, rounded to the cent. [same]
- `total_price` = equipment minus discount plus freight (before tax). `total_with_tax` = `total_price` plus
  tax. [same; HUB CLAUDE.md J3]
- Use the functions in `src/lib/estimateMath.js` and `src/lib/extraItems.js`; never a second copy of the
  math. Their tests are the proof. [HUB CLAUDE.md J3, "Add items"; STANDARDS 6]

## Before the PR

- [ ] No dollar amount or price-like number literal added to app code outside tests and the engine's
      PRICE LIST block (CS4a and CS4c add an automatic check for this).
- [ ] Every price on screen names its source (function or table and column) in the PR body.
- [ ] Prices failing to load shows "unavailable" and prices nothing.
- [ ] No dealer cost reaches the website or a customer.
- [ ] Money math goes through `estimateMath.js` / `extraItems.js`.

## Source key

- **ruling <date>**: Chandy's ruling of that date, as recorded in catl-hub
  `docs/handoff/2026-12-01-crle-skills-1-build-it-right-the-first-time.md` (CS2) from the CRLE Analysis
  project memory. **HER 1 Dec 2026 18:03 MT**: her words quoted at the top of that handoff.
- **CS4a**: that handoff, piece CS4a.
- **HUB rule n** / **HUB CLAUDE.md "<name>"**: catl-hub `CLAUDE.md`, hard rule n or the structural fact of
  that name.
- **WEB README**: catl-equipment-website `README.md`, "Where Prices Come From" and "The Full Site".
- **STANDARDS n**: `docs/ENGINEERING-STANDARDS.md`, section n.
