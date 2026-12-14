// Lumi Chat R2 upload Worker
// Cloudflare Dashboard > Workers & Pages > Create Worker > paste this > Deploy
// Then Worker > Settings > Bindings > Add R2 bucket binding:
//   Variable name: BUCKET   Bucket: lumi-chat-media
// Then give Mimi the Worker URL (https://xxxx.workers.dev)
const PUBLIC_BASE = 'https://pub-6e969b7e65194142ba95b4a1f7cb1f72.r2.dev';
const MAX_BYTES = 25 * 1024 * 1024; // 25 MB

export default {
  async fetch(request, env) {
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
    const key = `uploads/${Date.now()}-${crypto.randomUUID()}.${ext}`;
    await env.BUCKET.put(key, body, { httpMetadata: { contentType: type } });
    return Response.json({ url: `${PUBLIC_BASE}/${key}`, key });
  },
};
