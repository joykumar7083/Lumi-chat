// Lumi Chat Worker: R2 upload + FCM push notification
// Bindings: R2 bucket BUCKET = lumi-chat-media
// Secret: FCM_SERVICE_ACCOUNT = Firebase service account JSON (whole file text)
const PUBLIC_BASE = 'https://pub-6e969b7e65194142ba95b4a1f7cb1f72.r2.dev';
const MAX_BYTES = 25 * 1024 * 1024;

function b64url(buf) {
  return btoa(String.fromCharCode(...new Uint8Array(buf)))
    .replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

async function fcmAccessToken(sa) {
  const now = Math.floor(Date.now() / 1000);
  const header = b64url(new TextEncoder().encode(JSON.stringify({ alg: 'RS256', typ: 'JWT' })));
  const claim = b64url(new TextEncoder().encode(JSON.stringify({
    iss: sa.client_email,
    scope: 'https://www.googleapis.com/auth/firebase.messaging',
    aud: 'https://oauth2.googleapis.com/token',
    iat: now, exp: now + 3600,
  })));
  const pem = sa.private_key.replace(/-----[^-]+-----/g, '').replace(/\s/g, '');
  const keyBuf = Uint8Array.from(atob(pem), c => c.charCodeAt(0));
  const key = await crypto.subtle.importKey(
    'pkcs8', keyBuf, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['sign']);
  const sig = await crypto.subtle.sign(
    'RSASSA-PKCS1-v1_5', key, new TextEncoder().encode(header + '.' + claim));
  const jwt = header + '.' + claim + '.' + b64url(sig);
  const res = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: 'grant_type=urn:ietf:params:oauth:grant-type:jwt-bearer&assertion=' + jwt,
  });
  const data = await res.json();
  return data.access_token;
}

async function notify(request, env) {
  if (!env.FCM_SERVICE_ACCOUNT) {
    return Response.json({ error: 'FCM secret not set' }, { status: 500 });
  }
  const { token, title, body, data: payloadData } = await request.json();
  if (!token || typeof token !== 'string' || token.length < 20) {
    return Response.json({ error: 'bad token' }, { status: 400 });
  }
  const sa = JSON.parse(env.FCM_SERVICE_ACCOUNT);
  const access = await fcmAccessToken(sa);
  const res = await fetch(
    'https://fcm.googleapis.com/v1/projects/' + sa.project_id + '/messages:send',
    {
      method: 'POST',
      headers: {
        authorization: 'Bearer ' + access,
        'content-type': 'application/json',
      },
      body: JSON.stringify({
        message: (() => {
          const data = Object.fromEntries(
            Object.entries(payloadData && typeof payloadData === 'object' ? payloadData : {})
              .slice(0, 16)
              .map(([k, v]) => [String(k).slice(0, 40), String(v).slice(0, 500)]));
          data.title = String(title || 'Lumi Chat').slice(0, 80);
          data.body = String(body || '').slice(0, 300);
          const isChat = data.type === 'chat' || data.type === 'group';
          const isCall = data.type === 'call';
          // Chat/group/call: DATA-ONLY high-priority message so the app
          // can build rich notifications (avatar + Like/Reply, or the
          // incoming-call screen with Accept/Reject). Calls expire fast.
          // Other events keep a system notification payload as fallback.
          return isCall
            ? { token, data, android: { priority: 'high', ttl: '60s' } }
            : isChat
            ? { token, data, android: { priority: 'high', ttl: '3600s' } }
            : {
                token,
                notification: { title: data.title, body: data.body },
                data,
                android: { priority: 'high' },
              };
        })(),
      }),
    });
  const data = await res.json();
  return Response.json(data, { status: res.status });
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method === 'POST' && url.pathname === '/notify') {
      return notify(request, env);
    }
    if (request.method !== 'POST') {
      return new Response('Lumi Chat upload worker', { status: 200 });
    }
    const type = request.headers.get('content-type') || 'application/octet-stream';
    if (!/^(image|video|audio)\//.test(type)) {
      return Response.json({ error: 'Only image/video/audio allowed' }, { status: 400 });
    }
    const body = await request.arrayBuffer();
    if (body.byteLength === 0 || body.byteLength > MAX_BYTES) {
      return Response.json({ error: 'File too large or empty' }, { status: 400 });
    }
    const ext = (type.split('/')[1] || 'bin').replace('jpeg', 'jpg').split(';')[0];
    const key = 'uploads/' + Date.now() + '-' + crypto.randomUUID() + '.' + ext;
    await env.BUCKET.put(key, body, { httpMetadata: { contentType: type } });
    return Response.json({ url: PUBLIC_BASE + '/' + key, key });
  },
};
