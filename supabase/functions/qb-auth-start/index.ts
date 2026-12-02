import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { publicDoor } from "../_shared/doors.ts";

Deno.serve(async (_req: Request) => {
  // Door (SEC-0 S3): public on purpose (the reconnect link in the morning robot email opens it in a browser). It only
  // sends the browser to Intuit; qb-auth-callback refuses any company but CATL's and any sign-in not started here.
  publicDoor('QuickBooks sign-in start link');
  const clientId = Deno.env.get('QB_CLIENT_ID')!;
  const redirectUri = `${Deno.env.get('SUPABASE_URL')!}/functions/v1/qb-auth-callback`;

  // Generate a random state parameter to prevent CSRF
  const state = crypto.randomUUID();

  const authUrl = new URL('https://appcenter.intuit.com/connect/oauth2');
  authUrl.searchParams.set('client_id', clientId);
  authUrl.searchParams.set('response_type', 'code');
  authUrl.searchParams.set('scope', 'com.intuit.quickbooks.accounting');
  authUrl.searchParams.set('redirect_uri', redirectUri);
  authUrl.searchParams.set('state', state);

  return new Response(null, {
    status: 302,
    headers: {
      'Location': authUrl.toString(),
      'Set-Cookie': `qb_oauth_state=${state}; Path=/; HttpOnly; Secure; SameSite=Lax; Max-Age=600`
    }
  });
});
