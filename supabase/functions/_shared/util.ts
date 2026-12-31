// Shared by all functions. Uses only fetch, so there is nothing to install.
// This project is shared with another app, so MATI's own secrets all start with MATI_ and its database lives in the schema "mati".
export const env = (k: string, d = '') => Deno.env.get(k.startsWith('SUPABASE_') ? k : 'MATI_' + k) ?? d;
const allowed = () => env('APP_URL').split(',').map((s) => s.trim().replace(/\/$/, '')).filter(Boolean);
export const cors = (req: Request) => {
  const o = req.headers.get('origin') ?? '';
  return { 'Access-Control-Allow-Origin': allowed().includes(o) || o === 'https://localhost' /* the Android app */ ? o : allowed()[0] ?? '', Vary: 'Origin',
    'Access-Control-Allow-Headers': 'authorization, apikey, content-type', 'Access-Control-Allow-Methods': 'POST, OPTIONS' };
};
export class Fail extends Error { constructor(public code: string, public status = 400) { super(code); } }
export const appUrl = () => allowed()[0];

/** Calls a database function with the service key. */
export async function rpc(fn: string, args: Record<string, unknown>) {
  const key = env('SUPABASE_SERVICE_ROLE_KEY');
  const r = await fetch(`${env('SUPABASE_URL')}/rest/v1/rpc/${fn}`, { method: 'POST', body: JSON.stringify(args),
    headers: { 'Content-Type': 'application/json', 'Content-Profile': 'mati', apikey: key, Authorization: `Bearer ${key}` } });
  const j = await r.json().catch(() => null);
  if (!r.ok) throw new Fail(j?.message ?? 'server_error');
  return j;
}
/** Auth admin API. */
export async function admin(method: string, path: string, body?: unknown) {
  const key = env('SUPABASE_SERVICE_ROLE_KEY');
  const r = await fetch(`${env('SUPABASE_URL')}/auth/v1/admin/${path}`, { method, body: body ? JSON.stringify(body) : undefined,
    headers: { 'Content-Type': 'application/json', apikey: key, Authorization: `Bearer ${key}` } });
  const j = await r.json().catch(() => null);
  if (!r.ok) throw new Fail(j?.error_code === 'weak_password' ? 'weak_password' : j?.error_code === 'email_exists' ? 'phone_exists' : 'server_error');
  return j;
}
/** Who is calling? Asks Supabase, never trusts the token's text. */
export async function caller(req: Request): Promise<string> {
  const t = req.headers.get('authorization') ?? '';
  const r = await fetch(`${env('SUPABASE_URL')}/auth/v1/user`, { headers: { apikey: env('SUPABASE_ANON_KEY'), Authorization: t } });
  const j = await r.json().catch(() => null);
  if (!r.ok || !j?.id) throw new Fail('login_required', 401);
  return j.id;
}
/** The address MATI signs in with. Never the person's real e-mail: the other app may already have an account under it. Same rule in web/api.js. */
export async function authMail(p: string) {
  const at = '@mati.mindmaxgroup.com'; if (!p.includes('@')) return p + at;
  const h = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(p)));
  return 'e' + [...h].slice(0, 20).map((x) => x.toString(16).padStart(2, '0')).join('') + at;
}
export async function same(a: string, b: string) {   // constant time
  const h = async (s: string) => new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s)));
  const [x, y] = await Promise.all([h(a), h(b)]); let d = 0; for (let i = 0; i < x.length; i++) d |= x[i] ^ y[i]; return d === 0;
}
export const serve = (run: (req: Request, body: Record<string, any>) => Promise<unknown>) => Deno.serve(async (req) => {
  const h = { ...cors(req), 'Content-Type': 'application/json' };
  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: h });
  try {
    if (req.method !== 'POST') throw new Fail('bad_request', 405);
    const out = await run(req, await req.json().catch(() => ({})));
    return out instanceof Response ? out : new Response(JSON.stringify(out), { headers: h });
  } catch (e) {
    const f = e instanceof Fail ? e : null; if (!f) console.error(e);
    return new Response(JSON.stringify({ error: f?.code ?? 'server_error' }), { status: f?.status ?? 500, headers: h });
  }
});
