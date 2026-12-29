import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";
import { publicDoor, requireStaff } from "../_shared/doors.ts";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SUPABASE_SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const GOOGLE_CLIENT_ID = Deno.env.get("GOOGLE_CLIENT_ID") || "";
const GOOGLE_CLIENT_SECRET = Deno.env.get("GOOGLE_CLIENT_SECRET") || "";

const supabase = createClient(SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY);

const SCOPES = [
  "https://www.googleapis.com/auth/gmail.readonly",
  "https://www.googleapis.com/auth/drive",
  "https://www.googleapis.com/auth/userinfo.email",
  "https://www.googleapis.com/auth/userinfo.profile",
].join(" ");

const GSC_SCOPES = [
  "https://www.googleapis.com/auth/webmasters.readonly",
  "https://www.googleapis.com/auth/userinfo.email",
].join(" ");

// purpose=compose (2026-12-01): a SEPARATE sign-in that lets the Hub put reply DRAFTS in Tim's Gmail
// ("Put in Tim's Drafts" on a lead). Stored in google_tokens_compose; it never replaces google_tokens
// (Tim's read-only Gmail + Drive sign-in used by the scanning robots). Only Tim's account is accepted.
const COMPOSE_SCOPES = [
  "https://www.googleapis.com/auth/gmail.compose",
  "https://www.googleapis.com/auth/userinfo.email",
].join(" ");
const COMPOSE_ACCOUNT = "timselect@gmail.com";

