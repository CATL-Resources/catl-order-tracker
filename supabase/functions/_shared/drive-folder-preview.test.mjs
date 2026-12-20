// DOC-1 folder preview rules. Synthetic fixtures only: invented ids, numbers and names (this repo is public).
import { describe, it, expect } from "vitest";
import { previewFolderLinks, poIdentifier, unitIdentifier, normalizeContract, summarize, FOLDER_MIME } from "./drive-folder-preview.mjs";

const MOLY = "maker-moly", DANIELS = "maker-daniels";
const ROOTS = [
  { id: "rootMoly000001", label: "MOLY A", manufacturerId: MOLY, naming: "contract" },
  { id: "rootMoly000002", label: "MOLY B", manufacturerId: MOLY, naming: "contract" },
  { id: "rootDaniels001", label: "DANIELS", manufacturerId: DANIELS, naming: null },
];
const unit = (over = {}) => ({ id: "unit-a", manufacturer_id: MOLY, moly_contract_number: "90001", qb_po_doc_number: "90001", ...over });
const folder = (over = {}) => ({ id: "folderAAAA0001", name: "Contract 90001 - Example A", mimeType: FOLDER_MIME, ...over });
const lists = (a = [folder()], b = [], opts = {}) => [
  { rootId: "rootMoly000001", complete: opts.aComplete ?? true, folders: a },
  { rootId: "rootMoly000002", complete: opts.bComplete ?? true, folders: b },
  { rootId: "rootDaniels001", complete: true, folders: [] },
];
const run = (orders = [unit()], l = lists(), roots = ROOTS) => previewFolderLinks(orders, l, roots);

describe("DOC-1 required fixtures (handoff)", () => {
  it("existing folder: proposes the one exact match", () => {
    expect(run()[0]).toEqual({
      orderId: "unit-a", contract: "90001", status: "proposed", folderId: "folderAAAA0001",
      folderName: "Contract 90001 - Example A", root: "MOLY A", folderUrl: "https://drive.google.com/drive/folders/folderAAAA0001",
    });
  });
  it("missing folder: says missing, proposes nothing", () => {
    const r = run([unit()], lists([]))[0];
    expect(r.status).toBe("missing_folder");
    expect(r.folderId).toBeUndefined();
  });
  it("duplicate folders, same root: flagged with both candidates, none picked", () => {
    const r = run([unit()], lists([folder(), folder({ id: "folderAAAA0002", name: "Contract 90001 copy" })]))[0];
    expect(r.status).toBe("ambiguous_folder");
    expect(r.candidates.map(c => c.id).sort()).toEqual(["folderAAAA0001", "folderAAAA0002"]);
  });
  it("duplicate folders across two approved roots: flagged", () => {
    expect(run([unit()], lists([folder()], [folder({ id: "folderBBBB0001" })]))[0].status).toBe("ambiguous_folder");
  });
  it("conflicting identifiers: contract and PO numbers differ", () => {
    expect(run([unit({ qb_po_doc_number: "90002" })])[0]).toMatchObject({ status: "identifier_conflict", detail: "contract number and PO number differ" });
  });
  it("conflicting identifiers: malformed contract number", () => {
    expect(run([unit({ moly_contract_number: "9000A" })])[0].status).toBe("identifier_conflict");
  });
});

