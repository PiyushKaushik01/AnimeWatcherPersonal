// Supabase Edge Function · anilist-token
//
// Trades an AniList authorisation code for an access token. The client secret
// lives in the function's environment, so it is never shipped in the desktop
// app and never committed to the repository.
//
// Deploy (from the repository root, one time):
//   npx supabase login
//   npx supabase functions deploy anilist-token --no-verify-jwt \
//     --project-ref qsltdtnsuzldgdnwapki
//   npx supabase secrets set ANILIST_CLIENT_SECRET=<your app secret> \
//     --project-ref qsltdtnsuzldgdnwapki
//
// ANILIST_CLIENT_ID and ANILIST_REDIRECT_URI are optional overrides; the app's
// defaults are used when they are not set.

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, 'Content-Type': 'application/json' },
  });

Deno.serve(async (request) => {
  if (request.method === 'OPTIONS') {
    return new Response('ok', { headers: cors });
  }
  if (request.method !== 'POST') {
    return json({ error: 'method_not_allowed' }, 405);
  }

  const clientId = Deno.env.get('ANILIST_CLIENT_ID') ?? '59258';
  const clientSecret = Deno.env.get('ANILIST_CLIENT_SECRET') ?? '';
  const redirectUri =
    Deno.env.get('ANILIST_REDIRECT_URI') ?? 'http://127.0.0.1:43821/callback';

  if (!clientSecret) {
    return json(
      {
        error: 'not_configured',
        message: 'Set ANILIST_CLIENT_SECRET for this function.',
      },
      500,
    );
  }

  let code = '';
  let redirect = redirectUri;
  try {
    const body = await request.json();
    code = typeof body?.code === 'string' ? body.code.trim() : '';
    if (typeof body?.redirect_uri === 'string' && body.redirect_uri) {
      redirect = body.redirect_uri;
    }
  } catch {
    return json({ error: 'bad_request', message: 'Expected JSON.' }, 400);
  }
  if (!code) {
    return json({ error: 'bad_request', message: 'Missing code.' }, 400);
  }

  const form = new URLSearchParams({
    grant_type: 'authorization_code',
    client_id: clientId,
    client_secret: clientSecret,
    redirect_uri: redirect,
    code,
  });

  const response = await fetch('https://anilist.co/api/v2/oauth/token', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/x-www-form-urlencoded',
      Accept: 'application/json',
    },
    body: form.toString(),
  });
  const text = await response.text();

  // Pass AniList's answer through untouched so the app can show a real reason.
  return new Response(text, {
    status: response.status,
    headers: { ...cors, 'Content-Type': 'application/json' },
  });
});
