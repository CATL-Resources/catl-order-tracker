// TITLE: QuickBooks Comparison - Which Orders Are Invoiced, Paid, And Billed, Plus Line Items For Unit Specs
// Runs every hour from pg_cron (job qb-order-compare-hourly).
// READ-ONLY against QuickBooks: it only runs SELECT queries. It never creates, changes or voids anything there.
// Pulls estimates, POs, bills, invoices and sales receipts since 2024 with their line items, finds contract / serial / CATL
// numbers in them, saves the copy in qb_docs + qb_doc_lines, then qb_compare_run() creates Daniels/Rawhide units,
// matches orders, refreshes unit specs and rebuilds qb_mismatches.
// 2 Dec 2026: also keeps each document's status and sent details (trackFrom) so the Hub can show which estimates
// Tim emailed, which the customer accepted, and which became invoices (view qb_estimates_tracker).
// 3 Dec 2026: also saves every Inventory item's quantity on hand, cost and price into qb_items (State of the Union).
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { requireCronSecret, refuse200 } from "../_shared/doors.ts";

// QuickBooks API answers are loose JSON. One documented loose type for this module (ENGINEERING-STANDARDS §6);
// replace it with real shapes when this robot next changes. Type-only: the deployed JavaScript is identical.
// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Loose = any;

const SINCE = "2024-01-01";
const TYPES = ["Invoice", "SalesReceipt", "Estimate", "PurchaseOrder", "Bill"];
const SERIAL_RE = /\bS[A-Z]{1,4}\d{4,6}\b|\bYR[A-Z]{0,3}\d{4,6}\b/g;

async function getQBToken(supabase: Loose) {
  const { data: tokenRow } = await supabase.from("qb_tokens").select("*").limit(1).single();
  if (!tokenRow) throw new Error("QuickBooks not connected");
  if (new Date(tokenRow.access_token_expires_at) > new Date(Date.now() + 60_000)) return tokenRow;
  const resp = await fetch("https://oauth.platform.intuit.com/oauth2/v1/tokens/bearer", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded", Authorization: `Basic ${btoa(`${Deno.env.get("QB_CLIENT_ID")}:${Deno.env.get("QB_CLIENT_SECRET")}`)}` },
    body: new URLSearchParams({ grant_type: "refresh_token", refresh_token: tokenRow.refresh_token }),
  });
  if (!resp.ok) throw new Error(`QuickBooks sign-in renewal failed: ${await resp.text()}`);
  const t = await resp.json();
  const now = Date.now();
  await supabase.from("qb_tokens").update({
    access_token: t.access_token, refresh_token: t.refresh_token,
    access_token_expires_at: new Date(now + t.expires_in * 1000).toISOString(),
    refresh_token_expires_at: new Date(now + (t.x_refresh_token_expires_in || 8726400) * 1000).toISOString(),
    updated_at: new Date(now).toISOString(),
  }).eq("id", tokenRow.id);
  return { ...tokenRow, access_token: t.access_token };
}

function uniq(a: string[]) { return [...new Set(a)]; }

