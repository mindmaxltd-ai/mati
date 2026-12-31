// Seals the day's ledger text on the Bitcoin blockchain through the free OpenTimestamps calendars. Only a SHA-256 leaves our server.
import { env, Fail, rpc, same, serve } from '../_shared/util.ts';
type B = Uint8Array<ArrayBuffer>;
const hex = (a: B) => [...a].map((x) => x.toString(16).padStart(2, '0')).join(''), unhex = (s: string): B => Uint8Array.from(s.match(/../g) ?? [], (x) => parseInt(x, 16));
const b64 = (a: B) => btoa(String.fromCharCode(...a)), un = (s: string): B => Uint8Array.from(atob(s), (c) => c.charCodeAt(0));
const cat = (...p: B[]): B => { const o = new Uint8Array(p.reduce((n, x) => n + x.length, 0)); let i = 0; for (const x of p) { o.set(x, i); i += x.length; } return o; };
const HEAD = cat(unhex('004f70656e54696d657374616d7073000050726f6f6600bf89e2e884e89294'), new Uint8Array([1, 8]));      // "OpenTimestamps proof", version 1, SHA-256
const PENDING = '83dfe30d2ef90c8e', BITCOIN = '0588960d73d71901';
const CALENDARS = () => env('OTS_CALENDARS', 'https://alice.btc.calendar.opentimestamps.org,https://bob.btc.calendar.opentimestamps.org,https://finney.calendar.eternitywall.com').split(',');

/** Follows a proof without branches. Tells where its promise starts, whose promise it is, and what value was promised. */
export async function walk(t: B, start: B): Promise<{ at: number; tag: string; body: B; msg: B }> {
  let i = 0, msg = start; const num = () => { let v = 0, s = 0, b; do { b = t[i++]; v += (b & 127) * 2 ** s; s += 7; } while (b & 128); return v; }, bytes = () => { const n = num(); if (n > 8192 || i + n > t.length) throw new Fail('bad_proof'); const o = t.slice(i, i + n); i += n; return o; };
  while (i < t.length) { const at = i, op = t[i++];
    if (op === 0xf0) msg = cat(msg, bytes()); else if (op === 0xf1) msg = cat(bytes(), msg); else if (op === 0x08) msg = new Uint8Array(await crypto.subtle.digest('SHA-256', msg));
    else if (op === 0) { const tag = hex(t.slice(i, i + 8)); i += 8; return { at, tag, body: bytes(), msg }; } else throw new Fail('bad_proof'); }
  throw new Fail('bad_proof'); }
const uvar = (b: B) => b.reduce((v, x, i) => v + (x & 127) * 2 ** (7 * i), 0);
const ask = async (url: string, body?: B): Promise<B | null> => { const r = await fetch(url, { method: body ? 'POST' : 'GET', body, redirect: 'error', signal: AbortSignal.timeout(15_000), headers: { Accept: 'application/vnd.opentimestamps.v1' } }).catch(() => null); if (!r?.ok) { await r?.body?.cancel(); return null; } const a = new Uint8Array(await r.arrayBuffer()); return a.length && a.length < 10_000 ? a : null; };

serve(async (req) => {
  const c = await rpc('s_push_conf', {}); if (!c.push_secret || !await same(req.headers.get('x-push-secret') ?? '', c.push_secret)) throw new Fail('not_allowed', 403);
  const out: string[] = [];
  for (const s of await rpc('s_seal_make', {}) as { day: string; hash: string; proof: string | null; status: string }[]) { const d = unhex(s.hash);
    try {
      if (s.status === 'new') for (const u of CALENDARS()) { const t = await ask(u + '/digest', d); if (!t) continue; const w = await walk(t, d); if (w.tag !== PENDING) continue; await rpc('s_seal_save', { p_day: s.day, p_proof: b64(cat(HEAD, d, t)), p_status: 'pending', p_height: null }); out.push(s.day + ' pending'); break; }
      else if (s.proof) { const t = un(s.proof).slice(HEAD.length + 32), w = await walk(t, d); if (w.tag !== PENDING) continue; const url = new TextDecoder().decode(w.body.slice(1)); if (!CALENDARS().includes(url)) continue;       // body = length byte + address
        const more = await ask(`${url}/timestamp/${hex(w.msg)}`); if (!more) continue; const full = cat(t.slice(0, w.at), more), z = await walk(full, d); if (z.tag !== BITCOIN) continue; await rpc('s_seal_save', { p_day: s.day, p_proof: b64(cat(HEAD, d, full)), p_status: 'bitcoin', p_height: uvar(z.body) }); out.push(s.day + ' bitcoin'); }
    } catch (e) { console.error('seal', s.day, String(e).slice(0, 80)); } }
  return { done: out };
});
