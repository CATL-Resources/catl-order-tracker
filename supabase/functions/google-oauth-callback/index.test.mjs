// @vitest-environment node
// Runs the real robot against a stand-in Google and database: what each sign-in may save, and where the person lands. Every address is invented.
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { build } from "esbuild";
import { afterAll, beforeAll, beforeEach, describe, expect, it, vi } from "vitest";

const here = new URL("./", import.meta.url);
let handler, saved, google, staff;

function table(name) {
  let verb = "select", row = null, not = null;
  const q = {
    select: () => q, eq: () => q, not: () => q, ilike: () => q, neq: (_c, v) => { not = v; return q; }, single: () => q,
    maybeSingle: async () => ({ data: staff ? { email: "x" } : null, error: null }),
    insert: (r) => { verb = "insert"; row = r; return q; }, delete: () => { verb = "delete"; return q; },
    then: (ok) => {
      saved[name] ??= [];
      if (verb === "insert") { row = { id: `n${saved[name].length}`, ...row }; saved[name].push(row); }
      if (verb === "delete") saved[name] = not ? saved[name].filter((r) => r.id === not) : [];
      return Promise.resolve({ data: row, error: null }).then(ok);
    },
  };
  return q;
}
const get = (q) => handler(new Request(`https://robot.test/?${q}`));
const land = async (state) => (await get(`action=callback&code=c&state=${state}`)).headers.get("location");

beforeAll(async () => {
  const out = await build({
    entryPoints: [fileURLToPath(new URL("index.ts", here))], bundle: true, write: false, format: "esm", platform: "node",
    plugins: [{ name: "deno-imports", setup(b) {
      b.onResolve({ filter: /^(jsr:|https:)|_shared\/doors/ }, (a) => ({ path: a.path, namespace: "fake" }));
      b.onLoad({ filter: /.*/, namespace: "fake" }, (a) => ({ contents: a.path.includes("supabase-js") ? "export const createClient = () => ({ from: globalThis.__table })" : "export const publicDoor = () => {}, requireStaff = async () => ({ allowed: false })" }));
    } }],
  });
  globalThis.__table = table;
  vi.stubGlobal("Deno", { env: { get: () => "x" }, serve: (h) => { handler = h; } });
  vi.stubGlobal("fetch", async (url) => {
    const u = String(url), say = (b, status = 200) => new Response(JSON.stringify(b), { status });
    if (u.includes("/token")) return say({ access_token: "a", refresh_token: google.lasting ? "r" : undefined, expires_in: 3600 });
    if (u.includes("userinfo")) return say({ email: "Staff@Example.com" });
    if (u.includes("/calendar/v3/")) return say(google.calendar === 200 ? { items: [] } : { error: { status: "PERMISSION_DENIED", details: [{ reason: google.why }] } }, google.calendar);
    return say({});
  });
  const dir = mkdtempSync(fileURLToPath(new URL("../../../node_modules/.robot-", here))), file = `${dir}/robot.mjs`;
  writeFileSync(file, out.outputFiles[0].text);
  await import(/* @vite-ignore */ file);
  rmSync(dir, { recursive: true });
});
afterAll(() => vi.unstubAllGlobals());
beforeEach(() => { saved = { google_tokens: [{ id: "tim" }], google_tokens_calendar: [{ id: "old" }] }; google = { lasting: true, calendar: 200 }; staff = true; });

describe("the Equipment calendar sign-in", () => {
  it("asks Google to read calendar events and nothing more", async () => {
    const u = new URL((await (await get("action=auth_url&purpose=calendar")).json()).authUrl);
    expect(u.searchParams.get("scope")).toBe("https://www.googleapis.com/auth/calendar.events.readonly https://www.googleapis.com/auth/userinfo.email");
    expect(u.searchParams.get("state")).toBe("calendar");
  });
  it("saves the new one, clears the old one, and leaves Tim's Gmail and Drive sign-in alone", async () => {
    expect(await land("calendar")).toBe("https://catlapp.com/equipment/rentals?calendar=connected");
    expect(saved.google_tokens_calendar).toMatchObject([{ account_email: "staff@example.com", refresh_token: "r" }]);
    expect(saved.google_tokens).toEqual([{ id: "tim" }]);
  });
  it.each([
    ["cannot-see", { calendar: 404 }], ["not-enabled", { calendar: 403, why: "accessNotConfigured" }], ["no-lasting-signin", { lasting: false }],
  ])("%s: the working sign-in stays", async (word, how) => {
    Object.assign(google, how);
    expect(await land("calendar")).toBe(`https://catlapp.com/equipment/rentals?calendar=${word}`);
    expect(saved.google_tokens_calendar).toEqual([{ id: "old" }]);
  });
  it("refuses an account that is not staff, and Cancel goes back to Rentals", async () => {
    expect((await get("action=callback&error=access_denied&state=calendar")).headers.get("location")).toMatch(/calendar=cancelled/);
    staff = false;
    expect((await get("action=callback&code=c&state=calendar")).status).toBe(403);
    expect(saved.google_tokens_calendar).toEqual([{ id: "old" }]);
  });
});
it("the first sign-in still goes where it always did", async () => {
  await get("action=callback&code=c");
  expect(saved.google_tokens).toMatchObject([{ account_email: "Staff@Example.com" }]);
  expect(saved.google_tokens_calendar).toEqual([{ id: "old" }]);
});
