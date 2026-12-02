# Where the outside skills came from (CRLE-SKILLS-1 CS1)

Copied into catl-order-tracker as files on 2 Dec 2026 by the CRLE build lane, CRLE-SKILLS-1 CS1
(catl-hub `docs/handoff/2026-12-01-crle-skills-1-build-it-right-the-first-time.md`). Nothing here fetches
anything at run time. Every file was read before it was committed, and each was checked line by line
against its upstream commit below. The same upstream commits were already vetted for ranch-hand-pro
(SKILLS-1 SK1, 2 Dec 2026), and the same leave-outs apply.

To update a skill: copy the new upstream files over these, redo the changes listed for it below, and
change its commit and date here.

Every SKILL.md below starts with one added line pointing here and saying this repo's own rules and the
CRLE skills win where they disagree.

| Skill folder | Source repo | Path in source | Commit | Commit date | License |
|---|---|---|---|---|---|
| `supabase` | github.com/supabase/agent-skills | `skills/supabase` | `c9be0e931b7930f7d02126d04774d904c381e7d7` | 2026-10-02 | MIT |
| `supabase-postgres-best-practices` | github.com/supabase/agent-skills | `skills/supabase-postgres-best-practices` | `c9be0e931b7930f7d02126d04774d904c381e7d7` | 2026-10-02 | MIT |
| `vibe-security` | github.com/raroque/vibe-security-skill | `vibe-security` | `850938f20f6915e7c3688d85c0a838f7909c87bb` | 2026-03-15 | MIT |
| `vibe-security/references/files-and-uploads.md` | github.com/BehiSecc/VibeSec-Skill | `references/urls-files.md` | `1d5b2af0cbb52fe6867df3919d0597d90f1fedf6` | 2026-11-26 | Apache-2.0 |
| `systematic-debugging` | github.com/obra/superpowers | `skills/systematic-debugging` | `22f0b463e7a5e579904dd6211a520321035526f7` | 2026-11-03 | MIT |
| `verification-before-completion` | github.com/obra/superpowers | `skills/verification-before-completion` | `22f0b463e7a5e579904dd6211a520321035526f7` | 2026-11-03 | MIT |

## Changes made on the way in

The handoff's stop rule: anything that tells the agent to send data, fetch a URL at run time, or ignore
instructions is left out. Plain links to public documentation pages were kept as links.

**supabase**
- Left out: "First, fetch `https://supabase.com/changelog.md`" (a fetch before every task). Now: look up
  the topic with the Supabase MCP `search_docs` tool.
- Left out: "fetch the Supabase product security index" and "fetch docs pages as markdown"; the
  Debugging section's "must fetch Monitoring and Debugging" now reads it through `search_docs`.
- Left out: the MCP troubleshooting steps that `curl` mcp.supabase.com and create a `.mcp.json`.
- Left out: `references/skill-feedback.md` and `assets/feedback-issue-template.md` (they file GitHub
  issues on supabase/agent-skills, which sends our conversation out), and the SKILL.md pointer to them.

**supabase-postgres-best-practices**: none beyond the pointer line.

**vibe-security**
- (a) `references/database-security.md`: the upstream "run this in every migration" loop that turned row
  security on for every public table is deleted. Replaced with: a NEW table gets row security and its
  policies in the same migration; an existing table without it is a finding, never a blanket change.
- (b) `references/files-and-uploads.md` added from BehiSecc/VibeSec-Skill `references/urls-files.md`,
  credited at its top; listed as audit step 10 and in References in SKILL.md.
- (c) Top line: "CRLE: React without TypeScript (Hub), Deno edge functions (fleet), static HTML (website).
  Server Action examples apply to edge functions and database functions."
- (d) Added: "Every edge function uses a door from `_shared/doors.ts` (SEC-0). The anonymous and
  publishable keys are public; never treat them as proof of who is calling."
- `agents/openai.yaml` kept as it came (display metadata for another tool; Claude ignores it).

**systematic-debugging**
- The line "Use the `superpowers:test-driven-development` skill" is left out: that skill is not
  installed on purpose. The pointer to `superpowers:verification-before-completion` now names the local
  `verification-before-completion`.
- `find-polluter.sh` and `condition-based-waiting-example.ts` kept as they came (reference only, never
  run by any gate).

**verification-before-completion**: none beyond the pointer line.

`npm run lint` reads `.claude/` too; the reference-only TypeScript example in `systematic-debugging`
lints clean, so the lint count is unchanged (668).

## Not taken

- No Stripe skill: CATL does not use Stripe; payments run through QuickBooks (HER 1 Dec 2026 18:03 MT).
- obra/superpowers `test-driven-development` and the plugin's session-start hook.
- Every other skill in those repos.
