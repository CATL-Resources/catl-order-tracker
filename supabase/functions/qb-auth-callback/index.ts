// Finishes the QuickBooks sign-in, stores the tokens, and returns the browser to catlapp.com.
import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';
import { publicDoor } from '../_shared/doors.ts';

Deno.serve(async (req: Request) => {
  // Door (SEC-0 S3): public on purpose (Intuit sends the browser here). Its own checks are below, before any key exchange:
  // the sign-in must have been started by qb-auth-start in this browser (state cookie), and it must be CATL's company.
  publicDoor('QuickBooks sign-in reply from Intuit');
  const url = new URL(req.url);
  const code = url.searchParams.get('code');
  const realmId = url.searchParams.get('realmId');
  const error = url.searchParams.get('error');

  if (error) {
    return new Response(`QuickBooks authorization failed: ${error}`, { status: 400 });
  }

  if (!code || !realmId) {
    return new Response('Missing code or realmId from QuickBooks', { status: 400 });
  }

  // Check 1: this browser started the sign-in (qb-auth-start set the cookie). Stops a sign-in started elsewhere.
  const state = url.searchParams.get('state') ?? '';
  const cookieState = (req.headers.get('cookie') ?? '').match(/(?:^|;\s*)qb_oauth_state=([^;]+)/)?.[1] ?? '';
  if (!state || state !== cookieState) {
    console.warn('qb-auth-callback: refused, state does not match the sign-in started here');
    return new Response('This QuickBooks sign-in was not started from CATL. Start again from the Hub link.', { status: 403 });
  }

  // Check 2: only CATL's own QuickBooks company. Someone else's company can never replace ours.
  const lockDb = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!);
  const { data: current, error: currentErr } = await lockDb.from('qb_tokens').select('realm_id').limit(1).maybeSingle();
  if (currentErr) return new Response(`Could not check the QuickBooks company: ${currentErr.message}`, { status: 500 });
  const allowedRealm = Deno.env.get('QB_REALM_ID') || current?.realm_id;
  if (allowedRealm && String(allowedRealm) !== realmId) {
    console.warn('qb-auth-callback: refused, company', realmId, 'is not CATL\'s', allowedRealm);
    return new Response('That is not the CATL QuickBooks company. Nothing was changed.', { status: 403 });
  }

  const clientId = Deno.env.get('QB_CLIENT_ID')!;
  const clientSecret = Deno.env.get('QB_CLIENT_SECRET')!;
  const supabaseUrl = Deno.env.get('SUPABASE_URL')!;
  const redirectUri = `${supabaseUrl}/functions/v1/qb-auth-callback`;

  // Exchange authorization code for tokens
  const basicAuth = btoa(`${clientId}:${clientSecret}`);

  const body = new URLSearchParams({
    grant_type: 'authorization_code',
    code: code,
    redirect_uri: redirectUri
  });

  const tokenResponse = await fetch('https://oauth.platform.intuit.com/oauth2/v1/tokens/bearer', {
    method: 'POST',
    headers: {
      'Authorization': `Basic ${basicAuth}`,
      'Content-Type': 'application/x-www-form-urlencoded',
      'Accept': 'application/json'
    },
    body: body
  });

  const respText = await tokenResponse.text();
  // Never log the response body: it holds the QuickBooks access and refresh tokens.
  console.log('qb-auth-callback: token exchange status', tokenResponse.status);

  if (!tokenResponse.ok) {
    return new Response(`Token exchange failed (${tokenResponse.status}): ${respText}`, { status: 500 });
  }

  const tokens = JSON.parse(respText);

  // Store tokens in Supabase
  const supabase = createClient(
    supabaseUrl,
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!
  );

  const now = new Date();
  const accessExpires = new Date(now.getTime() + tokens.expires_in * 1000);
  const refreshExpires = new Date(now.getTime() + tokens.x_refresh_token_expires_in * 1000);

  // Delete old tokens and insert new
  const { error: deleteError } = await supabase.from('qb_tokens').delete().neq('id', '00000000-0000-0000-0000-000000000000');
  if (deleteError) {
    console.error('Failed to clear old tokens:', deleteError);
    return new Response(`Failed to clear old tokens: ${deleteError.message}`, { status: 500 });
  }

  const { error: insertError } = await supabase.from('qb_tokens').insert({
    realm_id: realmId,
    access_token: tokens.access_token,
    refresh_token: tokens.refresh_token,
    access_token_expires_at: accessExpires.toISOString(),
    refresh_token_expires_at: refreshExpires.toISOString(),
    updated_at: now.toISOString()
  });

  if (insertError) {
    console.error('Failed to store tokens:', insertError);
    return new Response(`Failed to store tokens: ${insertError.message}`, { status: 500 });
  }

  return new Response(null, {
    status: 302,
    headers: {
      'Location': 'https://catlapp.com/?qb_connected=true'
    }
  });
});
