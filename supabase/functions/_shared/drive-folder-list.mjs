// TITLE: DOC-1 Drive folder listing (read-only)
// Lists the direct subfolders of one approved Drive root, every page. Read-only: GET files.list only.
// Fails closed: any error, bad page, or too many pages returns complete: false with the reason, so the preview
// reports "incomplete_scan" instead of "missing_folder" (the retired drive-link-existing-only robot just stopped
// on an error page and treated the rest as missing).
// fetchFn is injected so tests run with no network.

const DRIVE_ID = /^[A-Za-z0-9_-]{10,}$/;
export const MAX_PAGES = 50; // 50 x 1000 folders per root is far past anything CATL has; more = something is wrong.

export async function listRootFolders(fetchFn, accessToken, rootId) {
  if (!DRIVE_ID.test(String(rootId))) return { rootId, complete: false, folders: [], error: "root id is not a Drive id" };
  if (!accessToken) return { rootId, complete: false, folders: [], error: "no Google access token" };
  const folders = [];
  let pageToken = "";
  for (let page = 0; page < MAX_PAGES; page++) {
    const params = new URLSearchParams({
      q: `'${rootId}' in parents and mimeType='application/vnd.google-apps.folder' and trashed=false`,
      fields: "nextPageToken,incompleteSearch,files(id,name,mimeType,trashed)",
      pageSize: "1000",
      supportsAllDrives: "true",
      includeItemsFromAllDrives: "true",
    });
    if (pageToken) params.set("pageToken", pageToken);
    let res, body;
    try {
      res = await fetchFn("https://www.googleapis.com/drive/v3/files?" + params.toString(), {
        method: "GET",
        headers: { Authorization: `Bearer ${accessToken}` },
      });
      body = await res.json();
    } catch (e) {
      return { rootId, complete: false, folders, error: "Drive request failed: " + String(e) };
    }
    if (!res.ok) {
      const why = body?.error?.message || `HTTP ${res.status}`;
      return { rootId, complete: false, folders, error: "Drive refused the listing: " + why };
    }
    if (!body || !Array.isArray(body.files)) return { rootId, complete: false, folders, error: "Drive answer had no file list" };
    if (body.incompleteSearch === true) return { rootId, complete: false, folders, error: "Drive said the search was incomplete" };
    folders.push(...body.files);
    pageToken = typeof body.nextPageToken === "string" ? body.nextPageToken : "";
    if (!pageToken) return { rootId, complete: true, folders };
  }
  return { rootId, complete: false, folders, error: `more than ${MAX_PAGES} pages` };
}
