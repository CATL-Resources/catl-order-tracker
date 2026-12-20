# AGENTS.md — catl-order-tracker (CRLE robot fleet and database migrations)

Instructions for any AI coding tool working in this repo. Claude reads `CLAUDE.md`; other tools read this file. Both say the same thing.

1. **Read `CLAUDE.md` in full.** It holds the gates, the robot "doors" rule, the deploy-on-merge warning and the structural facts.
2. **Read Chandy's business rulings before building:** catl-hub `docs/knowledge/` on GitHub (CATL-Resources/catl-hub, branch master), starting at its README. `QUICKBOOKS.md`, `RULINGS-PRODUCT-AND-PRICING.md` and `RULINGS-HUB-AND-WORKFLOW.md` matter most here.
3. **Read `docs/ENGINEERING-STANDARDS.md`** for the definition of done. Before work in their area, read the matching guides in `.claude/skills/`: `vibe-security`, `crle-money-path`, `crle-pricing-and-freight`, `crle-catalog`, `supabase`.
4. **A merge to `main` that changes `supabase/functions/` deploys that robot to PRODUCTION.** The CI gates are the only safety net.
5. **QuickBooks writes are limited** to the approved list in catl-hub `CLAUDE.md` (rule 6). Never add others.
6. **Every data write** follows the same order: write a rollback file, make a guarded write, then read it back. Schema changes are migration files only.
7. **This repo is public.** Never commit a secret or customer data.
8. **Every change goes through a pull request** with the four headings in `.github/pull_request_template.md`, labeled `automerge`. It merges itself when CI is green.
