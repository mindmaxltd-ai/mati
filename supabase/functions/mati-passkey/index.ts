// Fingerprint / face / PIN of the phone, through passkeys (WebAuthn, ES256 or RS256). The print never leaves the phone.
import { appUrl, caller, env, Fail, rpc, serve } from '../_shared/util.ts';

const un = (s: string) => Uint8Array.from(atob(s.replace(/-/g, '+').replace(/_/g, '/')), (c) => c.charCodeAt(0));
const b64 = (a: Uint8Array<ArrayBuffer>) => btoa(String.fromCharCode(...a)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const sha = async (a: Uint8Array<ArrayBuffer>) => new Uint8Array(await crypto.subtle.digest('SHA-256', a));
const eq = (a: Uint8Array<ArrayBuffer>, b: Uint8Array<ArrayBuffer>) => a.length === b.length && a.every((x, i) => x === b[i]);
const rpId = () => new URL(appUrl()).hostname;

async function client(raw: string, type: string, me: string) {
  const bytes = un(raw), c = JSON.parse(new TextDecoder().decode(bytes)), want = await rpc('s_take_challenge', { p_user: me });
  if (c.type !== type || !want || c.challenge !== want || c.origin !== new URL(appUrl()).origin) throw new Fail('touch_failed');
  return bytes;
}
async function auth(a: Uint8Array<ArrayBuffer>) {     // right site, person present AND verified by the phone
  if (a.length < 37 || !eq(a.slice(0, 32), await sha(new TextEncoder().encode(rpId()))) || (a[32] & 5) !== 5) throw new Fail('touch_failed');
  return new DataView(a.buffer, a.byteOffset).getUint32(33);
}
function rawSig(d: Uint8Array<ArrayBuffer>) {         // DER → r‖s
  let p = 2; const part = () => { p++; const n = d[p++]; let v = d.slice(p, p + n); p += n; while (v.length > 32) v = v.slice(1); const o = new Uint8Array(32); o.set(v, 32 - v.length); return o; };
  const r = part(), s = part(), o = new Uint8Array(64); o.set(r); o.set(s, 32); return o;
}
async function check(spki: string, sig: Uint8Array<ArrayBuffer>, data: Uint8Array<ArrayBuffer>) {
  const k = un(spki);
  try { const key = await crypto.subtle.importKey('spki', k, { name: 'ECDSA', namedCurve: 'P-256' }, false, ['verify']); return await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, key, rawSig(sig), data); }
  catch { const key = await crypto.subtle.importKey('spki', k, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['verify']); return await crypto.subtle.verify('RSASSA-PKCS1-v1_5', key, sig, data); }
}
serve(async (req, b) => {
  const me = await caller(req);
  if (b.action === 'start') { const challenge = b64(crypto.getRandomValues(new Uint8Array(32))); return { challenge, rpId: rpId(), ids: await rpc('s_challenge', { p_user: me, p_value: challenge }) }; }
  if (b.action === 'add') {
    // a second phone may be added only right after a check on the first (the database refuses otherwise through s_passkey_gate)
    await client(b.client, 'webauthn.create', me); await auth(un(b.auth)); await rpc('s_passkey_gate', { p_user: me });
    if (!/^[\w-]{10,500}$/.test(b.id)) throw new Fail('touch_failed');
    await check(b.key, new Uint8Array(70), new Uint8Array(1)).catch(() => { throw new Fail('touch_failed'); });
    await rpc('s_passkey_add', { p_user: me, p_id: b.id, p_spki: b.key, p_device: String(b.device ?? '') }); return { ok: true };
  }
  if (b.action === 'check') {
    const k = await rpc('s_passkey', { p_user: me, p_id: String(b.id) }); if (!k) throw new Fail('touch_failed');
    const c = await client(b.client, 'webauthn.get', me), a = un(b.auth), n = await auth(a), h = await sha(c), data = new Uint8Array(a.length + 32); data.set(a); data.set(h, a.length);
    if (!await check(k.spki, un(b.sig), data)) throw new Fail('touch_failed');
    if (k.counter > 0 && n > 0 && n <= k.counter) throw new Fail('touch_failed');      // a copied key
    await rpc('s_passkey_ok', { p_user: me, p_id: b.id, p_counter: n }); return { ok: true };
  }
  throw new Fail('bad_request');
});
