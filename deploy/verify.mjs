// After a deploy: is MATI answering, and is the other app's side as it was? Prints counts and yes/no only (public logs).
const REF = process.env.REF, T = process.env.SUPABASE_ACCESS_TOKEN, U = `https://${REF}.supabase.co`, KEY = 'sb_publishable_6QimPmWUE5Y38CYge5MntA_up5eqdzw'; // public key
const api = async (m, p, b) => { const r = await fetch(`https://api.supabase.com/v1/projects/${REF}${p}`, { method: m, body: b && JSON.stringify(b), headers: { Authorization: `Bearer ${T}`, 'Content-Type': 'application/json' } }); if (!r.ok) throw new Error(p + ' HTTP ' + r.status); return r.json(); };
let bad = 0; const say = (n, ok, x = '') => { if (!ok) bad++; console.log(`${ok ? 'OK  ' : 'BAD '} ${n} ${x}`); };
const [s] = (await api('POST', '/database/query', { query: `select (select count(*)::int from mati.unions) unions, (select count(*)::int from pg_tables where schemaname = 'mati') tables, (select count(*)::int from pg_tables where schemaname = 'mati' and not rowsecurity) open_tables,
  (select count(*)::int from storage.buckets where id like 'mati-%' and not public) buckets, (select count(*)::int from pg_policies where policyname like 'mati\\_%') policies,
  (select count(*)::int from pg_extension where extname in ('pg_cron','pg_net','vector','pg_trgm','pgcrypto')) ext, (select count(*)::int from pg_tables where schemaname = 'public') others` }));
say('unions', s.unions === 4537, s.unions); say('MATI tables', s.tables === 50, s.tables); say('tables without row security', s.open_tables === 0, s.open_tables); say('private buckets', s.buckets === 4, s.buckets); say('policies', s.policies === 9, s.policies);
say("other app's tables", s.others === 12, s.others); console.log('extensions present: ' + s.ext + ' of 5');
const jobs = await api('POST', '/database/query', { query: `select count(*)::int n from cron.job where jobname like 'mati-%'` }).catch(() => [{ n: -1 }]); say('daily job', jobs[0].n >= 1, jobs[0].n);
const schemas = (await api('GET', '/postgrest')).db_schema.split(',').map((x) => x.trim()); say('API schemas include public and mati', schemas.includes('public') && schemas.includes('mati'), schemas.length);
const fns = (await api('GET', '/functions')).filter((f) => f.slug.startsWith('mati-')); say('functions', fns.length === 9 && fns.every((f) => f.status === 'ACTIVE' && !f.verify_jwt), fns.length);
const h = { apikey: KEY, Authorization: 'Bearer ' + KEY, 'Content-Type': 'application/json' };
let r; for (let i = 0; i < 6; i++) { r = await fetch(U + '/rest/v1/rpc/m_public', { method: 'POST', body: '{}', headers: { ...h, 'Content-Profile': 'mati' } }); if (r.ok) break; await new Promise((z) => setTimeout(z, 5000)); } say('app can read public settings', r.ok, r.status);
r = await fetch(U + '/rest/v1/profiles?select=id&limit=1', { headers: { ...h, 'Accept-Profile': 'mati' } }); say('nobody can read MATI tables directly', !r.ok, r.status);
const O = { Origin: 'https://matibd.netlify.app' };
for (const [f, b, want] of [['account', { action: 'x' }, 'bad_request'], ['pay', { action: 'start', order_id: 'none' }, 'not_found'], ['receipt', {}, 'unauthorized'], ['passkey', { action: 'start' }, 'login_required'], ['scan', {}, 'login_required'], ['push', {}, 'not_allowed'], ['seal', {}, 'not_allowed'], ['search', { q: '' }, null], ['assist', { talk: [] }, 'bad_request']]) {
  r = await fetch(`${U}/functions/v1/mati-${f}`, { method: 'POST', body: JSON.stringify(b), headers: { ...h, ...O } }); const j = await r.json().catch(() => null);
  say('function ' + f, (want === null ? r.ok : j?.error === want) && r.headers.get('access-control-allow-origin') === O.Origin, r.status + ' ' + (j?.error ?? '')); }
console.log(bad ? `VERIFY: ${bad} BAD` : 'VERIFY: ALL OK'); process.exit(bad ? 1 : 0);
