// Live server: a small Supabase client (auth + rpc + edge functions). No library needed.
window.LiveApi = (() => {
  const C = window.MATI, KEY = 'mati.session';
  let ses = null; try { ses = JSON.parse(localStorage.getItem(KEY) || sessionStorage.getItem(KEY) || 'null'); } catch {}
  const save = (s, keep) => { ses = s; try { localStorage.removeItem(KEY); sessionStorage.removeItem(KEY);
    if (s) (keep ? localStorage : sessionStorage).setItem(KEY, JSON.stringify({ ...s, keep })); } catch {} };
  const err = c => { const e = new Error(c); e.code = c; return e; };
  // MATI shares its Supabase project with another app: own schema, functions, buckets and live topics, all named mati
  const FN = '/functions/v1/mati-', B = b => 'mati-' + b;
  async function http(path, body, token) {
    let r; try { r = await fetch(C.SUPABASE_URL + path, { method: 'POST', body: JSON.stringify(body || {}),
      headers: { 'Content-Type': 'application/json', ...(path.startsWith('/rest/') && { 'Content-Profile': 'mati' }), apikey: C.SUPABASE_ANON_KEY, Authorization: 'Bearer ' + (token || C.SUPABASE_ANON_KEY) } }); } catch { throw err('offline'); }
    const j = await r.json().catch(() => null);
    if (!r.ok) { const e = err(j?.message || j?.error || j?.error_code || 'server_error'); e.http = r.status; throw e; }
    return j;
  }
  // same rule as authMail in supabase/functions/_shared/util.ts
  const mail = async p => { p = p.trim().toLowerCase(); const at = '@' + C.AUTH_EMAIL_DOMAIN; if (!p.includes('@')) return p + at;
    return 'e' + [...new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(p)))].slice(0, 20).map(x => x.toString(16).padStart(2, '0')).join('') + at; };
  const chat = { ws: null, on: new Set(), ref: 1 };
  const take = (j, keep) => save({ at: j.access_token, rt: j.refresh_token, exp: Date.now() + (j.expires_in - 60) * 1000 }, keep);
  let refreshing = null;
  async function token() {
    if (!ses) throw err('login_required');
    if (Date.now() > ses.exp) {
      refreshing ||= http('/auth/v1/token?grant_type=refresh_token', { refresh_token: ses.rt }).then(j => take(j, ses.keep)).finally(() => { refreshing = null; });
      try { await refreshing; } catch (e) { if (e.code !== 'offline') { save(null); throw err('login_required'); } throw e; }
    }
    return ses.at;
  }
  return {
    demo: false, ready: () => !!(C.SUPABASE_URL && C.SUPABASE_ANON_KEY), signedIn: () => !!ses,
    async login(phone, password, keep) { try { take(await http('/auth/v1/token?grant_type=password', { email: await mail(phone), password }), keep); } catch (e) { throw e.http === 400 ? err('wrong_login') : e; } },
    logout() { const t = ses?.at; save(null); chat.ws?.close(); if (t) http('/auth/v1/logout', {}, t).catch(() => {}); },
    otp: (phone, purpose) => http(FN + 'account', { action: 'code', phone, purpose }),
    signup: d => http(FN + 'account', { action: 'signup', ...d }),
    reset: d => http(FN + 'account', { action: 'reset', ...d }),
    async rpc(fn, args) { return http('/rest/v1/rpc/' + fn, args, await token()); },
    open: (fn, args) => http('/rest/v1/rpc/' + fn, args), fnOpen: (name, body) => http(FN + name, body),     // visitors, no sign-in
    async put(bucket, path, blob) { let x; try { x = await fetch(`${C.SUPABASE_URL}/storage/v1/object/${B(bucket)}/${path}`, { method: 'POST', body: blob, headers: { apikey: C.SUPABASE_ANON_KEY, Authorization: 'Bearer ' + await token(), 'Content-Type': blob.type || 'application/octet-stream' } }); } catch { throw err('offline'); } if (!x.ok) throw err((await x.json().catch(() => null))?.message || 'upload_failed'); },
    async get(bucket, path) { const x = await fetch(`${C.SUPABASE_URL}/storage/v1/object/authenticated/${B(bucket)}/${path}`, { headers: { apikey: C.SUPABASE_ANON_KEY, Authorization: 'Bearer ' + await token() } }); if (!x.ok) throw err('not_found'); return URL.createObjectURL(await x.blob()); },
    onLook() {},
    /** Supabase Realtime (private broadcast). The messages are empty; they only mean "fetch again". If it fails, the 20-second refresh still works. */
    async listen(topics) {
      topics = topics.map(t => 'mati:' + t);
      try {
        if (!chat.ws || chat.ws.readyState > 1) { chat.on.clear(); chat.ws = new WebSocket(C.SUPABASE_URL.replace(/^http/, 'ws') + '/realtime/v1/websocket?vsn=1.0.0&apikey=' + encodeURIComponent(C.SUPABASE_ANON_KEY));
          chat.ws.onmessage = e => { const m = JSON.parse(e.data); if (m.event === 'broadcast') this.onLook(); }; clearInterval(chat.beat); chat.beat = setInterval(() => chat.ws.readyState === 1 && chat.ws.send(JSON.stringify({ topic: 'phoenix', event: 'heartbeat', payload: {}, ref: String(chat.ref++) })), 25000); return; }
        if (chat.ws.readyState !== 1) return; const t = await token(), say = (topic, event, payload) => chat.ws.send(JSON.stringify({ topic: 'realtime:' + topic, event, payload, ref: String(chat.ref++), join_ref: '1' }));
        for (const x of [...chat.on]) if (!topics.includes(x)) { say(x, 'phx_leave', {}); chat.on.delete(x); }
        for (const x of topics) if (!chat.on.has(x)) { say(x, 'phx_join', { config: { broadcast: { self: false, ack: false }, presence: { key: '' }, private: true }, access_token: t }); chat.on.add(x); }
        if (chat.tok !== t) { if (chat.tok) for (const x of chat.on) say(x, 'access_token', { access_token: t }); chat.tok = t; }
      } catch {}
    },
    async fn(name, body) { return http(FN + name, body, await token()); },
  };
})();