describe("DOC-1 fail-closed rules", () => {
  it("does not match a number that is not the folder's contract number", () => {
    expect(run([unit()], lists([folder({ name: "Invoice 90001" })]))[0].status).toBe("missing_folder");
    expect(run([unit()], lists([folder({ name: "Contract 900011 - Example" })]))[0].status).toBe("missing_folder");
  });
  it("leading zeros and 'Contract #' still match exactly", () => {
    expect(run([unit({ moly_contract_number: "0090001", qb_po_doc_number: null })], lists([folder({ name: "Contract #90001" })]))[0].status).toBe("proposed");
  });
  it("one incomplete root blocks the whole manufacturer (never reports missing)", () => {
    expect(run([unit()], lists([folder()], [], { bComplete: false }))[0].status).toBe("incomplete_scan");
  });
  it("a root listed twice counts as incomplete", () => {
    expect(run([unit()], [...lists(), { rootId: "rootMoly000001", complete: true, folders: [] }])[0].status).toBe("incomplete_scan");
  });
  it("a root not listed at all counts as incomplete", () => {
    expect(run([unit()], lists().slice(0, 1))[0].status).toBe("incomplete_scan");
  });
  it("never replaces an existing link (id or url)", () => {
    expect(run([unit({ google_drive_folder_id: "oldFolder00001" })])[0].status).toBe("already_linked");
    expect(run([unit({ google_drive_folder_url: "https://drive.google.com/drive/folders/oldFolder00001" })])[0].status).toBe("already_linked");
  });
  it("two units with the same number: both flagged", () => {
    const r = run([unit(), unit({ id: "unit-b" })]);
    expect(r.map(x => x.status)).toEqual(["ambiguous_order", "ambiguous_order"]);
  });
  it("folder already linked to another unit (by id or by url): refused", () => {
    expect(run([unit(), unit({ id: "unit-b", moly_contract_number: "90009", qb_po_doc_number: null, google_drive_folder_id: "folderAAAA0001" })])[0].status).toBe("folder_in_use");
    expect(run([unit(), unit({ id: "unit-b", moly_contract_number: "90009", qb_po_doc_number: null, google_drive_folder_url: "https://drive.google.com/drive/folders/folderAAAA0001?usp=x" })])[0].status).toBe("folder_in_use");
  });
  it("ignores folders in roots that are not approved", () => {
    expect(run([unit()], [...lists([]), { rootId: "rootOther00001", complete: true, folders: [folder()] }])[0].status).toBe("missing_folder");
  });
  it("ignores trashed items, non-folders and bad ids", () => {
    const junk = [folder({ trashed: true }), folder({ id: "fileAAAAA00001", mimeType: "application/pdf" }), folder({ id: "bad id/../x" })];
    expect(run([unit()], lists(junk))[0].status).toBe("missing_folder");
  });
  it("manufacturer scoping: a Daniels unit never meets a Moly folder with the same number", () => {
    const d = unit({ id: "unit-d", manufacturer_id: DANIELS, moly_contract_number: null, qb_po_doc_number: "90001 - Example" });
    expect(run([d])[0].status).toBe("unknown_folder_naming");
  });
  it("same number at two manufacturers is not an ambiguous order", () => {
    const d = unit({ id: "unit-d", manufacturer_id: DANIELS, moly_contract_number: null, qb_po_doc_number: "90001 - Example" });
    expect(run([unit(), d])[0].status).toBe("proposed");
  });
  it("manufacturer with no approved root", () => {
    expect(run([unit({ manufacturer_id: "maker-other" })])[0].status).toBe("no_approved_root");
  });
  it("no identifiers at all", () => {
    expect(run([unit({ moly_contract_number: null, qb_po_doc_number: null })])[0]).toMatchObject({ status: "missing_identifier", detail: "no contract or PO number" });
  });
  it("PO number with no usable number is missing, not a conflict", () => {
    expect(run([unit({ moly_contract_number: null, qb_po_doc_number: "1-23-26 Example" })])[0]).toMatchObject({ status: "missing_identifier", detail: "PO number has no usable contract number" });
  });
  it("PO-only Moly unit still matches", () => {
    expect(run([unit({ moly_contract_number: null })])[0].status).toBe("proposed");
  });
});

describe("identifier parsing", () => {
  it("normalizeContract", () => {
    expect(normalizeContract(" 090001 ")).toBe("90001");
    expect(normalizeContract("123")).toBeNull();
    expect(normalizeContract("123456789")).toBeNull();
    expect(normalizeContract(90001)).toBeNull();
  });
  it("PO numbers with a label after the number (Daniels/Rawhide shape)", () => {
    for (const s of ["4321 - Example", "4321- Example", "4321 Example Ranch", "4321 - E. Example", "4321 – Example"]) {
      expect(poIdentifier(s)).toEqual({ key: "4321", usable: true });
    }
  });
  it("PO numbers that are not identifiers", () => {
    for (const s of ["1-23-26 Example", "12-26 Example Thing", "Example", "7", "12", "", null, "4321Example"]) {
      expect(poIdentifier(s).usable).toBe(false);
    }
  });
  it("unitIdentifier agrees when both numbers normalize the same", () => {
    expect(unitIdentifier({ moly_contract_number: "90001", qb_po_doc_number: "090001" })).toEqual({ key: "90001" });
  });
  it("summarize counts statuses", () => {
    expect(summarize([{ status: "proposed" }, { status: "proposed" }, { status: "missing_folder" }])).toEqual({ proposed: 2, missing_folder: 1 });
  });
});
