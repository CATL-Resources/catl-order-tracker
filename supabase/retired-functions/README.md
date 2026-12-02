# Retired robots (SEC-0 S2, 1 Dec 2026)

"Robot" = a Supabase edge function (a small server program). These were built for the old Lovable app or for
one-time jobs. On 1 Dec 2026 nothing called them: not the Hub, not the website, not a schedule, not a database
trigger, not another robot, and the call logs show no real use. Several could write to QuickBooks or send email
with no login check, so they were taken offline (Chandy: "I don't think we need the old lovable robots").

**How retiring works:** a folder that appears in `supabase/retired-functions/` in a merged commit is deleted from
the live Supabase project by `.github/workflows/deploy-edge-functions.yml`. The code stays here in git.

**To bring one back:** move its folder back to `supabase/functions/` in a PR. On merge it is deployed again.
(It will also need a caller check first: SEC-0 S3.)

| Robot | What it did |
|---|---|
| `accept-sales-order` | Marked a Moly sales order accepted (old app button) |
| `batch-qb-sync` | Ran qb-check-sync over every order, slowly (old app) |
| `chat-assistant` | Old app chat box: order snapshot + email/Drive/QuickBooks calls |
| `compare-documents` | Moly sales order vs PO comparison (kept in git for the planned comparison screen) |
| `drive-burst-process` | One-time catch-up of the Drive voice memo backlog |
| `drive-create-and-link-folders` | Made and linked per-order Drive folders (old app) |
| `drive-link-existing-only` | Linked orders to Drive folders that already existed (one-time) |
| `drive-link-folders` | Linked orders to Drive folders (one-time) |
| `drive-link-orders` | Linked orders to Drive year folders (one-time) |
| `drive-scan-documents` | Scanned Drive folders for QuickBooks / signed documents (old app) |
| `drive-test-create-folder` | One-time Drive connection test (already marked retired 6 Jul) |
| `extract-document-text` | Pulled text out of PDFs for the old document slots |
| `gmail-download-attachment` | Saved Gmail attachments into document slots (old app) |
| `gmail-scan-invoices` | Old Gmail invoice scan (replaced by gmail-scan) |
| `link-document-to-slot` | Put a document into one of an order's 6 document slots (old app) |
| `list-drive-files` | Listed an order's Drive files (old app) |
| `manage-document` | Upload/delete documents in the old app |
| `process-voice-memo` | Old one-memo processor (drive-watch-memos does this now) |
| `qb-check-sync` | Checked an order's QuickBooks documents (old app) |
| `qb-convert-estimate-to-invoice` | WROTE to QuickBooks: estimate to invoice (old app) |
| `qb-convert-po-to-bill` | WROTE to QuickBooks: PO to bill (old app) |
| `qb-debug` | QuickBooks troubleshooting script |
| `qb-debug-bills` | QuickBooks troubleshooting script (already marked retired 6 Jul) |
| `qb-diagnostic` | QuickBooks troubleshooting script (already marked retired 6 Jul) |
| `qb-download-pdf` | Downloaded QuickBooks PDFs into the old app |
| `qb-find-estimates` | Looked up QuickBooks estimates/bills/POs for an order (old app) |
| `qb-import-inventory-from-pos` | One-time import of inventory from QuickBooks POs |
| `qb-list-items` | Listed QuickBooks products (one-time) |
| `qb-list-purchase-orders` | Listed QuickBooks POs (one-time) |
| `qb-lookup-linn` | One-off Linn item lookup (already marked retired 6 Jul) |
| `qb-lookup-pos-by-docnumber` | One-off PO lookup for a reconciliation |
| `qb-po-diagnose` | QuickBooks PO troubleshooting script (already marked retired 6 Jul) |
| `qb-push-estimate` | WROTE to QuickBooks: estimates from the old app (the Hub uses hub-qb-estimate now) |
| `qb-push-po` | WROTE to QuickBooks: purchase orders from the old app |
| `qb-sync-customers` | One-time copy of QuickBooks customers |
| `qb-sync-item-ids` | One-time QuickBooks item id backfill (already marked retired 6 Jul) |
| `qb-sync-items` | One-time QuickBooks item backfill (already marked retired 6 Jul) |
| `qb-vendor-lookup` | One-off vendor lookup (already marked retired 6 Jul) |
| `qb-void-document` | WROTE to QuickBooks: voided/deleted ANY PO, bill, invoice or estimate, with no login check |
| `qb-void-estimate` | WROTE to QuickBooks: voided an estimate (old app) |
| `reprocess-stuck-calls` | Manual re-run of stuck call transcripts |
| `reprocess-stuck-memos` | Manual re-run of stuck memo transcripts |
| `send-estimate` | Emailed any address from tim@catlresources.com (old app estimate email) |
| `submit-lead` | Old website lead form (the website now uses database functions) |
| `upload-44270-docs` | One-time document upload for order 44270 (already marked retired 6 Jul) |
| `tmp-drive-audio-probe` | Temporary test robot, 30 Nov; source never committed |
