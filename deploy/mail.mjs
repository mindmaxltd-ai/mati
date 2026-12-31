// Resend for mati.mindmaxgroup.com: adds the domain, puts its DNS records in Netlify, asks Resend to verify. Only ever adds; never changes or deletes.
// Needs the GitHub secrets RESEND_API_KEY (full access, for this once) and NETLIFY_AUTH_TOKEN (without it the records are only printed).
import { appendFileSync } from 'node:fs';
const D = 'mati.mindmaxgroup.com', ZONE = 'mindmaxgroup.com', RK = process.env.RESEND_API_KEY, NK = process.env.NETLIFY_AUTH_TOKEN;
const say = (x) => { console.log('MAIL ' + x); if (process.env.GITHUB_STEP_SUMMARY) appendFileSync(process.env.GITHUB_STEP_SUMMARY, x + '\n\n'); }, stop = (x) => { say('STOP: ' + x); process.exit(1); };
const wait = (s) => new Promise((r) => setTimeout(r, s * 1000));
const call = (base, key) => async (method, path, body) => { const r = await fetch(base + path, { method, body: body && JSON.stringify(body), headers: { Authorization: `Bearer ${key}`, 'Content-Type': 'application/json', 'User-Agent': 'mati-deploy' } });
  const j = await r.json().catch(() => null); if (!r.ok) { const e = new Error(`HTTP ${r.status} ${j?.name ?? ''} ${String(j?.message ?? '').slice(0, 160)}`); e.status = r.status; throw e; } await wait(0.6); return j; };
say(`RESEND_API_KEY ${RK ? 'given' : 'missing'}, NETLIFY_AUTH_TOKEN ${NK ? 'given' : 'missing'}`); if (!RK) process.exit(0);
const resend = call('https://api.resend.com', RK), netlify = call('https://api.netlify.com/api/v1', NK);
const list = await resend('GET', '/domains').catch((e) => stop('Resend: ' + e.message));
let d = list.data.find((x) => x.name === D);
if (!d) { d = await resend('POST', '/domains', { name: D }).catch((e) => stop('Resend, adding the domain: ' + e.message)); say('domain added to Resend'); }
d = await resend('GET', '/domains/' + d.id); say(`Resend status: ${d.status}`);
const rows = d.records.filter((r) => ['TXT', 'MX', 'CNAME'].includes(r.type)).map((r) => ({ type: r.type, hostname: r.name.endsWith(ZONE) ? r.name : /(^|\.)mati$/.test(r.name) ? `${r.name}.${ZONE}` : `${r.name}.${D}`, value: r.value, ...(r.type === 'MX' && { priority: Number(r.priority ?? 10) }) }));
for (const r of rows) say(`record: ${r.type} | ${r.hostname} | ${r.value}${r.priority ? ' | priority ' + r.priority : ''}`);
if (d.status === 'verified') { say('DOMAIN VERIFIED'); process.exit(0); }
if (NK) {
  const zone = (await netlify('GET', '/dns_zones').catch((e) => stop('Netlify: ' + e.message))).find((z) => z.name === ZONE); if (!zone) stop('Netlify does not hold the DNS of ' + ZONE);
  const have = await netlify('GET', `/dns_zones/${zone.id}/dns_records`);
  for (const r of rows) { if (!r.hostname.endsWith('.' + D)) stop('unexpected record name ' + r.hostname);
    const same = have.filter((h) => h.hostname === r.hostname && h.type === r.type); if (same.some((h) => h.value.replace(/\.$/, '') === r.value.replace(/\.$/, ''))) { say('already there: ' + r.hostname); continue; }
    if (same.length) stop(`another ${r.type} record is already at ${r.hostname}; left alone`);
    await netlify('POST', `/dns_zones/${zone.id}/dns_records`, { ...r, ttl: 3600 }).catch((e) => stop(`Netlify, ${r.hostname}: ${e.message}`)); say('added to DNS: ' + r.type + ' ' + r.hostname); }
  await wait(20);
}
await resend('POST', `/domains/${d.id}/verify`).catch((e) => say('verify: ' + e.message));
for (let i = 0; i < 16; i++) { await wait(15); d = await resend('GET', '/domains/' + d.id); if (['verified', 'failed'].includes(d.status)) break; }
say(d.status === 'verified' ? 'DOMAIN VERIFIED' : `Resend status now: ${d.status}`);
