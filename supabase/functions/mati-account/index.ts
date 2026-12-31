// Sign-up and password reset. The contact is a mobile number (code by SMS, sms.net.bd) or an e-mail address (code by e-mail, Resend).
import { admin, authMail, env, Fail, rpc, serve } from '../_shared/util.ts';

async function sms(to: string, msg: string) {
  const b = new URLSearchParams({ api_key: env('SMS_API_KEY'), msg, to: '88' + to });
  if (env('SMS_SENDER_ID')) b.set('sender_id', env('SMS_SENDER_ID'));
  const r = await fetch(env('SMS_API_URL', 'https://api.sms.net.bd/sendsms'), { method: 'POST', body: b }).catch(() => null);
  const j = await r?.json().catch(() => null);
  if (!r?.ok || j?.error) { console.error('sms', j?.error, j?.msg); throw new Fail('sms_failed', 502); }
}

async function email(to: string, code: string) {
  const r = await fetch(env('RESEND_API_URL', 'https://api.resend.com/emails'), { method: 'POST', headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${env('RESEND_API_KEY')}` },
    body: JSON.stringify({ from: env('RESEND_FROM', 'MATI <no-reply@mindmaxgroup.com>'), to: [to], subject: `MATI কোড: ${code}`, text: `আপনার MATI কোড: ${code}\n৫ মিনিট চলবে। কোডটি কাউকে বলবেন না, মাটির কেউ কখনো চাইবে না।\n\nYour MATI code is ${code}. It works for 5 minutes. Never share it.` }) }).catch(() => null);
  if (!r?.ok) { console.error('email', r?.status, await r?.text().catch(() => '')); throw new Fail('email_failed', 502); }
}

serve(async (req, b) => {
  const phone = String(b.phone ?? '').trim().toLowerCase(), purpose = b.action === 'code' ? b.purpose : b.action;
  if (!['signup', 'reset'].includes(purpose)) throw new Fail('bad_request');
  if (b.action === 'code') {
    const ip = (req.headers.get('x-forwarded-for') ?? '').split(',')[0].trim() || 'none';
    const code = await rpc('s_otp_new', { p_phone: phone, p_purpose: purpose, p_ip: ip });
    if (phone.includes('@')) await email(phone, code);
    else await sms(phone, `MATI কোড: ${code}\n৫ মিনিট চলবে। কোডটি কাউকে বলবেন না, মাটির কেউ কখনো চাইবে না।`);
    return { ok: true };
  }
  const password = String(b.password ?? ''), name = String(b.name ?? '').trim();
  if (password.length < 8) throw new Fail('weak_password');
  if (purpose === 'signup' && name.length < 2) throw new Fail('name_required');
  if (!await rpc('s_otp_check', { p_phone: phone, p_purpose: purpose, p_code: String(b.code ?? '') })) throw new Fail('bad_code');
  if (purpose === 'signup') {
    const email = await authMail(phone), stray = await rpc('s_stray', { p_email: email });
    if (stray) await admin('DELETE', `users/${stray}`);
    const u = await admin('POST', 'users', { email, password, email_confirm: true, app_metadata: { app: 'mati' } });
    try { await rpc('s_profile', { p_id: u.id, p_phone: phone, p_name: name }); }
    catch (e) { await admin('DELETE', `users/${u.id}`).catch(() => {}); throw e; }
  } else {
    const id = await rpc('s_uid', { p_phone: phone });
    await admin('PUT', `users/${id}`, { password });
  }
  return { ok: true };
});
