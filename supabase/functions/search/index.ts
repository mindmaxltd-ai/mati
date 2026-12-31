// Meaning-based search of funding requests (pgvector). Without EMBED_API_KEY it falls back to word search, so the page always works.
import { env, rpc, serve } from '../_shared/util.ts';

async function embed(input: string[]): Promise<string[] | null> {
  const key = env('EMBED_API_KEY') || env('OPENAI_API_KEY'); if (!key || !input.length) return null;
  const r = await fetch(env('EMBED_URL', 'https://api.openai.com/v1/embeddings'), { method: 'POST', signal: AbortSignal.timeout(8000), headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${key}` },
    body: JSON.stringify({ model: env('EMBED_MODEL', 'text-embedding-3-small'), input, dimensions: 384 }) }).catch(() => null);
  const j = await r?.json().catch(() => null);
  if (!r?.ok || j?.data?.length !== input.length) { console.error('embed', r?.status, j?.error?.message); return null; }
  return j.data.map((d: { embedding: number[] }) => JSON.stringify(d.embedding));
}
serve(async (_req, b) => {
  const q = String(b.q ?? '').trim().slice(0, 200), union = Number.isInteger(b.union) ? b.union : null;
  const todo = await rpc('s_embed_todo', {}) as { id: number; text: string }[];       // new requests get their vector here
  const v = await embed(todo.map((t) => t.text));
  if (v) await Promise.all(todo.map((t, i) => rpc('s_embed', { p_id: t.id, p_vec: v[i] })));
  const e = q ? await embed([q]) : null;
  return await rpc('m_feed', { p_union: union, p_q: q || null, p_vec: e?.[0] ?? null });
});
