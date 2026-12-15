// Lumi Chat Worker: R2 upload + FCM push notification
// Bindings: R2 bucket BUCKET = lumi-chat-media
// Secret: FCM_SERVICE_ACCOUNT = Firebase service account JSON (whole file text)
const PUBLIC_BASE = 'https://pub-6e969b7e65194142ba95b4a1f7cb1f72.r2.dev';
const MAX_BYTES = 25 * 1024 * 1024;

function b64url(buf) {
  return btoa(String.fromCharCode(...new Uint8Array(buf)))
    .replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

async function fcmAccessToken(sa, scope = 'https://www.googleapis.com/auth/firebase.messaging') {
  const now = Math.floor(Date.now() / 1000);
  const header = b64url(new TextEncoder().encode(JSON.stringify({ alg: 'RS256', typ: 'JWT' })));
  const claim = b64url(new TextEncoder().encode(JSON.stringify({
    iss: sa.client_email,
    scope: scope,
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


// ---------------------------------------------------------------------------
// Admin endpoints (storage manager + broadcast push).
// Auth: Firebase ID token (Authorization: Bearer <idToken>) verified
// against Google's securetoken JWKS (RS256), audience = Firebase project,
// then Firestore users/{uid}.role must be 'admin' (checked with the
// service account). No unauthenticated access, ever.
// ---------------------------------------------------------------------------

function b64urlDecode(str) {
  const b64 = str.replace(/-/g, '+').replace(/_/g, '/')
    .padEnd(Math.ceil(str.length / 4) * 4, '=');
  const bin = atob(b64);
  return Uint8Array.from(bin, c => c.charCodeAt(0));
}

let jwksCache = { at: 0, keys: [] };
async function secureTokenKeys() {
  if (Date.now() - jwksCache.at < 3600 * 1000 && jwksCache.keys.length) {
    return jwksCache.keys;
  }
  const res = await fetch(
    'https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com');
  const data = await res.json();
  jwksCache = { at: Date.now(), keys: data.keys || [] };
  return jwksCache.keys;
}

/// Verify Firebase ID token; returns uid or null.
async function verifyIdToken(token, projectId) {
  try {
    const parts = token.split('.');
    if (parts.length !== 3) return null;
    const header = JSON.parse(new TextDecoder().decode(b64urlDecode(parts[0])));
    const payload = JSON.parse(new TextDecoder().decode(b64urlDecode(parts[1])));
    const now = Math.floor(Date.now() / 1000);
    if (header.alg !== 'RS256' || !header.kid) return null;
    if (payload.aud !== projectId) return null;
    if (payload.iss !== 'https://securetoken.google.com/' + projectId) return null;
    if (!payload.sub || payload.exp <= now || payload.iat > now + 300) return null;
    const keys = await secureTokenKeys();
    const jwk = keys.find(k => k.kid === header.kid);
    if (!jwk) return null;
    const key = await crypto.subtle.importKey(
      'jwk', { kty: jwk.kty, n: jwk.n, e: jwk.e, alg: 'RS256', ext: true },
      { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['verify']);
    const ok = await crypto.subtle.verify(
      'RSASSA-PKCS1-v1_5', key,
      b64urlDecode(parts[2]),
      new TextEncoder().encode(parts[0] + '.' + parts[1]));
    return ok ? payload.sub : null;
  } catch (_) {
    return null;
  }
}

/// Returns {uid, sa} if caller is a verified admin, else a Response error.
async function requireAdmin(request, env) {
  if (!env.FCM_SERVICE_ACCOUNT) {
    return Response.json({ error: 'FCM secret not set on Worker' }, { status: 500 });
  }
  const sa = JSON.parse(env.FCM_SERVICE_ACCOUNT);
  const authz = request.headers.get('authorization') || '';
  const token = authz.startsWith('Bearer ') ? authz.slice(7) : '';
  if (!token) return Response.json({ error: 'Missing ID token' }, { status: 401 });
  const uid = await verifyIdToken(token, sa.project_id);
  if (!uid) return Response.json({ error: 'Invalid ID token' }, { status: 401 });
  // Check role in Firestore via REST with service-account token.
  const access = await fcmAccessToken(sa, 'https://www.googleapis.com/auth/datastore');
  const res = await fetch(
    'https://firestore.googleapis.com/v1/projects/' + sa.project_id +
    '/databases/(default)/documents/users/' + encodeURIComponent(uid),
    { headers: { authorization: 'Bearer ' + access } });
  if (!res.ok) return Response.json({ error: 'Profile not found' }, { status: 403 });
  const doc = await res.json();
  const role = doc.fields && doc.fields.role && doc.fields.role.stringValue;
  if (role !== 'admin') {
    return Response.json({ error: 'Admin only' }, { status: 403 });
  }
  return { uid, sa };
}

async function adminStorageList(request, env) {
  const auth = await requireAdmin(request, env);
  if (auth instanceof Response) return auth;
  const url = new URL(request.url);
  const prefix = url.searchParams.get('prefix') || '';
  const cursor = url.searchParams.get('cursor') || undefined;
  const listed = await env.BUCKET.list({ prefix, cursor, limit: 100 });
  return Response.json({
    objects: listed.objects.map(o => ({
      key: o.key,
      size: o.size,
      uploaded: o.uploaded ? o.uploaded.toISOString() : '',
      contentType: (o.httpMetadata && o.httpMetadata.contentType) || '',
    })),
    truncated: listed.truncated,
    cursor: listed.truncated ? listed.cursor : null,
  });
}

async function adminStorageDelete(request, env) {
  const auth = await requireAdmin(request, env);
  if (auth instanceof Response) return auth;
  const { key } = await request.json().catch(() => ({}));
  if (!key || typeof key !== 'string' || key.includes('..') || key.length > 512) {
    return Response.json({ error: 'Bad key' }, { status: 400 });
  }
  await env.BUCKET.delete(key);
  return Response.json({ ok: true, key });
}

async function adminBroadcast(request, env) {
  const auth = await requireAdmin(request, env);
  if (auth instanceof Response) return auth;
  const { title, body } = await request.json().catch(() => ({}));
  if (!body) return Response.json({ error: 'Missing body' }, { status: 400 });
  const sa = auth.sa;
  const access = await fcmAccessToken(sa, 'https://www.googleapis.com/auth/datastore');
  const listRes = await fetch(
    'https://firestore.googleapis.com/v1/projects/' + sa.project_id +
    '/databases/(default)/documents/users?pageSize=300',
    { headers: { authorization: 'Bearer ' + access } });
  const list = await listRes.json();
  const tokens = (list.documents || [])
    .map(d => d.fields && d.fields.fcmToken && d.fields.fcmToken.stringValue)
    .filter(t => t && t.length > 20);
  const fcmAccess = await fcmAccessToken(sa);
  let sent = 0;
  for (const token of tokens) {
    try {
      const r = await fetch(
        'https://fcm.googleapis.com/v1/projects/' + sa.project_id + '/messages:send',
        {
          method: 'POST',
          headers: {
            authorization: 'Bearer ' + fcmAccess,
            'content-type': 'application/json',
          },
          body: JSON.stringify({
            message: {
              token,
              notification: {
                title: String(title || 'Lumi Chat').slice(0, 80),
                body: String(body).slice(0, 300),
              },
              data: { type: 'broadcast', title: String(title || 'Lumi Chat'), body: String(body).slice(0, 300) },
              android: { priority: 'high' },
            },
          }),
        });
      if (r.ok) sent++;
    } catch (_) {}
  }
  return Response.json({ ok: true, sent, total: tokens.length });
}

const MAX_APK_BYTES = 300 * 1024 * 1024;

/// Admin-only APK upload for in-app updates. Streams the request body
/// straight into R2 (no arrayBuffer, so 40MB+ APKs are fine) under
/// updates/ with the version in the key. Auth: same requireAdmin check
/// as the storage endpoints (Firebase ID token + role == admin).
async function adminUploadApk(request, env) {
  const auth = await requireAdmin(request, env);
  if (auth instanceof Response) return auth;
  const url = new URL(request.url);
  const versionCode = (url.searchParams.get('versionCode') || '')
    .replace(/[^0-9]/g, '').slice(0, 10);
  const versionName = (url.searchParams.get('versionName') || '')
    .replace(/[^0-9A-Za-z.+-]/g, '').slice(0, 24);
  const len = Number(request.headers.get('content-length') || 0);
  if (!len || len > MAX_APK_BYTES) {
    return Response.json(
      { error: 'APK missing or larger than 300MB' }, { status: 400 });
  }
  if (!request.body) {
    return Response.json({ error: 'Empty body' }, { status: 400 });
  }
  const stamp = new Date().toISOString().replace(/[:.]/g, '-');
  const key = 'updates/lumi-chat' +
    (versionName ? '-v' + versionName : '') +
    (versionCode ? '-' + versionCode : '') +
    '-' + stamp + '.apk';
  await env.BUCKET.put(key, request.body, {
    httpMetadata: {
      contentType: 'application/vnd.android.package-archive',
      contentDisposition: 'attachment; filename="lumi-chat' +
        (versionName ? '-v' + versionName : '') + '.apk"',
    },
  });
  return Response.json({
    ok: true,
    url: PUBLIC_BASE + '/' + key,
    key,
    size: len,
    versionCode: versionCode ? Number(versionCode) : null,
    versionName,
  });
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (request.method === 'POST' && url.pathname === '/notify') {
      return notify(request, env);
    }
    if (request.method === 'GET' && url.pathname === '/admin/storage/list') {
      return adminStorageList(request, env);
    }
    if (request.method === 'POST' && url.pathname === '/admin/storage/delete') {
      return adminStorageDelete(request, env);
    }
    if (request.method === 'POST' && url.pathname === '/admin/broadcast') {
      return adminBroadcast(request, env);
    }
    if (request.method === 'POST' && url.pathname === '/admin/upload-apk') {
      return adminUploadApk(request, env);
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
