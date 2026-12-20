// Pure DOC-1 preview logic. No network, database writes or folder creation.
// Callers must supply complete listings of server-approved roots.
export function normalizeContract(value) {
  if (typeof value !== "string" || !/^\d{4,8}$/.test(value.trim())) return null;
  return value.trim().replace(/^0+(?=\d)/, "");
}

export function previewFolderLinks(orders, listings, approvedRoots) {
  const roots = new Set(approvedRoots);
  const complete = roots.size > 0 && [...roots].every(root =>
    listings.filter(list => list.rootId === root).length === 1 &&
    listings.some(list => list.rootId === root && list.complete === true));
  const index = new Map();
  for (const list of listings) {
    if (!roots.has(list.rootId)) continue;
    for (const folder of list.folders) {
      if (folder.trashed || folder.mimeType !== "application/vnd.google-apps.folder" ||
          !/^[A-Za-z0-9_-]+$/.test(folder.id)) continue;
      const match = /^Contract\s+(\d{4,8})(?=\s|$|[-–—])/i.exec(folder.name);
      const key = match && normalizeContract(match[1]);
      if (!key) continue;
      if (!index.has(key)) index.set(key, new Map());
      index.get(key).set(folder.id, folder);
    }
  }
  const identifiers = order => [order.moly_contract_number, order.qb_po_doc_number]
    .filter(value => value != null && value !== "").map(normalizeContract);
  const claims = new Map();
  for (const order of orders) {
    for (const key of new Set(identifiers(order).filter(Boolean))) {
      claims.set(key, (claims.get(key) || 0) + 1);
    }
  }
  const occupied = new Set(orders.map(order => order.google_drive_folder_id).filter(Boolean));
  return orders.map(order => {
    const result = status => ({ orderId: order.id, status });
    if (order.google_drive_folder_id || order.google_drive_folder_url) return result("already_linked");
    if (!complete) return result("incomplete_scan");
    const keys = identifiers(order);
    if (!keys.length) return result("missing_identifier");
    if (keys.includes(null) || new Set(keys).size !== 1) return result("identifier_conflict");
    const key = keys[0];
    if (claims.get(key) !== 1) return result("ambiguous_order");
    const candidates = [...(index.get(key)?.values() || [])];
    if (!candidates.length) return result("missing_folder");
    if (candidates.length !== 1) return result("ambiguous_folder");
    const folder = candidates[0];
    if (occupied.has(folder.id)) return result("folder_in_use");
    return { ...result("proposed"), folderId: folder.id,
      folderUrl: "https://drive.google.com/drive/folders/" + folder.id };
  });
}
