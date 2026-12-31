// The MindMax Collector phone posts each "money received" SMS here. It matches TrxID + amount + sender.
import { env, Fail, rpc, same, serve } from '../_shared/util.ts';

const amt = (s: string) => Math.round(Number(s.replace(/,/g, '')) * 100);
/** Reads a merchant SMS. Returns null for anything that is not clearly money coming in. */
export function read(from: string, text: string) {
  const f = from.toLowerCase(), method = f.includes('bkash') ? 'bkash' : f.includes('nagad') ? 'nagad' : f.includes('rocket') || f.includes('16216') ? 'rocket' : null;
  if (!method || !/receiv|credited|cash.?in|money received/i.test(text) || /\bsent\b|cash out|debited/i.test(text)) return null;
  const a = text.match(/(?:Tk|BDT|৳)\.?\s*([\d,]+(?:\.\d{1,2})?)/i), t = text.match(/(?:TrxID|TxnID|Txn ?ID|Trx ?ID)\s*[:#]?\s*([A-Z0-9]{6,20})/i);
  if (!a || !t) return null;
  return { method, trx: t[1].toUpperCase(), amount: amt(a[1]), sender: text.match(/\b(01[3-9]\d{8})\b/)?.[1] ?? null };
}

serve(async (req, b) => {
  const secret = env('RECEIPT_SECRET'), got = req.headers.get('x-receipt-secret') ?? String(b.secret ?? b.password ?? '');
  if (secret.length < 16 || !await same(secret, got)) throw new Fail('unauthorized', 401);
  const r = read(String(b.from ?? b.sender ?? b.method ?? ''), String(b.message ?? b.text ?? b.sms ?? b.body ?? ''));
  if (!r || !(r.amount > 0)) return { status: 'ignored' };
  return { status: await rpc('s_receipt', { p_method: r.method, p_trx: r.trx, p_amount: r.amount, p_sender: r.sender }) };
});
