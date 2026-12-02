// Robot door check (SEC-0 S4): the rules in scripts/check-robot-doors.mjs, and the real robots folder.
import { checkRobot, checkFolder, stripComments } from "../../scripts/check-robot-doors.mjs";

const IMPORT = 'import { requireStaff } from "../_shared/doors.ts";\n';

describe("robot door check", () => {
  it("passes a robot that imports and calls a door", () => {
    expect(checkRobot("a", IMPORT + "Deno.serve(async (req) => { const d = await requireStaff(req); });")).toBeNull();
    expect(checkRobot("b", "import { publicDoor } from '../_shared/doors.ts'\npublicDoor('oauth callback');")).toBeNull();
    expect(checkRobot("c", "import { requireCronSecret } from '../_shared/doors.ts';\nawait requireCronSecret (req);")).toBeNull();
  });

  it("fails a robot with no index.ts", () => {
    expect(checkRobot("x", null)).toMatch(/no index\.ts/);
  });

  it("fails a robot that never calls a door", () => {
    expect(checkRobot("x", IMPORT + "Deno.serve(() => new Response('ok'));")).toMatch(/never calls a door/);
  });

  it("fails a robot whose door is only named in a comment", () => {
    expect(checkRobot("x", IMPORT + "// requireStaff(req) later\n/* publicDoor('x') */\nDeno.serve(() => new Response('ok'));")).toMatch(/never calls a door/);
  });

  it("fails a robot with a home-made door instead of the shared one", () => {
    expect(checkRobot("x", "function publicDoor(_r: string) {}\npublicDoor('x');")).toMatch(/does not import/);
  });

  it("keeps an https address that is inside a string", () => {
    expect(stripComments("const u = 'https://example.com'; // note")).toBe("const u = 'https://example.com'; ");
  });

  it("finds a door on every robot in this repo", () => {
    const { robots, problems } = checkFolder("supabase/functions");
    expect(robots.length).toBeGreaterThan(0);
    expect(problems).toEqual([]);
  });
});
