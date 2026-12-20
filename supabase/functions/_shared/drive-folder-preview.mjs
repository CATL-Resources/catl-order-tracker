// TITLE: DOC-1 Drive folder link preview (pure logic, no network, no writes)
// Paperwork reconciliation piece DOC-1 (catl-hub docs/handoff/2026-12-20-doc-paperwork-reconciliation.md).
// Given the Hub's units (orders) and complete listings of the approved Drive roots, it PROPOSES one existing folder
// per unit, or says exactly why it cannot. It never creates, renames or links anything; it fails closed:
//   - only exact, normalized identifiers match (no "any 4-5 digit number in the name", the old robot's mistake);
//   - a unit only matches folders in roots approved for ITS manufacturer (a Daniels PO 1234 never meets Moly Contract 1234);
//   - a root whose listing is incomplete blocks every unit of that manufacturer (incomplete_scan), never "missing";
//   - two folders, two units, or two different numbers for one unit = flagged for a person, never picked.

export const FOLDER_MIME = "application/vnd.google-apps.folder";
const DRIVE_ID = /^[A-Za-z0-9_-]{10,}$/;

// Folder name rules per root. "contract": Moly's own naming, "Contract 46550 - CATL <name>" (checked 20 Dec 2026).
// A root with no known rule matches nothing (unknown_folder_naming) until a person confirms how its folders are named.
const NAME_RULES = {
  contract: /^Contract\s*#?\s*(\d{4,8})(?=\s|$|[-–—])/i,
};

// A contract number on its own: 4 to 8 digits, leading zeros ignored. Anything else = not a usable identifier.
export function normalizeContract(value) {
  if (typeof value !== "string" || !/^\d{4,8}$/.test(value.trim())) return null;
  return value.trim().replace(/^0+(?=\d)/, "");
}

// A QuickBooks PO number. Daniels/Rawhide POs carry a label after the number ("1234 - Name", "1234 Name"), so the
// leading number is the identifier. Dates ("1-23-26 Name"), words only, or 1-3 digits = no usable identifier.
export function poIdentifier(value) {
  if (value == null) return { key: null, usable: false };
  const text = String(value).trim();
  if (!text) return { key: null, usable: false };
  const exact = normalizeContract(text);
  if (exact) return { key: exact, usable: true };
  const lead = /^(\d{4,8})(?:\s*[-–—]\s*|\s+)(?=[A-Za-z])/.exec(text);
  return lead ? { key: normalizeContract(lead[1]), usable: true } : { key: null, usable: false };
}

// The identifiers a unit carries. Conflict = two usable numbers that differ, or a Moly contract number that is malformed.
export function unitIdentifier(order) {
  const moly = order.moly_contract_number;
  const hasMoly = moly != null && String(moly).trim() !== "";
  const molyKey = hasMoly ? normalizeContract(String(moly)) : null;
  const po = poIdentifier(order.qb_po_doc_number);
  if (hasMoly && !molyKey) return { status: "identifier_conflict", detail: "contract number is not 4-8 digits" };
  const keys = [...new Set([molyKey, po.key].filter(Boolean))];
  if (keys.length > 1) return { status: "identifier_conflict", detail: "contract number and PO number differ" };
  if (!keys.length) {
    return { status: "missing_identifier", detail: order.qb_po_doc_number ? "PO number has no usable contract number" : "no contract or PO number" };
  }
  return { key: keys[0] };
}

// roots: [{ id, label, manufacturerId, naming: "contract" | null }] — the server-approved list.
// listings: [{ rootId, complete: boolean, folders: [{ id, name, mimeType, trashed }] }]
// orders: [{ id, manufacturer_id, moly_contract_number, qb_po_doc_number, google_drive_folder_id, google_drive_folder_url }]
export function previewFolderLinks(orders, listings, roots) {
  const approved = new Map(roots.filter(r => r && DRIVE_ID.test(r.id)).map(r => [r.id, r]));

  // Per manufacturer: which roots, whether every one was listed exactly once and completely, and a folder index.
  const byMaker = new Map();
  for (const root of approved.values()) {
    if (!byMaker.has(root.manufacturerId)) byMaker.set(root.manufacturerId, { roots: [], complete: true, named: false, index: new Map() });
    const maker = byMaker.get(root.manufacturerId);
    maker.roots.push(root);
    const rule = NAME_RULES[root.naming];
    if (rule) maker.named = true;
    const lists = listings.filter(l => l.rootId === root.id);
    if (lists.length !== 1 || lists[0].complete !== true || !Array.isArray(lists[0].folders)) { maker.complete = false; continue; }
    if (!rule) continue;
    for (const folder of lists[0].folders) {
      if (!folder || folder.trashed || folder.mimeType !== FOLDER_MIME || !DRIVE_ID.test(String(folder.id))) continue;
      const m = rule.exec(String(folder.name ?? ""));
      const key = m && normalizeContract(m[1]);
      if (!key) continue;
      if (!maker.index.has(key)) maker.index.set(key, new Map());
      maker.index.get(key).set(folder.id, { id: folder.id, name: folder.name, root: root.label });
    }
  }

  // How many units claim each (manufacturer, number), and which folders are already linked to some unit.
  const ids = new Map(orders.map(o => [o.id, unitIdentifier(o)]));
  const claims = new Map();
  for (const o of orders) {
    const key = ids.get(o.id).key;
    if (!key) continue;
    const k = o.manufacturer_id + "|" + key;
    claims.set(k, (claims.get(k) || 0) + 1);
  }
  const occupied = new Set();
  for (const o of orders) {
    if (o.google_drive_folder_id) occupied.add(o.google_drive_folder_id);
    const fromUrl = /\/folders\/([A-Za-z0-9_-]+)/.exec(o.google_drive_folder_url || "");
    if (fromUrl) occupied.add(fromUrl[1]);
  }

  return orders.map(order => {
    const id = ids.get(order.id);
    const out = (status, extra = {}) => ({ orderId: order.id, contract: id.key ?? null, status, ...extra });
    if (order.google_drive_folder_id || order.google_drive_folder_url) return out("already_linked");
    if (id.status) return out(id.status, { detail: id.detail });
    const maker = byMaker.get(order.manufacturer_id);
    if (!maker) return out("no_approved_root");
    if (!maker.complete) return out("incomplete_scan");
    if (!maker.named) return out("unknown_folder_naming");
    if (claims.get(order.manufacturer_id + "|" + id.key) !== 1) return out("ambiguous_order", { detail: "another unit has the same number" });
    const candidates = [...(maker.index.get(id.key)?.values() || [])];
    if (!candidates.length) return out("missing_folder");
    if (candidates.length > 1) return out("ambiguous_folder", { candidates });
    const folder = candidates[0];
    if (occupied.has(folder.id)) return out("folder_in_use", { candidates });
    return out("proposed", {
      folderId: folder.id, folderName: folder.name, root: folder.root,
      folderUrl: "https://drive.google.com/drive/folders/" + folder.id,
    });
  });
}

// Counts per status, for the robot's summary line.
export function summarize(rows) {
  const counts = {};
  for (const r of rows) counts[r.status] = (counts[r.status] || 0) + 1;
  return counts;
}
