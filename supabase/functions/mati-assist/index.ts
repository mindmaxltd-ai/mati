// "মাটি AI": answers questions with a low-cost OpenAI model. It can only talk: it has no way to move money or change anything.
import { appUrl, caller, env, Fail, rpc, serve } from '../_shared/util.ts';
import { ABOUT, SCREENS } from './about.ts';

const schema = { type: 'object', additionalProperties: false, required: ['mood', 'answer', 'screen'], properties: {
  mood: { type: 'string', enum: ['calm', 'worried', 'upset', 'sad', 'happy', 'confused', 'crisis'], description: 'How the person seems to feel, from their words only' },
  answer: { type: 'string', description: 'The answer, plain text, no markdown' }, screen: { type: 'string', enum: ['none', ...Object.keys(SCREENS)], description: 'One app screen that helps with this question, else none' } } };

serve(async (req, b) => {
  if (!env('OPENAI_API_KEY')) throw new Fail('ai_off');
  const auth = req.headers.get('authorization') ?? '', anon = auth.startsWith('Bearer sb_publishable_') || auth.endsWith(env('SUPABASE_ANON_KEY'));
  const me = anon ? null : await caller(req), ip = (req.headers.get('x-forwarded-for') ?? '').split(',')[0].trim() || 'none';
  const talk = (Array.isArray(b.talk) ? b.talk : []).slice(-8).map((m: { me?: boolean; text?: unknown }) => ({ role: m.me ? 'user' : 'assistant', content: String(m.text ?? '').slice(0, 800) })).filter((m: { content: string }) => m.content.trim());
  if (talk.at(-1)?.role !== 'user') throw new Fail('bad_request');
  const f = await rpc('s_assist', { p_user: me, p_ip: ip });
  const now = `Language to answer in: ${b.lang === 'en' ? 'English' : 'Bangla'} unless the person writes in another. Today in Dhaka: ${new Date(Date.now() + 216e5).toISOString().slice(0, 10)}. Site: ${appUrl()}.
Current settings (amounts in poisha, 100 poisha = 1 taka; shares and *_bps are in hundredths of a percent): ${JSON.stringify(f.rules)}
${f.person ? `The person asking (their own account, amounts in taka): ${JSON.stringify(f.person)}` : 'The person asking is a visitor without an account.'}`;
  const r = await fetch(env('CHAT_URL', 'https://api.openai.com/v1/chat/completions'), { method: 'POST', signal: AbortSignal.timeout(40_000), headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${env('OPENAI_API_KEY')}` },
    body: JSON.stringify({ model: env('CHAT_MODEL', 'gpt-6-luna'), reasoning_effort: env('CHAT_EFFORT', 'low'), max_completion_tokens: 2000, store: false,
      response_format: { type: 'json_schema', json_schema: { name: 'reply', strict: true, schema } }, messages: [{ role: 'system', content: ABOUT }, { role: 'system', content: now }, ...talk] }) }).catch(() => null);
  const j = await r?.json().catch(() => null), c = j?.choices?.[0];
  if (!r?.ok || c?.finish_reason !== 'stop') { console.error('assist', r?.status, j?.error?.message ?? c?.finish_reason); throw new Fail('ai_failed', 502); }
  if (c.message.refusal) return { answer: b.lang === 'en' ? 'I cannot help with that one.' : 'এটাতে সাহায্য করতে পারছি না।', screen: 'none' };
  let d; try { d = JSON.parse(c.message.content); } catch { throw new Fail('ai_failed', 502); }
  return { mood: String(d.mood ?? 'calm'), answer: String(d.answer ?? '').slice(0, 3000), screen: d.screen in SCREENS ? d.screen : 'none' };
});
