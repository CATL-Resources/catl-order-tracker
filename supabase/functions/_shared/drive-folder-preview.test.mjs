import { describe, it, expect } from "vitest";
import { previewFolderLinks } from "./drive-folder-preview.mjs";
const order = { id: "unit-a", moly_contract_number: "12345", qb_po_doc_number: "0012345" };
const folder = { id: "fixture-a", name: "Contract 12345 - Example", mimeType: "application/vnd.google-apps.folder" };
const run = (orders = [order], folders = [folder], complete = true) =>
  previewFolderLinks(orders, [{ rootId: "root-a", complete, folders }], ["root-a"]);
describe("DOC-1 folder preview", () => {
  it("proposes an exact normalized existing folder", () => expect(run()[0]).toEqual({ orderId: "unit-a", status: "proposed", folderId: "fixture-a", folderUrl: "https://drive.google.com/drive/folders/fixture-a" }));
  it("does not match unrelated numbers", () => expect(run([order], [{ ...folder, name: "Invoice 12345" }])[0].status).toBe("missing_folder"));
  it("flags duplicate folders", () => expect(run([order], [folder, { ...folder, id: "fixture-b" }])[0].status).toBe("ambiguous_folder"));
  it("flags conflicting identifiers", () => expect(run([{ ...order, qb_po_doc_number: "12346" }])[0].status).toBe("identifier_conflict"));
  it("refuses incomplete listings", () => expect(run([order], [folder], false)[0].status).toBe("incomplete_scan"));
  it("does not replace existing links", () => expect(run([{ ...order, google_drive_folder_id: "old" }])[0].status).toBe("already_linked"));
  it("flags duplicate order claims", () => expect(run([order, { ...order, id: "unit-b" }])[0].status).toBe("ambiguous_order"));
  it("refuses folders already linked elsewhere", () => expect(run([order, { id: "unit-b", moly_contract_number: "12346", google_drive_folder_id: folder.id }])[0].status).toBe("folder_in_use"));
  it("ignores unapproved roots", () => expect(previewFolderLinks([order], [{ rootId: "root-a", complete: true, folders: [] }, { rootId: "other", complete: true, folders: [folder] }], ["root-a"])[0].status).toBe("missing_folder"));
});
