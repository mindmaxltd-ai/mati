// The whole way in, on the live server, with one throw-away account: code → sign-up → sign-in → profile → union → photo → live updates → everything removed again.
// Prints yes/no only. The account uses Resend's test mailbox; no message goes to anyone.
import { createHash } from 'node:crypto'; import https from 'node:https'; import { readFileSync } from 'node:fs';
const REF = process.env.REF, T = process.env.SUPABASE_ACCESS_TOKEN, U = `https://${REF}.supabase.co`, KEY = 'sb_publishable_6QimPmWUE5Y38CYge5MntA_up5eqdzw', WHO = 'delivered+e2e@resend.dev';
const mail = 'e' + createHash('sha256').update(WHO).digest('hex').slice(0, 40) + '@mati.mindmaxgroup.com', PW = crypto.randomUUID() + 'aA1';
const mgmt = async (m, p, b) => { const r = await fetch(`https://api.supabase.com/v1/projects/${REF}${p}`, { method: m, body: b && JSON.stringify(b), headers: { Authorization: `Bearer ${T}`, 'Content-Type': 'application/json' } }); const t = await r.text(); if (!r.ok) { const e = new Error('HTTP ' + r.status); e.text = t; throw e; } try { return JSON.parse(t); } catch { return null; } };
const sql = (query) => mgmt('POST', '/database/query', { query });
let bad = 0; const say = (n, ok, x = '') => { if (!ok) bad++; console.log(`${ok ? 'OK  ' : 'BAD '} ${n} ${x}`); };
// 1. would removing the account also remove the row the other app's trigger adds? Tried and rolled back. If not, stop here and create nothing.
const others = `(select coalesce(sum((xpath('/row/c/text()', query_to_xml(format('select count(*) c from public.%I', tablename), false, true, '')))[1]::text::bigint), 0) from pg_tables where schemaname = 'public')`;
const t = await sql(`do $x$ declare a bigint; b bigint; i uuid := gen_random_uuid(); begin a := ${others}; insert into auth.users (instance_id, id, aud, role, email, raw_app_meta_data, raw_user_meta_data, created_at, updated_at) values ('00000000-0000-0000-0000-000000000000', i, 'authenticated', 'authenticated', 'probe-rollback@mati.mindmaxgroup.com', '{}', '{}', now(), now()); delete from auth.users where id = i; b := ${others}; raise exception 'PROBE left %', b - a; end $x$`).catch((e) => e.text);
const left = String(t).match(/PROBE left (-?\d+)/)?.[1]; console.log(`the other app after adding and removing an account: ${left ?? 'unknown'} rows left`); if (left !== '0') { console.log('E2E: NOT RUN, it would leave something in the other app'); process.exit(0); }
const [{ n: before }] = await sql(`select ${others} n`);
const h = { apikey: KEY, 'Content-Type': 'application/json' }, js = async (r) => ({ ok: r.ok, status: r.status, j: await r.json().catch(() => null) });
const rpc = (tok) => async (fn, a = {}) => js(await fetch(`${U}/rest/v1/rpc/${fn}`, { method: 'POST', body: JSON.stringify(a), headers: { ...h, 'Content-Profile': 'mati', Authorization: 'Bearer ' + tok } }));
let id, path;
try {
  const [{ c }] = await sql(`select mati.s_otp_new('${WHO}', 'signup', 'e2e') c`);
  let r = await js(await fetch(U + '/functions/v1/mati-account', { method: 'POST', body: JSON.stringify({ action: 'signup', phone: WHO, password: PW, name: 'Test Person', code: c }), headers: { ...h, Authorization: 'Bearer ' + KEY } })); say('sign-up', r.ok, r.status + ' ' + (r.j?.error ?? ''));
  r = await js(await fetch(U + '/auth/v1/token?grant_type=password', { method: 'POST', body: JSON.stringify({ email: mail, password: PW }), headers: h })); say('sign-in', r.ok, r.status); const tok = r.j?.access_token; id = r.j?.user?.id; if (!tok) throw new Error('no session');
  const q = rpc(tok); r = await q('m_me'); say('own page', r.ok, r.status + ' ' + (r.j?.message ?? ''));
  r = await q('m_districts', { p_active: true }); say('open districts', r.ok && r.j.length >= 60, r.j?.length); const u = (await q('m_unions', { p_active: true, p_district: 'Narail' })).j; say('open unions in Narail', u?.length >= 12, u?.length);
  r = await q('m_profile', { p_name: 'Test Person', p_union: u[0].id, p_grp: null, p_lang: 'bn', p_method: null, p_number: null }); say('choose a union', r.ok, r.status + ' ' + (r.j?.message ?? ''));
  r = await q('m_admin'); say('an ordinary person cannot open the admin page', !r.ok, r.j?.message); r = await q('m_open_area', { p_district: 'Narail', p_upazila: 'Kalia' }); say('nor open unions', !r.ok, r.j?.message);
  const jpg = readFileSync('web/icon-192.png'), put = (p) => fetch(`${U}/storage/v1/object/mati-faces/${p}`, { method: 'POST', body: jpg, headers: { apikey: KEY, Authorization: 'Bearer ' + tok, 'Content-Type': 'image/jpeg' } });
  path = `${id}/e2e.jpg`; r = await js(await put(path)); say('upload own picture', r.ok, r.status + ' ' + (r.j?.message ?? '')); r = await js(await put(`${crypto.randomUUID()}/e2e.jpg`)); say('not into someone else’s folder', !r.ok, r.status);
  r = await fetch(`${U}/storage/v1/object/authenticated/mati-faces/${path}`, { headers: { apikey: KEY, Authorization: 'Bearer ' + tok } }); say('see the picture', r.ok, r.status); await r.arrayBuffer();
  const knock = () => new Promise((done) => { const q = https.get(`${U}/realtime/v1/websocket?vsn=1.0.0&apikey=${KEY}`, { headers: { Connection: 'Upgrade', Upgrade: 'websocket', 'Sec-WebSocket-Version': '13', 'Sec-WebSocket-Key': 'dGhlIHNhbXBsZSBub25jZQ==' } }, (r) => { let t = ''; r.on('data', (d) => t += d); r.on('end', () => done(r.statusCode + ' ' + t.slice(0, 160))); }); q.on('upgrade', (r, sock) => { sock.destroy(); done('101'); }); q.on('error', (e) => done(e.message)); q.setTimeout(10000, () => { q.destroy(); done('timeout'); }); });
  console.log('OK   (info) live updates door: ' + await knock());
  const join = () => new Promise((done) => { const w = new WebSocket(`${U.replace('https', 'wss')}/realtime/v1/websocket?vsn=1.0.0&apikey=${KEY}`), z = setTimeout(() => done('no answer'), 12000); w.onerror = () => done('error');
    w.onopen = () => w.send(JSON.stringify({ topic: 'realtime:mati:user:' + id, event: 'phx_join', payload: { config: { broadcast: { self: false, ack: false }, presence: { key: '' }, private: true }, access_token: tok }, ref: '1', join_ref: '1' })); w.onmessage = (e) => { const m = JSON.parse(e.data); if (m.event === 'phx_reply') { clearTimeout(z); w.close(); done(m.payload.status === 'ok' ? 'ok' : JSON.stringify(m.payload.response).slice(0, 160)); } }; }); let live; for (let i = 0; i < 4 && live !== 'ok'; i++) { if (i) await new Promise((z) => setTimeout(z, 6000)); live = await join(); } say('live updates', live === 'ok', live);
  r = await js(await fetch(U + '/functions/v1/mati-passkey', { method: 'POST', body: '{"action":"start"}', headers: { ...h, Authorization: 'Bearer ' + tok } })); say('fingerprint set-up starts', r.ok && r.j?.rpId === 'mati.mindmaxgroup.com', r.j?.rpId ?? r.j?.error);
} catch (e) { say('finished', false, e.message); }
finally {
  // only this throw-away account is removed
  if (path) { const k = (await mgmt('GET', '/api-keys?reveal=true').catch(() => []))?.find?.((x) => x.type === 'secret' || x.name === 'service_role')?.api_key; const r = k && await fetch(`${U}/storage/v1/object/mati-faces/${path}`, { method: 'DELETE', headers: { apikey: k, Authorization: 'Bearer ' + k } }); say('picture removed', !!r?.ok, r?.status ?? ''); }
  await sql(`begin; do $x$ declare i uuid; r record; begin select id into i from auth.users where email = '${mail}'; if i is null then return; end if;
    for r in select c.conrelid::regclass t, a.attname f from pg_constraint c join pg_attribute a on a.attrelid = c.conrelid and a.attnum = c.conkey[1] where c.contype = 'f' and c.confrelid = 'mati.profiles'::regclass loop execute format('delete from %s where %I = $1', r.t, r.f) using i; end loop;
    delete from mati_private.challenges where user_id = i; delete from mati.profiles where id = i; delete from auth.users where id = i; end $x$; delete from mati_private.otps where phone = '${WHO}'; delete from mati_private.otp_log where phone = '${WHO}'; commit;`).catch((e) => say('clean-up', false, e.message + ' ' + String(e.text).slice(0, 200)));
  const [z] = await sql(`select (select count(*)::int from auth.users where email = '${mail}') u, (select count(*)::int from mati.profiles where email = '${WHO}') p, ${others} n`); say('test account gone', z.u === 0 && z.p === 0); say('other app has as many rows as before', String(z.n) === String(before), String(z.n - before));
}
console.log(bad ? `E2E: ${bad} BAD` : 'E2E: ALL OK'); process.exit(bad ? 1 : 0);