// purpose=calendar (2026-12-29, Tim's request 8): a SEPARATE read-only sign-in for the Hub's Rentals page. Stored in
// google_tokens_calendar; it never replaces another sign-in. Any staff Google account works that can open the Equipment calendar.
const CALENDAR_SCOPES = [
  "https://www.googleapis.com/auth/calendar.events.readonly",
  "https://www.googleapis.com/auth/userinfo.email",
].join(" ");
const EQUIPMENT_CALENDAR = "ji86754fscva49h1hblkgotpeo@group.calendar.google.com";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { headers: corsHeaders });
  // Door (SEC-0 S3): public on purpose. "auth_url" only builds a Google sign-in link (the Hub fetches it without a
  // login), and Google sends the browser to "callback". The callback saves ONLY a Google account on the staff list
  // (auth_allowed_emails), so nobody can swap their own Google account in for CATL's. "status" needs a staff login.
  publicDoor("Google sign-in link and Google's reply");

  const url = new URL(req.url);
  const action = url.searchParams.get("action");

  try {
    if (action === "auth_url") {
      const redirectUri = `${SUPABASE_URL}/functions/v1/google-oauth-callback?action=callback`;
      const authUrl = new URL("https://accounts.google.com/o/oauth2/v2/auth");
      authUrl.searchParams.set("client_id", GOOGLE_CLIENT_ID);
      authUrl.searchParams.set("redirect_uri", redirectUri);
      authUrl.searchParams.set("response_type", "code");
      // purpose=gsc: a SEPARATE sign-in just for Google Search Console (read-only). It is stored in
      // google_tokens_gsc and never replaces the Drive/Gmail sign-in in google_tokens.
      const purpose = url.searchParams.get("purpose");
      const isGsc = purpose === "gsc";
      const isCompose = purpose === "compose";
      const isCalendar = purpose === "calendar";
      authUrl.searchParams.set("scope", isGsc ? GSC_SCOPES : isCompose ? COMPOSE_SCOPES : isCalendar ? CALENDAR_SCOPES : SCOPES);
      authUrl.searchParams.set("access_type", "offline");
      authUrl.searchParams.set("prompt", "consent");
      if (isGsc) authUrl.searchParams.set("state", "gsc");
      if (isCalendar) authUrl.searchParams.set("state", "calendar");
      if (isCompose) {
        authUrl.searchParams.set("state", "compose");
        authUrl.searchParams.set("login_hint", COMPOSE_ACCOUNT);
      }

      return new Response(JSON.stringify({ authUrl: authUrl.toString(), redirectUri }), {
        headers: { ...corsHeaders, "Content-Type": "application/json" },
      });
    }

    if (action === "callback") {
      const code = url.searchParams.get("code");
      const error = url.searchParams.get("error");

      // Pressing Cancel at Google for the calendar goes back to Rentals. Nothing was saved.
      if (error && url.searchParams.get("state") === "calendar") return Response.redirect("https://catlapp.com/equipment/rentals?calendar=cancelled", 302);
      if (error) return new Response(`<html><body><h2>Authorization failed</h2><p>${error}</p></body></html>`, { headers: { "Content-Type": "text/html" } });
      if (!code) return new Response(`<html><body><h2>No authorization code received</h2></body></html>`, { headers: { "Content-Type": "text/html" } });

      const redirectUri = `${SUPABASE_URL}/functions/v1/google-oauth-callback?action=callback`;

      const tokenResp = await fetch("https://oauth2.googleapis.com/token", {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body: new URLSearchParams({ code, client_id: GOOGLE_CLIENT_ID, client_secret: GOOGLE_CLIENT_SECRET, redirect_uri: redirectUri, grant_type: "authorization_code" }),
      });
      const tokenData = await tokenResp.json();

      if (!tokenData.access_token) {
        return new Response(`<html><body><h2>Token exchange failed</h2><pre>${JSON.stringify(tokenData, null, 2)}</pre></body></html>`, { headers: { "Content-Type": "text/html" } });
      }

      const userResp = await fetch("https://www.googleapis.com/oauth2/v2/userinfo", { headers: { Authorization: `Bearer ${tokenData.access_token}` } });
      const userInfo = await userResp.json();
      const expiresAt = new Date(Date.now() + (tokenData.expires_in || 3600) * 1000).toISOString();

      // Lock (SEC-0 S3): only a Google account on the CATL staff list may be saved, for every purpose.
      const signedIn = String(userInfo.email || "").toLowerCase();
      const { data: staffRow, error: staffErr } = await supabase.from("auth_allowed_emails").select("email").ilike("email", signedIn).eq("is_active", true).maybeSingle();
      if (staffErr) throw new Error("Could not check the staff list: " + staffErr.message);
      if (!signedIn || !staffRow) {
        console.warn("google-oauth-callback: refused, not a staff Google account:", signedIn || "(none)");
        return new Response(`<html><body><h2>That Google account is not a CATL staff account</h2><p>Nothing was saved.</p></body></html>`, { status: 403, headers: { "Content-Type": "text/html" } });
      }

      if (url.searchParams.get("state") === "compose") {
        const back = (r: string) => Response.redirect(`https://catlapp.com/equipment/leads?gmail=${r}`, 302);
        // Drafts must land in Tim's Gmail and nowhere else: any other account is refused and nothing is saved.
        if (String(userInfo.email || "").toLowerCase() !== COMPOSE_ACCOUNT) return back("wrong-account");
        if (!tokenData.refresh_token) return back("no-lasting-signin");
        const { error: delErr } = await supabase.from("google_tokens_compose").delete().not("id", "is", null);
        if (delErr) throw new Error("Could not clear the old drafts sign-in: " + delErr.message);
        const { error: insErr } = await supabase.from("google_tokens_compose").insert({
          account_email: COMPOSE_ACCOUNT, access_token: tokenData.access_token, refresh_token: tokenData.refresh_token,
          access_token_expires_at: expiresAt, scopes: COMPOSE_SCOPES.split(" "), updated_at: new Date().toISOString(),
        });
        if (insErr) throw new Error("Could not save the drafts sign-in: " + insErr.message);
        return back("connected");
      }

      if (url.searchParams.get("state") === "calendar") {
        const back = (r: string) => Response.redirect(`https://catlapp.com/equipment/rentals?calendar=${r}`, 302);
        if (!tokenData.refresh_token) return back("no-lasting-signin");
        // Opened once before anything is saved, so a sign-in that can't read the calendar never replaces one that can.
        const look = await fetch(`https://www.googleapis.com/calendar/v3/calendars/${encodeURIComponent(EQUIPMENT_CALENDAR)}/events?maxResults=1`, { headers: { Authorization: `Bearer ${tokenData.access_token}` } });
        if (!look.ok) {
          const why = JSON.stringify(await look.json().catch(() => ({})));
          console.warn("google-oauth-callback: calendar refused:", look.status, why.slice(0, 500));
          return back(/accessNotConfigured|SERVICE_DISABLED/.test(why) ? "not-enabled" : "cannot-see");
        }
        const { data: saved, error: insErr } = await supabase.from("google_tokens_calendar").insert({
          account_email: signedIn, access_token: tokenData.access_token, refresh_token: tokenData.refresh_token,
          access_token_expires_at: expiresAt, scopes: CALENDAR_SCOPES.split(" "), updated_at: new Date().toISOString(),
        }).select("id").single();
        if (insErr) throw new Error("Could not save the calendar sign-in: " + insErr.message);
        const { error: delErr } = await supabase.from("google_tokens_calendar").delete().neq("id", saved.id);
        // The newest sign-in is the one used, so an old one left behind does no harm.
        if (delErr) console.warn("google-oauth-callback: the old calendar sign-in was not cleared:", delErr.message);
        return back("connected");
      }

      if (url.searchParams.get("state") === "gsc") {
        if (!tokenData.refresh_token) {
          return new Response(`<html><body><h2>Google did not give a lasting sign-in</h2><p>Remove "CATL" from https://myaccount.google.com/permissions for ${userInfo.email || "this account"}, then press Connect again.</p></body></html>`, { headers: { "Content-Type": "text/html" } });
        }
        // Find the catlresources.com property this account can see in Search Console.
        let siteUrl: string | null = null;
        const sitesResp = await fetch("https://www.googleapis.com/webmasters/v3/sites", { headers: { Authorization: `Bearer ${tokenData.access_token}` } });
        const sites = sitesResp.ok ? ((await sitesResp.json()).siteEntry || []) : [];
        type Site = { siteUrl: string; permissionLevel: string };
        const mine = (sites as Site[]).filter((x) => /catlresources\.com/i.test(x.siteUrl) && x.permissionLevel !== "siteUnverifiedUser");
        siteUrl = (mine.find((x) => x.siteUrl.startsWith("sc-domain:")) || mine[0])?.siteUrl || null;
        const { error: delErr } = await supabase.from("google_tokens_gsc").delete().not("id", "is", null);
        if (delErr) throw new Error("Could not clear the old Search Console sign-in: " + delErr.message);
        const { error: insErr } = await supabase.from("google_tokens_gsc").insert({
          account_email: userInfo.email || "unknown", access_token: tokenData.access_token, refresh_token: tokenData.refresh_token,
          access_token_expires_at: expiresAt, site_url: siteUrl, updated_at: new Date().toISOString(),
        });
        if (insErr) throw new Error("Could not save the Search Console sign-in: " + insErr.message);
        // Supabase shows HTML from its own address as raw code, so send the person back to the Hub screen instead.
        return Response.redirect(`https://catlapp.com/equipment/website-analytics?gsc=${siteUrl ? "connected" : "finding"}`, 302);
      }

      const { error: oldErr } = await supabase.from("google_tokens").delete().neq("id", "00000000-0000-0000-0000-000000000000");
      if (oldErr) throw new Error("Could not clear the old Google sign-in: " + oldErr.message);
      const { error: newErr } = await supabase.from("google_tokens").insert({
        account_email: userInfo.email || "unknown",
        account_name: userInfo.name || "",
        access_token: tokenData.access_token,
        refresh_token: tokenData.refresh_token,
        access_token_expires_at: expiresAt,
        scopes: SCOPES.split(" "),
      });
      if (newErr) throw new Error("Could not save the Google sign-in: " + newErr.message);

      return new Response(
        `<html><body style="font-family:Arial,sans-serif;max-width:500px;margin:80px auto;text-align:center;"><h2 style="color:#0E2646;">Google Account Connected</h2><p style="color:#55BAAA;font-size:18px;">&#10004; ${userInfo.email}</p><p style="color:#717182;">Gmail (read) and Google Drive (full) access authorized.</p><p style="color:#717182;">You can close this window.</p></body></html>`,
        { headers: { "Content-Type": "text/html" } }
      );
    }

    if (action === "status") {
      const staff = await requireStaff(req);
      if (!staff.allowed) return new Response(JSON.stringify({ success: false, error: "not allowed" }), { status: 401, headers: { ...corsHeaders, "Content-Type": "application/json" } });
      const { data: token } = await supabase.from("google_tokens").select("account_email, account_name, access_token_expires_at, scopes, updated_at").limit(1).single();
      if (!token) return new Response(JSON.stringify({ connected: false }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
      return new Response(JSON.stringify({ connected: true, email: token.account_email, name: token.account_name, scopes: token.scopes, tokenExpiresAt: token.access_token_expires_at, lastUpdated: token.updated_at }), { headers: { ...corsHeaders, "Content-Type": "application/json" } });
    }

    return new Response(JSON.stringify({ error: "Use ?action=auth_url, ?action=callback, or ?action=status" }), { status: 400, headers: { ...corsHeaders, "Content-Type": "application/json" } });
  } catch (err: any) {
    console.error("OAuth error:", err);
    return new Response(JSON.stringify({ error: err.message }), { status: 500, headers: { ...corsHeaders, "Content-Type": "application/json" } });
  }
});