function keysFrom(doc: Loose, type: string) {
  const parts: string[] = [doc.PrivateNote ?? "", doc.CustomerMemo?.value ?? "", doc.Memo ?? ""];
  for (const l of doc.Line ?? []) parts.push(l.Description ?? "");
  const textUp = parts.join(" \n ").toUpperCase();
  const serial = uniq([...textUp.matchAll(/\bS[A-Z]{1,4}\d{4,6}\b/g)].map((m) => m[0]));
  const catl = uniq([...textUp.matchAll(/\bCATL\s*#?\s*(\d{3,4})\b/g)].map((m) => m[1]));
  const contract = uniq([...textUp.matchAll(/\b(4\d{4})\b/g)].map((m) => m[1]));
  if ((type === "PurchaseOrder" || type === "Bill") && /^\d{5}$/.test(doc.DocNumber ?? "")) contract.push(doc.DocNumber);
  return { keys_serial: serial, keys_catl: catl, keys_contract: uniq(contract) };
}

// Status and sent details. QuickBooks fills TxnStatus/EmailStatus/DeliveryInfo on sales forms; other types leave them empty.
function trackFrom(doc: Loose) {
  return {
    txn_status: doc.TxnStatus ?? null,
    email_status: doc.EmailStatus ?? null,
    sent_at: doc.DeliveryInfo?.DeliveryTime ?? null,
    sent_to: doc.BillEmail?.Address ?? null,
    accepted_by: doc.AcceptedBy ?? null,
    accepted_date: doc.AcceptedDate ?? null,
    expiration_date: doc.ExpirationDate ?? null,
    linked_txns: (doc.LinkedTxn ?? []).map((x: Loose) => ({ type: x.TxnType, id: x.TxnId })),
    memo: doc.PrivateNote ?? null,
    qb_created_at: doc.MetaData?.CreateTime ?? null,
    qb_updated_at: doc.MetaData?.LastUpdatedTime ?? null,
  };
}

function linesFrom(doc: Loose) {
  const out: Loose[] = [];
  (doc.Line ?? []).forEach((l: Loose, i: number) => {
    const det = l.ItemBasedExpenseLineDetail ?? l.SalesItemLineDetail ?? l.AccountBasedExpenseLineDetail;
    if (!det) return; // subtotal, discount and group header lines
    const desc = l.Description ?? null;
    out.push({
      line_no: Number(l.LineNum ?? i + 1),
      item_id: det.ItemRef?.value ?? null,
      item_name: det.ItemRef?.name ?? det.AccountRef?.name ?? null,
      description: desc,
      qty: det.Qty ?? null,
      unit_price: det.UnitPrice ?? null,
      amount: l.Amount ?? null,
      // Whose name staff put on the line. A blank among named lines means it is for our own inventory (Chandy, 29 Dec 2026).
      customer_id: det.CustomerRef?.value ?? null,
      customer_name: det.CustomerRef?.name ?? null,
      serials: uniq([...((desc ?? "").toUpperCase().matchAll(SERIAL_RE))].map((m) => m[0])),
    });
  });
  return out;
}

Deno.serve(async (req: Request) => {
  // Door (SEC-0 S3): only our own schedule may run this robot (header x-robot-secret, checked against Vault).
  const door = await requireCronSecret(req);
  if (!door.allowed) { console.warn("[qb-order-compare] refused:", door.why); return refuse200(); }
  const supabase = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
  const started = new Date().toISOString();
  const { data: run } = await supabase.from("qb_compare_runs").insert({ started_at: started }).select("id").single();
  const finish = async (fields: Record<string, unknown>) => {
    if (run?.id) await supabase.from("qb_compare_runs").update({ finished_at: new Date().toISOString(), ...fields }).eq("id", run.id);
    if (fields.ok === false) console.error("[qb-order-compare] FAILED", JSON.stringify(fields));
    return new Response(JSON.stringify({ success: fields.ok !== false, ...fields }), { status: 200, headers: { "Content-Type": "application/json" } });
  };

  try {
    const tok = await getQBToken(supabase);
    const base = Deno.env.get("QB_BASE_URL") || "https://quickbooks.api.intuit.com";
    let fetched = 0;
    for (const type of TYPES) {
      let start = 1;
      while (true) {
        const q = `SELECT * FROM ${type} WHERE TxnDate >= '${SINCE}' STARTPOSITION ${start} MAXRESULTS 500`;
        const res = await fetch(`${base}/v3/company/${tok.realm_id}/query?query=${encodeURIComponent(q)}&minorversion=75`, {
          headers: { Authorization: `Bearer ${tok.access_token}`, Accept: "application/json" },
        });
        if (!res.ok) return await finish({ ok: false, docs_fetched: fetched, error: `QuickBooks ${type} query said ${res.status}: ${(await res.text()).slice(0, 300)}` });
        const body = await res.json();
        const list: Loose[] = body?.QueryResponse?.[type] ?? [];
        if (list.length === 0) break;
        const docs = list.map((d) => ({
          qb_type: type, qb_id: d.Id, doc_number: d.DocNumber ?? null, txn_date: d.TxnDate ?? null,
          party_name: d.CustomerRef?.name ?? d.VendorRef?.name ?? null,
          party_id: d.CustomerRef?.value ?? d.VendorRef?.value ?? null,
          total: d.TotalAmt ?? null, balance: d.Balance ?? null, ...keysFrom(d, type), ...trackFrom(d), lines: linesFrom(d),
        }));
        for (let i = 0; i < docs.length; i += 250) {
          const { error } = await supabase.rpc("qb_docs_save", { p_docs: docs.slice(i, i + 250) });
          if (error) return await finish({ ok: false, docs_fetched: fetched, error: `Saving ${type} failed: ${error.message}` });
        }
        fetched += list.length;
        if (list.length < 500) break;
        start += 500;
      }
    }
    if (fetched === 0) return await finish({ ok: false, docs_fetched: 0, error: "QuickBooks returned no documents; not rebuilding the list." });

    // Inventory item counts (read-only). Saved to qb_items for the State of the Union report.
    let itemStart = 1;
    while (true) {
      const q = `SELECT * FROM Item WHERE Type = 'Inventory' STARTPOSITION ${itemStart} MAXRESULTS 500`;
      const res = await fetch(`${base}/v3/company/${tok.realm_id}/query?query=${encodeURIComponent(q)}&minorversion=75`, {
        headers: { Authorization: `Bearer ${tok.access_token}`, Accept: "application/json" },
      });
      if (!res.ok) return await finish({ ok: false, docs_fetched: fetched, error: `QuickBooks Item query said ${res.status}: ${(await res.text()).slice(0, 300)}` });
      const list: Loose[] = (await res.json())?.QueryResponse?.Item ?? [];
      if (list.length === 0) break;
      const rows = list.map((it) => ({
        qb_id: it.Id, name: it.Name, full_name: it.FullyQualifiedName ?? it.Name, item_type: it.Type, active: it.Active,
        qty_on_hand: it.QtyOnHand ?? 0, purchase_cost: it.PurchaseCost ?? null, unit_price: it.UnitPrice ?? null,
        qb_updated_at: it.MetaData?.LastUpdatedTime ?? null,
      }));
      const { error } = await supabase.rpc("qb_items_save", { p_items: rows });
      if (error) return await finish({ ok: false, docs_fetched: fetched, error: `Saving inventory items failed: ${error.message}` });
      if (list.length < 500) break;
      itemStart += 500;
    }

    const { data, error } = await supabase.rpc("qb_compare_run", { p_fetch_started: started });
    if (error) return await finish({ ok: false, docs_fetched: fetched, error: `Matching failed: ${error.message}` });
    return await finish({ ok: true, docs_fetched: fetched, orders_checked: data.orders_checked, mismatches: data.mismatches, error: null });
  } catch (err) {
    return await finish({ ok: false, error: String(err) });
  }
});
