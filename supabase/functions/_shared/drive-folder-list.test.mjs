// DOC-1 Drive listing: read-only, every page, fails closed. Fake fetch, no network.
import { describe, it, expect } from "vitest";
import { listRootFolders, MAX_PAGES } from "./drive-folder-list.mjs";

const ROOT = "rootMoly000001";
const ok = body => ({ ok: true, status: 200, json: async () => body });
const fakeFetch = pages => {
  const calls = [];
  const fn = async (url, init) => { calls.push({ url, init }); const p = pages[calls.length - 1]; if (p instanceof Error) throw p; return p; };
  fn.calls = calls;
  return fn;
};
const f = id => ({ id, name: "Contract " + id, mimeType: "application/vnd.google-apps.folder" });

describe("listRootFolders", () => {
  it("reads every page and is complete", async () => {
    const fetch = fakeFetch([ok({ files: [f("a1")], nextPageToken: "p2" }), ok({ files: [f("a2")] })]);
    const r = await listRootFolders(fetch, "tok", ROOT);
    expect(r).toEqual({ rootId: ROOT, complete: true, folders: [f("a1"), f("a2")] });
    expect(fetch.calls).toHaveLength(2);
    expect(fetch.calls[1].url).toContain("pageToken=p2");
  });
  it("only ever sends GET (read-only)", async () => {
    const fetch = fakeFetch([ok({ files: [] })]);
    await listRootFolders(fetch, "tok", ROOT);
    expect(fetch.calls.every(c => c.init.method === "GET")).toBe(true);
    expect(new URL(fetch.calls[0].url).searchParams.get("q")).toContain(`'${ROOT}' in parents`);
  });
  it("a refused page = incomplete, keeps the reason", async () => {
    const r = await listRootFolders(fakeFetch([ok({ files: [f("a1")], nextPageToken: "p2" }), { ok: false, status: 403, json: async () => ({ error: { message: "nope" } }) }]), "tok", ROOT);
    expect(r.complete).toBe(false);
    expect(r.error).toContain("nope");
  });
  it("a network error = incomplete", async () => {
    const r = await listRootFolders(fakeFetch([new Error("reset")]), "tok", ROOT);
    expect(r).toMatchObject({ complete: false });
    expect(r.error).toContain("reset");
  });
  it("an answer without a file list = incomplete", async () => {
    expect((await listRootFolders(fakeFetch([ok({})]), "tok", ROOT)).complete).toBe(false);
  });
  it("Drive saying incompleteSearch = incomplete", async () => {
    expect((await listRootFolders(fakeFetch([ok({ files: [], incompleteSearch: true })]), "tok", ROOT)).complete).toBe(false);
  });
  it("endless pages stop at the cap = incomplete", async () => {
    const pages = Array.from({ length: MAX_PAGES + 1 }, () => ok({ files: [], nextPageToken: "again" }));
    const r = await listRootFolders(fakeFetch(pages), "tok", ROOT);
    expect(r).toMatchObject({ complete: false, error: `more than ${MAX_PAGES} pages` });
  });
  it("refuses a root id that could break the query, without calling Drive", async () => {
    const fetch = fakeFetch([]);
    expect((await listRootFolders(fetch, "tok", "x' or '1'='1")).complete).toBe(false);
    expect(fetch.calls).toHaveLength(0);
  });
  it("no token = incomplete, no call", async () => {
    const fetch = fakeFetch([]);
    expect((await listRootFolders(fetch, "", ROOT)).complete).toBe(false);
    expect(fetch.calls).toHaveLength(0);
  });
});
