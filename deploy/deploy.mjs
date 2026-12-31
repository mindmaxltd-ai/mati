// Puts MATI into the Supabase project it shares with ChakriBD. Everything of MATI's is in the schemas "mati" and "mati_private",
// in functions, buckets and jobs called mati-…, and in secrets called MATI_…. Nothing of the other app is read out, changed or removed.
// node deploy/deploy.mjs check   → looks only, changes nothing.      node deploy/deploy.mjs deploy   → database, secrets, API schema.
// The logs of a public repo are public: print counts and yes/no only, never the other app's names or data.
import { readdirSync, readFileSync } from 'node:fs';
const mode = process.argv[2], REF = process.env.REF, TOKEN = process.env.SUPABASE_ACCESS_TOKEN;
if (!['check', 'deploy'].includes(mode)) throw new Error('check or deploy?');
const stop = (m) => { console.log('STOP: ' + m); process.exit(1); };
if (!TOKEN) stop('the GitHub secret SUPABASE_ACCESS_TOKEN is missing');
async function api(method, path, body) {
  const r = await fetch(`https://api.supabase.com/v1/projects/${REF}${path}`, { method, body: body && JSON.stringify(body), headers: { Authorization: `Bearer ${TOKEN}`, 'Content-Type': 'application/json' } });
  const t = await r.text(); if (!r.ok) { const e = new Error(`HTTP ${r.status}`); e.status = r.status; e.text = t.slice(0, 300); throw e; }
  try { return JSON.parse(t); } catch { return null; }
}
const sql = (query) => api('POST', '/database/query', { query });

const p = await api('GET', '').catch((e) => stop(e.status === 401 ? 'Supabase does not accept the token (wrong or expired)' : e.status === 403 || e.status === 404 ? 'the token cannot see this project: make it in the account that owns ChakriBD' : `project: ${e.message}`));
console.log(`project found: yes, status ${p.status}`); if (p.status !== 'ACTIVE_HEALTHY') stop('the project is not healthy');
const files = readdirSync('db/migrations').filter((f) => f.endsWith('.sql')).sort();
const [s] = await sql(`select
  to_regnamespace('mati') is not null mati, to_regnamespace('mati_private') is not null priv, to_regclass('mati_private.migrations') is not null led,
  (select count(*)::int from storage.buckets where id in ('mati-files','mati-kyc','mati-shop','mati-faces')) buckets,
  (select count(*)::int from pg_extension e join pg_namespace n on n.oid = e.extnamespace where e.extname in ('vector','pg_trgm','pgcrypto') and n.nspname <> 'extensions') elsewhere,
  (select count(*)::int from pg_trigger where tgrelid = 'auth.users'::regclass and not tgisinternal) auth_triggers,
  (select count(*)::int from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relkind = 'r') other_tables`).catch((e) => stop(`database: ${e.message}`));
const done = s.led ? (await sql('select name from mati_private.migrations')).map((x) => x.name) : [];
const rest = await api('GET', '/postgrest').catch((e) => stop(`API settings: ${e.message}`)), schemas = String(rest.db_schema ?? '').split(',').map((x) => x.trim()).filter(Boolean);
const fns = await api('GET', '/functions').catch((e) => stop(`functions: ${e.message}`)), sec = await api('GET', '/secrets').catch((e) => stop(`secrets: ${e.message}`));
console.log(`other app's tables: ${s.other_tables} (left alone)\nMATI database steps done: ${done.length} of ${files.length}\nMATI functions there: ${fns.filter((f) => f.slug.startsWith('mati-')).length}\nMATI secrets there: ${sec.filter((x) => x.name.startsWith('MATI_')).length}\nschema "mati" open to the API: ${schemas.includes('mati')}\nthe other app's triggers on new accounts: ${s.auth_triggers}\nextensions outside "extensions": ${s.elsewhere}`);
const names = ['APP_URL', 'SMS_API_KEY', 'RESEND_API_KEY', 'RESEND_FROM', 'RECEIPT_SECRET', 'MINDMAX_SITE_KEY', 'EMBED_API_KEY', 'OPENAI_API_KEY', 'ANTHROPIC_API_KEY', 'SSLCZ_STORE_ID', 'SSLCZ_STORE_PASSWORD', 'SSLCZ_LIVE'];
for (const n of names) console.log(`${process.env[n] ? 'given  ' : 'missing'} ${n}`);
if ((s.mati || s.priv || s.buckets) && !s.led) stop('something called "mati" exists that this script did not make');
if (s.elsewhere) stop('vector, pg_trgm or pgcrypto is installed outside the schema "extensions"');
if (!schemas.length) stop('could not read the list of API schemas');
if (mode === 'check') { console.log('CHECK OK. Nothing was changed.'); process.exit(0); }

await sql(`begin; create schema if not exists mati_private; create table if not exists mati_private.migrations (name text primary key, at timestamptz not null default now()); commit;`);
for (const f of files) {
  if (done.includes(f)) continue;
  // one transaction per file, noted down in the same one: a file is either in completely or not at all
  await sql(`begin;\n${readFileSync('db/migrations/' + f, 'utf8').replace(/^set search_path/, 'set local search_path')}\n;insert into mati_private.migrations (name) values ('${f}');\ncommit;`).catch((e) => stop(`${f}: ${e.message} ${e.text}`));
  console.log('done ' + f);
}
const put = names.filter((n) => process.env[n]).map((n) => ({ name: 'MATI_' + n, value: process.env[n] }));
if (put.length) await api('POST', '/secrets', put).catch((e) => stop(`secrets: ${e.message}`));
if (!schemas.includes('mati')) await api('PATCH', '/postgrest', { db_schema: [...schemas, 'mati'].join(',') }).catch((e) => stop(`API settings: ${e.message}`));
await sql(`notify pgrst, 'reload schema'`);
console.log(`DATABASE READY. Secrets set: ${put.length}`);
