// TITLE: Drive Folder Preview (DOC-1) - Which Existing Drive Folder Belongs to Each Unit
// Paperwork reconciliation DOC-1 (catl-hub docs/handoff/2026-12-20-doc-paperwork-reconciliation.md).
// PREVIEW ONLY. It reads the Hub's units (orders) and lists the approved Drive roots, then answers, per unit, which
// one existing folder it would link, or why it cannot. It writes NOTHING: no orders update, no folder created, and
// not even the renewed Google sign-in (renewed in memory only; drive-watch-memos keeps google_tokens fresh).
// Linking for real is a later, separately approved step (release authorization), not this robot.
// Door: staff only (Hub button in DOC-4, or a staff session). Always HTTP 200 { success } (Hub invoke rule).
// Matching rules + tests: _shared/drive-folder-preview.mjs, _shared/drive-folder-preview.test.mjs and drive-folder-list.test.mjs.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.4";
import { requireStaff, refuse200 } from "../_shared/doors.ts";
import { previewFolderLinks, summarize } from "../_shared/drive-folder-preview.mjs";
import { listRootFolders } from "../_shared/drive-folder-list.mjs";

const MOLY = "b5cf513b-c38b-443e-bd13-8b2e79e1ccb6";
const DANIELS = "15e8fe09-0653-4282-ad34-1c9c24eb0f59";
const RAWHIDE = "6bd9b7c0-c4e7-4d8b-be06-e1f2271fe12a";
const MJE = "b5163075-9b86-42b9-a7bb-aae43159e420";

// The approved roots (Tim's manufacturer folders, from the retired drive-link-existing-only robot). Folder ids are
// not secrets: reading them needs Tim's Google sign-in. naming = how folders inside are named; null = not confirmed
// yet, so nothing in that root is matched (unknown_folder_naming) until a person confirms the pattern.
const ROOTS = [
  { id: "1XbMvfvbnR0PgOUeXqY0JCuHwqBwgOxrX", label: "SILENCER 2026", manufacturerId: MOLY, naming: "contract" },
  { id: "1GW2IZELTNmBNup9qdoKZqdBnDc6Z-Mn6", label: "SILENCER 2025", manufacturerId: MOLY, naming: "contract" },
  { id: "1vXPiyREiR1Bwvuy8SJKRndJUSVyHY592", label: "Daniels 2026", manufacturerId: DANIELS, naming: null },
  { id: "1MevH9MCkq15jxRcIsKlztb6bUCI_H8si", label: "DANIELS 2025", manufacturerId: DANIELS, naming: null },
  { id: "1V8WzsJapJuwzg3GEmIhqqn2gt9uHN7c7", label: "RAWHIDE", manufacturerId: RAWHIDE, naming: null },
  { id: "1oX4G4SMtRgYivBIVDv_AlvNyQEJ9MsXZ", label: "MJE", manufacturerId: MJE, naming: null },
];

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};
const reply = (body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), { status: 200, headers: { ...cors, "Content-Type": "application/json" } });

type Listing = { rootId: string; complete: boolean; folders: { id: string; name: string; mimeType: string; trashed?: boolean }[]; error?: string };
type TokenRow = { access_token: string | null; refresh_token: string | null; access_token_expires_at: string | null };

// Renew Tim's Drive sign-in in memory only. Nothing is saved, so this robot stays read-only.
async function accessToken(row: TokenRow): Promise<string> {
  if (row.access_token && new Date(row.access_token_expires_at || 0) > new Date(Date.now() + 60_000)) return row.access_token;
  const cid = Deno.env.get("GOOGLE_CLIENT_ID"), cs = Deno.env.get("GOOGLE_CLIENT_SECRET");
  if (!cid || !cs) throw new Error("GOOGLE_CLIENT_ID/SECRET not set");
  if (!row.refresh_token) throw new Error("Tim's Google sign-in has no refresh token");
  const r = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ client_id: cid, client_secret: cs, refresh_token: row.refresh_token, grant_type: "refresh_token" }),
  });
  const j = await r.json();
  if (!j.access_token) throw new Error("Google sign-in renewal failed (" + (j.error_description || j.error || r.status) + ")");
  return j.access_token;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  const door = await requireStaff(req);
  if (!door.allowed) return refuse200(cors);

  try {
    const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });

    const { data: orders, error: ordersErr } = await db
      .from("orders")
      .select("id, manufacturer_id, moly_contract_number, qb_po_doc_number, google_drive_folder_id, google_drive_folder_url")
      .is("archived_at", null);
    if (ordersErr) return reply({ success: false, error: "Could not read units: " + ordersErr.message });
    if (!orders) return reply({ success: false, error: "Could not read units: empty answer" });

    const { data: tok, error: tokErr } = await db
      .from("google_tokens")
      .select("access_token, refresh_token, access_token_expires_at")
      .order("updated_at", { ascending: false })
      .limit(1)
      .maybeSingle();
    if (tokErr) return reply({ success: false, error: "Could not read Tim's Google sign-in: " + tokErr.message });
    if (!tok) return reply({ success: false, error: "Tim's Google sign-in is missing" });

    const token = await accessToken(tok as TokenRow);
    const listings: Listing[] = [];
    for (const root of ROOTS) listings.push(await listRootFolders(fetch, token, root.id));

    const rows = previewFolderLinks(orders, listings, ROOTS);
    const roots = ROOTS.map((r) => {
      const l = listings.find((x) => x.rootId === r.id);
      return { label: r.label, complete: l?.complete === true, folders: l?.folders.length ?? 0, naming: r.naming, error: l?.error ?? null };
    });
    console.log("[drive-folder-preview]", door.who, JSON.stringify(summarize(rows)));
    return reply({
      success: true,
      preview_only: true,
      scanned_at: new Date().toISOString(),
      units: rows.length,
      counts: summarize(rows),
      roots,
      rows,
    });
  } catch (e) {
    console.error("[drive-folder-preview] failed:", String(e));
    return reply({ success: false, error: String(e) });
  }
});
