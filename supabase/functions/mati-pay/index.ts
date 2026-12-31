// Online payment. EPS goes through the MindMax Pay hub; SSLCommerz is optional. Both only ever fill MATI's own trust account.
// A customer's bill (purpose sale/own) can be paid without an account; its long random number is the key.
// Hub request shape follows the reference used by the other MindMax apps (create / status, order_id, amount, return_url, eps_url).
import { appUrl, caller, env, Fail, rpc, serve } from '../_shared/util.ts';

async function hub(action: string, body: Record<string, unknown>) {
  const key = env('MINDMAX_SITE_KEY'); if (!key) throw new Fail('MINDMAX_SITE_KEY missing', 500);
  const r = await fetch(env('MINDMAX_HUB_URL', 'https://www.mindmaxgroup.com/api/pay-api'), { method: 'POST', signal: AbortSignal.timeout(20_000),
    headers: { 'Content-Type': 'application/json', 'x-site-key': key, Authorization: `Bearer ${key}` },
    body: JSON.stringify({ action, site_key: key, ...body }) }).catch(() => { throw new Fail('mindmax_unreachable', 502); });
  const j = await r.json().catch(() => ({}));
  if (!r.ok || j?.ok === false || j?.error) throw new Fail(String(j?.error ?? `hub_http_${r.status}`), 502);
  return j.data ?? j;
}
const ssl = () => env('SSLCZ_HOST', env('SSLCZ_LIVE') === 'true' ? 'https://securepay.sslcommerz.com' : 'https://sandbox.sslcommerz.com');
const isBill = (o: any) => o.purpose === 'sale' || o.purpose === 'own';
const back = (o: any, id: string) => `${appUrl()}/?${isBill(o) ? 'bill' : 'pay'}=${id}&back=1`;

async function sslStart(o: any, id: string) {
  if (!env('SSLCZ_STORE_ID')) throw new Fail('gateway_off');
  const u = `${env('SUPABASE_URL')}/functions/v1/mati-pay?o=${id}`;
  const f = new URLSearchParams({ store_id: env('SSLCZ_STORE_ID'), store_passwd: env('SSLCZ_STORE_PASSWORD'), total_amount: (o.amount / 100).toFixed(2), currency: 'BDT', tran_id: id,
    success_url: u, fail_url: u, cancel_url: u, cus_name: o.name || 'MATI', cus_email: 'pay@mindmaxgroup.com', cus_phone: o.phone || '01700000000', cus_add1: 'Bangladesh', cus_city: 'Dhaka', cus_country: 'Bangladesh',
    shipping_method: 'NO', product_name: 'MATI', product_category: 'general', product_profile: 'general' });
  const j = await (await fetch(`${ssl()}/gwprocess/v4/api.php`, { method: 'POST', body: f, signal: AbortSignal.timeout(20_000) })).json().catch(() => null);
  if (j?.status !== 'SUCCESS' || !j.GatewayPageURL) { console.error('sslcz', j?.failedreason); throw new Fail('gateway_failed', 502); }
  return j.GatewayPageURL;
}
/** Asks SSLCommerz itself about the order; the browser's word is never enough. */
async function sslPaid(id: string) {
  if (!env('SSLCZ_STORE_ID')) return null;
  const q = new URLSearchParams({ tran_id: id, store_id: env('SSLCZ_STORE_ID'), store_passwd: env('SSLCZ_STORE_PASSWORD'), format: 'json' });
  const j = await fetch(`${ssl()}/validator/api/merchantTransIDvalidationAPI.php?${q}`, { signal: AbortSignal.timeout(15_000) }).then((r) => r.json()).catch(() => null);
  const e = (j?.element ?? []).find((x: any) => ['VALID', 'VALIDATED'].includes(x.status) && x.tran_id === id && (x.currency_type ?? 'BDT') === 'BDT' && String(x.risk_level ?? '0') === '0');
  return e ? { amount: Math.round(Number(e.amount) * 100), txn: String(e.bank_tran_id ?? e.val_id) } : null;
}
async function status(o: any, id: string) {
  if (o.status !== 'pending' && o.status !== 'rejected') return o.status;
  const s = await sslPaid(id); if (s) return await rpc('s_order_paid', { p_order: id, p_amount: s.amount, p_txn: s.txn });
  const j = await hub('status', { order_id: id }).catch((e) => { if (env('SSLCZ_STORE_ID')) return {}; throw e; });
  if (!['paid', 'success', 'completed'].includes(String(j.status ?? j.payment_status ?? '').toLowerCase())) return o.status;
  return await rpc('s_order_paid', { p_order: id, p_amount: Math.round(Number(j.amount ?? 0) * 100), p_txn: String(j.txn ?? j.transaction_id ?? j.eps_txn ?? '') });
}

serve(async (req, b) => {
  // SSLCommerz sends the payer back here with a form post; we check, then return them to the app
  const came = new URL(req.url).searchParams.get('o');
  if (came) { const o = await rpc('s_order', { p_order: came }); if (!o) throw new Fail('not_found', 404); await status(o, came).catch((e) => console.error(e)); return new Response(null, { status: 303, headers: { Location: back(o, came) } }); }
  const id = String(b.order_id ?? ''), o = await rpc('s_order', { p_order: id });
  if (!o?.id || (!isBill(o) && o.user_id !== await caller(req))) throw new Fail('not_found', 404);
  if (b.action !== 'start') return { status: await status(o, id) };
  if (o.status !== 'pending') return { status: o.status };
  if (b.provider === 'ssl') return { url: await sslStart(o, id) };
  const bill = isBill(o), j = await hub('create', { order_id: id, amount: o.amount / 100, currency: 'BDT', product: 'MATI', return_url: back(o, id),
    customer_name: bill ? 'MATI customer' : o.name, customer_phone: bill ? '' : o.phone ?? '', customer: { name: bill ? 'MATI customer' : o.name, phone: bill ? '' : o.phone ?? '' } });
  const url = j.eps_url ?? j.url ?? j.redirect_url; if (!url) throw new Fail('hub_no_eps_url', 502);
  return { url };
});
