// Phone notifications by Web Push (VAPID + aes128gcm, RFC 8291/8292). Free: the browsers' own push services carry them.
import { appUrl, caller, env, Fail, rpc, same, serve } from '../_shared/util.ts';
type B = Uint8Array<ArrayBuffer>;
const te = new TextEncoder(), un = (s: string): B => Uint8Array.from(atob(s.replace(/-/g, '+').replace(/_/g, '/')), (c) => c.charCodeAt(0)), b64 = (a: B) => btoa(String.fromCharCode(...a)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const cat = (...p: B[]): B => { const o = new Uint8Array(p.reduce((n, x) => n + x.length, 0)); let i = 0; for (const x of p) { o.set(x, i); i += x.length; } return o; };
const EC = { name: 'ECDH', namedCurve: 'P-256' };
async function hkdf(salt: B, ikm: B, info: B, len: number): Promise<B> { const k = await crypto.subtle.importKey('raw', ikm, 'HKDF', false, ['deriveBits']); return new Uint8Array(await crypto.subtle.deriveBits({ name: 'HKDF', hash: 'SHA-256', salt, info }, k, len * 8)); }

export async function seal(text: string, p256dh: string, auth: string): Promise<B> {
  const ua = un(p256dh), me = await crypto.subtle.generateKey(EC, true, ['deriveBits']) as CryptoKeyPair, pub = new Uint8Array(await crypto.subtle.exportKey('raw', me.publicKey)), salt = crypto.getRandomValues(new Uint8Array(16));
  const shared = new Uint8Array(await crypto.subtle.deriveBits({ name: 'ECDH', public: await crypto.subtle.importKey('raw', ua, EC, false, []) }, me.privateKey, 256));
  const ikm = await hkdf(un(auth), shared, cat(te.encode('WebPush: info\0'), ua, pub), 32), key = await hkdf(salt, ikm, te.encode('Content-Encoding: aes128gcm\0'), 16), nonce = await hkdf(salt, ikm, te.encode('Content-Encoding: nonce\0'), 12);
  const body = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv: nonce }, await crypto.subtle.importKey('raw', key, 'AES-GCM', false, ['encrypt']), cat(te.encode(text), new Uint8Array([2]))));
  return cat(salt, new Uint8Array([0, 0, 16, 0, pub.length]), pub, body);
}
async function vapid(endpoint: string, pub: string, priv: string) {
  const p = un(pub), key = await crypto.subtle.importKey('jwk', { kty: 'EC', crv: 'P-256', x: b64(p.slice(1, 33)), y: b64(p.slice(33)), d: priv }, { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
  const j = b64(te.encode(JSON.stringify({ typ: 'JWT', alg: 'ES256' }))) + '.' + b64(te.encode(JSON.stringify({ aud: new URL(endpoint).origin, exp: Math.floor(Date.now() / 1000) + 43200, sub: appUrl() })));
  return `vapid t=${j}.${b64(new Uint8Array(await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, te.encode(j))))}, k=${pub}`;
}
type Job = { title: string; body: string; subs: { endpoint: string; p256dh: string; auth: string }[] };
serve(async (req, b) => {
  if (b.action === 'setup') {      // one tap by the super admin; keys are made here and never shown
    const me = await caller(req), k = await crypto.subtle.generateKey(EC, true, ['deriveBits']) as CryptoKeyPair, jwk = await crypto.subtle.exportKey('jwk', k.privateKey);
    return { status: await rpc('s_push_setup', { p_user: me, p_public: b64(new Uint8Array(await crypto.subtle.exportKey('raw', k.publicKey))), p_private: jwk.d, p_secret: b64(crypto.getRandomValues(new Uint8Array(32))), p_url: `${env('SUPABASE_URL')}/functions/v1/mati-push` }) };
  }
  const c = await rpc('s_push_conf', {}); if (!c.push_secret || !await same(req.headers.get('x-push-secret') ?? '', c.push_secret)) throw new Fail('not_allowed', 403);
  let sent = 0, gone = 0; const until = Date.now() + 45_000;
  while (Date.now() < until) {
    const jobs = await rpc('s_push_take', { p_max: 200 }) as Job[]; if (!jobs.length) break;
    const all = jobs.flatMap((j) => j.subs.map((s) => ({ s, text: JSON.stringify({ title: j.title, body: j.body }) })));
    for (let i = 0; i < all.length; i += 40) await Promise.all(all.slice(i, i + 40).map(async ({ s, text }) => {
      try { const r = await fetch(s.endpoint, { method: 'POST', redirect: 'manual', signal: AbortSignal.timeout(8000), headers: { Authorization: await vapid(s.endpoint, c.vapid_public, c.vapid_private), 'Content-Encoding': 'aes128gcm', 'Content-Type': 'application/octet-stream', TTL: '86400', Urgency: 'normal' }, body: await seal(text, s.p256dh, s.auth) });
        await r.body?.cancel(); if (r.status === 404 || r.status === 410) { gone++; await rpc('s_push_gone', { p_endpoint: s.endpoint }); } else if (r.ok) sent++; else console.error('push', r.status); } catch (e) { console.error('push', String(e).slice(0, 80)); } }));
  }
  return { sent, gone };
});
