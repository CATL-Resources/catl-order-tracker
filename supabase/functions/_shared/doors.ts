// TITLE: Robot doors (SEC-0 S3, 2 Dec 2026)
// Every robot (edge function) calls exactly one door before doing anything else. CI (S4) fails a robot without one.
//
//   requireStaff(req)       the caller is signed in to catlapp.com AND on the staff list (public.is_staff()).
//   requireCronSecret(req)  the caller is one of our own schedules or database triggers: header x-robot-secret matches
//                           the secret kept in Supabase Vault ('robot_cron_secret'). The robot asks the database
//                           (public.robot_secret_ok) so the secret never leaves the database.
//   publicDoor(reason)      outsiders must reach this robot (QuickBooks/Google sign-in, email webhook, driver link).
//                           It checks nothing itself; the robot must do its own narrow check, written next to the call.
//
// A door never throws: a failed check is "not allowed". Each robot decides how a refusal looks (401, or HTTP 200
// { success: false } for robots the Hub calls, because supabase.functions.invoke hides non-200 bodies).
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.4";

export type Door = { allowed: true; who: string } | { allowed: false; why: string };

const url = () => Deno.env.get("SUPABASE_URL")!;

export async function requireStaff(req: Request): Promise<Door> {
  const auth = req.headers.get("Authorization") ?? "";
  if (!/^Bearer\s+\S+/i.test(auth)) return { allowed: false, why: "no sign-in" };
  try {
    const asUser = createClient(url(), Deno.env.get("SUPABASE_ANON_KEY")!, {
      global: { headers: { Authorization: auth } },
      auth: { persistSession: false },
    });
    const { data: who, error: whoErr } = await asUser.auth.getUser();
    if (whoErr || !who?.user) return { allowed: false, why: "sign-in not valid" };
    const { data: staff, error } = await asUser.rpc("is_staff");
    if (error || staff !== true) return { allowed: false, why: "not on the staff list" };
    return { allowed: true, who: who.user.email ?? "staff" };
  } catch (e) {
    // Any failure to check = not allowed. Logged so a broken check shows up in the robot's logs.
    console.error("[doors] requireStaff check failed:", String(e));
    return { allowed: false, why: "staff check failed" };
  }
}

export async function requireCronSecret(req: Request): Promise<Door> {
  const candidate = req.headers.get("x-robot-secret") ?? "";
  if (candidate.length < 32) return { allowed: false, why: "no robot secret" };
  try {
    const admin = createClient(url(), Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
    const { data, error } = await admin.rpc("robot_secret_ok", { candidate });
    if (error) {
      console.error("[doors] robot_secret_ok failed:", error.message);
      return { allowed: false, why: "secret check failed" };
    }
    return data === true ? { allowed: true, who: "schedule" } : { allowed: false, why: "wrong robot secret" };
  } catch (e) {
    // Any failure to check = not allowed. Logged so a broken check shows up in the robot's logs.
    console.error("[doors] requireCronSecret check failed:", String(e));
    return { allowed: false, why: "secret check failed" };
  }
}

// Marks a robot as public on purpose. The reason is the record of why; the robot's own narrow check follows it.
export function publicDoor(reason: string): Door {
  return { allowed: true, who: `public: ${reason}` };
}

// Standard refusals.
export const refuse401 = (headers: Record<string, string> = {}) =>
  new Response(JSON.stringify({ success: false, error: "not allowed" }), {
    status: 401,
    headers: { "Content-Type": "application/json", ...headers },
  });
// QuickBooks-facing robots always answer 200 (technical-learnings rule).
export const refuse200 = (headers: Record<string, string> = {}) =>
  new Response(JSON.stringify({ success: false, error: "not allowed" }), {
    status: 200,
    headers: { "Content-Type": "application/json", ...headers },
  });
