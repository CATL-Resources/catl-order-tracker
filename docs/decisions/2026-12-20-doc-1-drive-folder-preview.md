# DOC-1: Drive folder preview: how a unit is matched to its existing Drive folder

Date: 20 Dec 2026. Handoff: catl-hub `docs/handoff/2026-12-20-doc-paperwork-reconciliation.md` (piece DOC-1).
Status: built on branch `doc-1-drive-preview`, NOT released. Release needs Chandy's explicit approval.

## What was chosen
- A robot (`drive-folder-preview`, staff door) that PROPOSES one existing folder per unit and writes nothing:
  no `orders` update, no folder created, not even the renewed Google sign-in (renewed in memory only).
- Matching is exact and fails closed (rules + tests in `supabase/functions/_shared/drive-folder-preview.*`):
  - Folder name must start `Contract <number>` (Moly's naming, seen on 20 Dec 2026: "Contract 4xxxx - CATL <name>").
  - Number = `moly_contract_number`, or the leading number of `qb_po_doc_number`. Daniels/Rawhide PO numbers carry a
    label ("1234 - Name"); dates or words only ("1-23-26 Name") = no usable number, reported as missing, not conflict.
  - A unit only matches folders in roots approved for its own manufacturer.
  - Any root listing that failed, was cut short or came back twice blocks that manufacturer (`incomplete_scan`).
  - Two folders, two units with one number, two different numbers on one unit, or a folder already linked elsewhere
    = flagged for a person with the candidates listed. Nothing is ever picked from a tie.
- Roots for Daniels, Rawhide and MJE are listed but have no confirmed folder naming, so they match nothing
  (`unknown_folder_naming`) until someone confirms how those folders are named.

## What was rejected
- The retired `drive-link-existing-only` rule ("any 4-5 digit number anywhere in the folder name, last folder wins,
  write straight to orders, stop quietly on a Drive error"). It could link the wrong folder and could not tell
  "missing" from "Drive refused".
- Guessing a Daniels/Rawhide folder pattern. Their folders are not visible from Chandy's Google account.
- Saving preview results to a table. Not needed until DOC-4 (the Hub screen); adds a production write.

## Revisit when
- Daniels/Rawhide/MJE folder naming is confirmed: add a rule in `NAME_RULES` and set `naming` on those roots.
- Release is approved: a separate, approved step writes `google_drive_folder_id/url` for `proposed` rows only,
  with rollback CSV, guarded write (only where still empty) and read-back.
