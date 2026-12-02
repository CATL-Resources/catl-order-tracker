// TITLE: Email CATL When A Website Lead Comes In
// Called by the database right after a row is added to web_leads (trigger web_leads_notify).
// Sends to the shared equipment@ inbox (a Google group), from a website@ address.
// Only ever emails CATL's own address, and only once per lead.
// A failed send returns status 500 and logs an error, so failures are visible.
// Source brought into git 2 Dec 2026 (SEC-0 S3) from the live copy (version 7); before that it lived only in Supabase.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.4";
import { requireCronSecret, refuse401 } from "../_shared/doors.ts";

const TO = ["equipment@catlresources.com"];
const FROM = "CATL Website <website@catlresources.com>";
const money = (n: unknown) => "$" + Number(n ?? 0).toLocaleString("en-US", { maximumFractionDigits: 2 });

Deno.serve(async (req: Request) => {
  // Door (SEC-0 S3): only the web_leads_notify trigger may call this (header x-robot-secret, checked against Vault).
  const door = await requireCronSecret(req);
  if (!door.allowed) { console.warn("[notify-web-lead] refused:", door.why); return refuse401(); }

  const reply = (status: number, payload: Record<string, unknown>) => {
    if (status >= 400) console.error("[notify-web-lead] FAILED", JSON.stringify(payload));
    return new Response(JSON.stringify(payload), { status, headers: { "Content-Type": "application/json" } });
  };
  try {
    const { id } = await req.json().catch(() => ({}));
    if (!id || typeof id !== "string") return reply(400, { success: false, error: "Missing lead id" });

    const supabase = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);
    const { data: lead, error } = await supabase.from("web_leads").select("*").eq("id", id).single();
    if (error || !lead) return reply(404, { success: false, error: "Lead not found", id });
    if (lead.emailed) return reply(200, { success: true, skipped: "already emailed" });

    const resendKey = Deno.env.get("RESEND_API_KEY");
    if (!resendKey) return reply(500, { success: false, error: "RESEND_API_KEY is not set" });

    const isWorksheet = lead.source === "silencer-worksheet";
    const build = lead.build_json ?? {};
    const lines = Array.isArray(build.lines)
      ? build.lines.map((l: { item?: string; name?: string; price?: unknown }) => `  - ${l.item ?? l.name}: ${money(l.price)}`).join("\n")
      : "";
    const where = [lead.city, lead.state].filter(Boolean).join(", ") || "-";
    const text =
`${isWorksheet ? "New SILENCER chute worksheet from the website." : `New website request: ${lead.equipment_interest ?? "General Question"}.`}

Name: ${lead.name}
Phone: ${lead.phone ?? "-"}
Email: ${lead.email ?? "-"}
Location: ${where}
${isWorksheet ? `Estimated on: ${build.estimated_on ?? "-"}\n` : ""}${lead.message ? `\n${lead.message}\n` : ""}${lines ? `\nBuild:\n${lines}\n\nEquipment: ${money(build.equipment)}\nFreight: ${money(build.freight)}\nSales tax (${build.tax_rate ?? 0}%): ${money(build.tax)}\nEstimated total: ${money(lead.estimated_total)}\n\nThis is the customer's own estimate from the worksheet, not a written quote.\n` : ""}
Reply to this email to write back to the customer.
Lead saved in the Equipment Manager (id ${lead.id}).`;

    const subject = isWorksheet
      ? `SILENCER worksheet: ${lead.name}${lead.estimated_total ? " - " + money(lead.estimated_total) : ""}`
      : `Website: ${lead.equipment_interest ?? "General Question"} - ${lead.name}`;

    const res = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: { "Authorization": `Bearer ${resendKey}`, "Content-Type": "application/json" },
      body: JSON.stringify({ from: FROM, to: TO, reply_to: lead.email ? [lead.email] : undefined, subject, text }),
    });
    const body = (await res.text()).slice(0, 300);
    if (!res.ok) return reply(500, { success: false, error: `Email service said ${res.status}: ${body}`, id });

    const { error: markErr } = await supabase.from("web_leads").update({ emailed: true }).eq("id", id);
    if (markErr) return reply(500, { success: false, error: "Sent, but could not mark the lead emailed: " + markErr.message, id });
    console.log("[notify-web-lead] sent", id, body);
    return reply(200, { success: true, emailed: true, resend: body });
  } catch (err) {
    return reply(500, { success: false, error: String(err) });
  }
});
