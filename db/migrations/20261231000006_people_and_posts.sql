set search_path = mati, extensions;
-- Sign-up by mobile OR e-mail · the solopreneur's final click · public "funding wanted" board per union · search · live updates
set check_function_bodies = off;
create extension if not exists vector with schema extensions;
create extension if not exists pg_trgm with schema extensions;

-- ───────────── one contact is enough, either kind ─────────────
alter table profiles alter column phone drop not null, add column email text unique, add constraint one_contact check (phone is not null or email is not null);
create index on profiles (phone text_pattern_ops); create index on profiles (email text_pattern_ops);
insert into mati_private.config values ('superadmin_emails', 'mindmaxltd@gmail.com');
create function mati_private.is_mail(c text) returns boolean language sql immutable as $$ select c ~ '^[a-z0-9._%+-]{1,64}@[a-z0-9.-]{1,190}\.[a-z]{2,24}$' $$;
create function mati_private.person(c text) returns uuid language sql stable set search_path = mati as $$ select id from profiles where phone = c or email = lower(c) $$;

create or replace function mati.s_otp_new(p_phone text, p_purpose text, p_ip text) returns text language plpgsql security definer set search_path = mati, extensions as $$
declare c text; u uuid; begin   -- p_phone is a mobile number or an e-mail address
  if p_phone !~ '^01[3-9][0-9]{8}$' and not mati_private.is_mail(p_phone) then raise exception 'bad_contact'; end if;
  u := mati_private.person(p_phone);
  if p_purpose = 'signup' and u is not null then raise exception 'phone_exists'; end if;
  if p_purpose = 'reset' and u is null then raise exception 'no_such_user'; end if;
  if exists (select 1 from mati_private.otps where phone = p_phone and purpose = p_purpose and sent_at > now() - interval '60 seconds') then raise exception 'wait_a_minute'; end if;
  if (select count(*) from mati_private.otp_log where phone = p_phone and at > now() - interval '1 day') >= 6 or (select count(*) from mati_private.otp_log where ip = p_ip and at > now() - interval '1 hour') >= 20 then raise exception 'too_many_codes'; end if;
  c := lpad((('x' || encode(gen_random_bytes(4), 'hex'))::bit(32)::bigint % 1000000)::text, 6, '0');
  insert into mati_private.otps values (p_phone, p_purpose, encode(hmac(c, p_phone || (select value from mati_private.config where key = 'otp_pepper'), 'sha256'), 'hex'), now() + interval '5 minutes', 0, now())
    on conflict (phone, purpose) do update set code_hash = excluded.code_hash, expires_at = excluded.expires_at, tries = 0, sent_at = now();
  insert into mati_private.otp_log values (p_phone, p_ip); return c; end $$;
create or replace function mati.s_profile(p_id uuid, p_phone text, p_name text) returns void language plpgsql security definer set search_path = mati as $$
declare m boolean := mati_private.is_mail(p_phone); begin
  insert into profiles (id, phone, email, name) values (p_id, case when not m then p_phone end, case when m then p_phone end, left(trim(p_name), 80));
  if p_phone = any (string_to_array((select value from mati_private.config where key = case when m then 'superadmin_emails' else 'superadmin_phones' end), ',')) then insert into roles values (p_id, 'superadmin', null); end if; end $$;
create or replace function mati.s_uid(p_phone text) returns uuid language sql stable security definer set search_path = mati as $$ select mati_private.person(p_phone) $$;

create or replace function mati.m_find(p_q text) returns jsonb language plpgsql stable security definer set search_path = mati as $$ declare q text := lower(trim(p_q)); begin perform mati_private.need('superadmin');
  if length(q) < 5 then return '[]'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'phone', coalesce(p.phone, p.email), 'kyc', p.kyc, 'nid4', p.nid_last4, 'suspended', p.suspended, 'union_id', p.union_id, 'roles', (select coalesce(jsonb_agg(jsonb_build_object('role', role, 'union_id', union_id)), '[]') from roles where user_id = p.id)))
    from (select * from profiles where starts_with(phone, q) or starts_with(email, q) limit 20) p), '[]'); end $$;
alter function mati.m_role(text, text, int, boolean) set schema mati_private; alter function mati_private.m_role(text, text, int, boolean) rename to role0;
create function mati.m_role(p_phone text, p_role text, p_union int, p_on boolean default true) returns void language plpgsql security definer set search_path = mati as $$
declare t uuid; had text; begin perform mati_private.need('superadmin'); t := mati_private.person(p_phone); if t is null then raise exception 'no_such_user'; end if;
  select phone into had from profiles where id = t;
  if had is null then update profiles set phone = 'x' || t where id = t; perform mati_private.role0('x' || t, p_role, p_union, p_on); update profiles set phone = null where id = t;
  else perform mati_private.role0(had, p_role, p_union, p_on); end if; end $$;
alter function mati.m_me() set schema mati_private; alter function mati_private.m_me() rename to me0;
create function mati.m_me() returns jsonb language plpgsql security definer set search_path = mati as $$ declare j jsonb := mati_private.me0(); begin
  return j || jsonb_build_object('email', (select email from profiles where id = auth.uid()), 'solo', (select name from profiles where id = mati_private.solo_of((j->>'union_id')::int))); end $$;

-- ───────────── funding wanted: one public page per union ─────────────
create table posts (
  id bigint generated by default as identity primary key, business_id bigint not null references businesses, union_id int not null references unions,
  title text not null, body text not null default '', need bigint not null check (need > 0), until timestamptz not null,
  status text not null default 'open' check (status in ('open','closed')), created_at timestamptz not null default now(),
  words text not null default '', vec extensions.vector(384)
);
create index on posts (union_id, id desc) where status = 'open';
create index on posts using hnsw (vec extensions.vector_cosine_ops);
create index on posts using gin (words extensions.gin_trgm_ops);
alter table posts enable row level security; revoke all on posts from anon, authenticated;
alter table investments add column post_id bigint references posts;
create index on investments (post_id) where post_id is not null;

create function mati.m_post(p_business bigint, p_title text, p_body text, p_need bigint, p_days int) returns bigint language plpgsql security definer set search_path = mati as $$
declare b businesses := mati_private.my_shop(p_business); r bigint; u unions; begin
  if b.status <> 'approved' then raise exception 'business_not_open'; end if;
  if length(trim(coalesce(p_title, ''))) < 5 then raise exception 'write_more'; end if;
  if p_need is null or p_need < 100000 or p_need > b.want then raise exception 'over_business_limit'; end if;
  if (select count(*) from posts where business_id = b.id and status = 'open' and until > now()) >= 3 then raise exception 'too_many_pending'; end if;
  select * into u from unions where id = b.union_id;
  insert into posts (business_id, union_id, title, body, need, until, words) values (b.id, b.union_id, left(trim(p_title), 120), left(coalesce(p_body, ''), 2000), p_need, now() + make_interval(days => greatest(1, least(coalesce(p_days, 14), 60))),
    lower(concat_ws(' ', p_title, p_body, b.name, b.category, b.about, u.name_bn, u.name_en, u.upazila_bn, u.upazila_en, u.district_bn, u.district_en))) returning id into r;
  return r; end $$;
create function mati.m_post_close(p_id bigint) returns void language plpgsql security definer set search_path = mati as $$
declare p posts; u uuid := mati_private.me(); begin select * into p from posts where id = p_id for update;
  if p.id is null or not (exists (select 1 from businesses where id = p.business_id and owner = u) or mati_private.has(u, 'solopreneur', p.union_id) or mati_private.has(u, 'superadmin')) then raise exception 'not_allowed'; end if;
  update posts set status = 'closed' where id = p_id; end $$;

-- open to visitors. Shows the shop and its record, never phone numbers or who invested.
create function mati.m_feed(p_union int default null, p_q text default null, p_vec text default null, p_after bigint default null) returns jsonb language sql stable security definer set search_path = mati, extensions as $$
  select coalesce(jsonb_agg(x order by rank desc, id desc), '[]') from (
    select p.id, case when coalesce(p_q, '') = '' then 0 else greatest(word_similarity(lower(p_q), p.words), case when position(lower(p_q) in p.words) > 0 then 1 else 0 end, coalesce(1 - (p.vec <=> p_vec::vector), 0)) end rank,
      jsonb_build_object('id', p.id, 'title', p.title, 'body', p.body, 'need', p.need, 'until', p.until, 'at', p.created_at, 'business_id', b.id, 'shop', b.name, 'category', b.category, 'risk', b.risk, 'cycle_days', b.cycle_days,
        'owner', split_part(o.name, ' ', 1), 'union_id', un.id, 'un_bn', un.name_bn, 'un_en', un.name_en, 'ubn', un.upazila_bn, 'uen', un.upazila_en,
        'got', coalesce((select sum(capital) from investments where post_id = p.id and status in ('cooling','active')), 0), 'asked', coalesce((select sum(capital) from investments where post_id = p.id and status = 'asked'), 0),
        'backers', (select count(distinct user_id) from investments where post_id = p.id and status in ('asked','cooling','active')),
        'score', (select score from scores where business_id = b.id order by day desc limit 1), 'stars', (select round(avg(stars), 1) from feedback where business_id = b.id),
        'batches', q.n, 'margin', q.m, 'losses', q.l) x
    from posts p join businesses b on b.id = p.business_id join profiles o on o.id = b.owner join unions un on un.id = p.union_id
      cross join lateral (select count(*) n, round(sum(gap) * 100.0 / nullif(sum(cost), 0), 1) m, count(*) filter (where gap < 0) l from purchases where business_id = b.id and status = 'settled') q
    where p.status = 'open' and p.until > now() and b.status = 'approved' and (p_union is null or p.union_id = p_union) and (p_after is null or p.id < p_after)
      and (coalesce(p_q, '') = '' or position(lower(p_q) in p.words) > 0 or word_similarity(lower(p_q), p.words) > 0.3 or (p_vec is not null and p.vec <=> p_vec::vector < 0.75))
    order by rank desc, p.id desc limit 30) z $$;
create function mati.s_embed_todo() returns jsonb language sql stable security definer set search_path = mati as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'text', left(words, 2000))), '[]') from (select id, words from posts where vec is null and status = 'open' order by id desc limit 20) q $$;
create function mati.s_embed(p_id bigint, p_vec text) returns void language sql security definer set search_path = mati, extensions as $$ update posts set vec = p_vec::vector where id = p_id $$;

-- ───────────── investing: the investor asks, the solopreneur makes the final click ─────────────
alter table investments drop constraint investments_status_check, add constraint investments_status_check check (status in ('asked','cooling','active','cancelled','closed'));
create index on investments (union_id, id) where status = 'asked';
alter function mati.m_invest(text, bigint, int, bigint, bigint, boolean) set schema mati_private; alter function mati_private.m_invest(text, bigint, int, bigint, bigint, boolean) rename to invest0;
create function mati.m_invest(p_kind text, p_amount bigint, p_union int, p_business bigint default null, p_purchase bigint default null, p_single_ok boolean default false, p_post bigint default null) returns bigint language plpgsql security definer set search_path = mati as $$
declare u uuid := mati_private.me(); r bigint; i investments; p posts; begin
  if p_post is not null then select * into p from posts where id = p_post; if p.status is distinct from 'open' or p.until < now() then raise exception 'post_closed'; end if; p_kind := 'business'; p_business := p.business_id; end if;
  r := mati_private.invest0(p_kind, p_amount, p_union, p_business, p_purchase, p_single_ok);
  update investments set post_id = p_post where id = r returning * into i;
  if mati_private.solo_of(i.union_id) is distinct from u then     -- the solopreneur's own money needs no second pair of eyes
    update investments set status = 'asked', cooling_until = 'infinity' where id = r;
    perform mati_private.tell(mati_private.solo_of(i.union_id), 'বিনিয়োগের অনুমোদন দরকার: ' || mati_private.tk(p_amount), 'An investment needs your approval: ' || mati_private.tk(p_amount));
  end if; return r; end $$;
create function mati_private.give_back(iid bigint, why text) returns void language plpgsql set search_path = mati as $$
declare i investments; begin select * into i from investments where id = iid and status = 'asked' for update; if i.id is null then return; end if;
  update investments set status = 'cancelled', capital = 0, cooling_until = now() where id = iid;
  perform mati_private.post(i.union_id, 'cancel', 'inv:' || iid, jsonb_build_array(jsonb_build_array('capital', i.user_id, -i.capital), jsonb_build_array('wallet', i.user_id, i.capital)));
  if why is not null then perform mati_private.tell(i.user_id, mati_private.tk(i.capital) || ' ওয়ালেটে ফেরত এসেছে। কারণ: ' || why, mati_private.tk(i.capital) || ' is back in your wallet. Reason: ' || why); end if; end $$;
create function mati.m_invest_review(p_id bigint, p_ok boolean, p_note text default null) returns void language plpgsql security definer set search_path = mati as $$
declare i investments; u uuid; b businesses; q purchases; begin
  select * into i from investments where id = p_id for update; u := mati_private.need('solopreneur', i.union_id);
  if i.status <> 'asked' then raise exception 'wrong_step'; end if;
  if not p_ok then if length(trim(coalesce(p_note, ''))) < 5 then raise exception 'reason_needed'; end if; perform mati_private.give_back(p_id, p_note); return; end if;
  if i.business_id is not null then select * into b from businesses where id = i.business_id for update;
    if b.status <> 'approved' then raise exception 'business_not_open'; end if;
    if i.capital + coalesce((select sum(capital) from investments where business_id = b.id and status in ('cooling','active')), 0) > b.want then raise exception 'business_full'; end if; end if;
  if i.purchase_id is not null then select * into q from purchases where id = i.purchase_id for update; if q.status <> 'request' then raise exception 'purchase_closed'; end if;
    if i.capital + coalesce((select sum(capital) from investments where purchase_id = q.id and status in ('cooling','active')), 0) > q.cost then raise exception 'over_purchase_need'; end if; end if;
  update investments set status = 'cooling', cooling_until = now() + make_interval(days => mati_private.num('cooling_days')::int) where id = p_id;
  perform mati_private.tell(i.user_id, 'সলোপ্রেনার আপনার ' || mati_private.tk(i.capital) || ' বিনিয়োগ অনুমোদন করেছেন।', 'Your solopreneur approved your investment of ' || mati_private.tk(i.capital) || '.');
  if b.id is not null then perform mati_private.tell(b.owner, b.name || '-এ ' || mati_private.tk(i.capital) || ' বিনিয়োগ এসেছে।', b.name || ' received an investment of ' || mati_private.tk(i.capital) || '.'); end if; end $$;
alter function mati.m_cancel(bigint) set schema mati_private; alter function mati_private.m_cancel(bigint) rename to cancel0;
create function mati.m_cancel(p_id bigint) returns void language plpgsql security definer set search_path = mati as $$ begin
  if exists (select 1 from investments where id = p_id and user_id = mati_private.me() and status = 'asked') then perform mati_private.give_back(p_id, null); else perform mati_private.cancel0(p_id); end if; end $$;
alter function mati.m_buy_review(bigint, boolean, text) set schema mati_private; alter function mati_private.m_buy_review(bigint, boolean, text) rename to buy_review0;
create function mati.m_buy_review(p_id bigint, p_ok boolean, p_note text default null) returns void language plpgsql security definer set search_path = mati as $$ declare r record; begin
  perform mati_private.buy_review0(p_id, p_ok, p_note);
  for r in select id from investments where purchase_id = p_id and status = 'asked' loop perform mati_private.give_back(r.id, 'কেনাকাটাটি আর খোলা নেই / the purchase is closed'); end loop; end $$;
create or replace function mati_private.backs(u uuid, bid bigint) returns boolean language sql stable set search_path = mati as $$
  select exists (select 1 from investments where user_id = u and business_id = bid and status in ('cooling','active','closed'))
    or exists (select 1 from investments i join allocs a on a.investment_id = i.id join purchases p on p.id = a.purchase_id where i.user_id = u and p.business_id = bid) $$;

-- ───────────── money leaving: a shopkeeper's cash-out waits for the solopreneur ─────────────
-- 'shops' = only people who run a business; 'all' = everybody
insert into settings (key, value) values ('payout_check', '"shops"');
alter table payouts drop constraint payouts_status_check, add constraint payouts_status_check check (status in ('solo','queued','sent','failed'));
create index on payouts (union_id, id) where status = 'solo';
alter function mati.m_payout(bigint) set schema mati_private; alter function mati_private.m_payout(bigint) rename to payout0;
create function mati.m_payout(p_amount bigint) returns bigint language plpgsql security definer set search_path = mati as $$
declare u uuid := mati_private.me(); r bigint := mati_private.payout0(p_amount); o payouts; begin select * into o from payouts where id = r;
  if mati_private.cfg('payout_check') #>> '{}' = 'all' or exists (select 1 from businesses where owner = u and status in ('approved','suspended')) then
    update payouts set status = 'solo' where id = r;
    perform mati_private.tell(mati_private.solo_of(o.union_id), o.payee || ' ' || mati_private.tk(p_amount) || ' তুলতে চান। আপনার অনুমতি দরকার।', o.payee || ' wants to cash out ' || mati_private.tk(p_amount) || '. Your permission is needed.');
  end if; return r; end $$;
create function mati.m_payout_review(p_id bigint, p_ok boolean, p_note text default null) returns void language plpgsql security definer set search_path = mati as $$
declare o payouts; u uuid := mati_private.me(); begin select * into o from payouts where id = p_id for update;
  if not (mati_private.has(u, 'superadmin') or (mati_private.has(u, 'solopreneur', o.union_id) and o.user_id <> u)) then raise exception 'not_allowed'; end if;
  if o.status <> 'solo' then raise exception 'wrong_step'; end if;
  if p_ok then update payouts set status = 'queued' where id = p_id; perform mati_private.tell(o.user_id, mati_private.tk(o.amount) || ' তোলার অনুমতি হয়েছে।', 'Your cash-out of ' || mati_private.tk(o.amount) || ' is approved.'); return; end if;
  if length(trim(coalesce(p_note, ''))) < 5 then raise exception 'reason_needed'; end if;
  update payouts set status = 'failed', ref = p_note, done_at = now() where id = p_id;
  perform mati_private.post(o.union_id, 'payout_back', 'out:' || p_id, jsonb_build_array(jsonb_build_array('payable', null, -o.amount), jsonb_build_array('wallet', o.user_id, o.amount)));
  perform mati_private.tell(o.user_id, mati_private.tk(o.amount) || ' তোলার অনুমতি হয়নি: ' || p_note, 'Cash-out of ' || mati_private.tk(o.amount) || ' not approved: ' || p_note); end $$;

alter function mati.m_solo(int) set schema mati_private; alter function mati_private.m_solo(int) rename to solo0;
create function mati.m_solo(p_union int) returns jsonb language plpgsql stable security definer set search_path = mati as $$ declare j jsonb := mati_private.solo0(p_union); begin return j || jsonb_build_object(
  'asks', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'name', p.name, 'grp', p.grp, 'kind', i.kind, 'amount', i.capital, 'at', i.created_at, 'business', b.name, 'business_id', b.id, 'item', q.item, 'first', not exists (select 1 from investments x where x.user_id = i.user_id and x.id < i.id and x.status <> 'cancelled'),
      'score', (select score from scores where business_id = b.id order by day desc limit 1)) order by i.id) from (select * from investments where union_id = p_union and status = 'asked' order by id limit 50) i join profiles p on p.id = i.user_id left join businesses b on b.id = i.business_id left join purchases q on q.id = i.purchase_id), '[]'),
  'outs', coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'name', o.payee, 'amount', o.amount, 'method', o.method, 'number', o.number, 'at', o.created_at, 'self', o.user_id = auth.uid(),
      'due', coalesce((select sum(amount) from balances where account = 'due' and owner = o.user_id), 0), 'flags', (select count(*) from flags f join businesses b on b.id = f.business_id where b.owner = o.user_id and f.status = 'open')) order by o.id) from (select * from payouts where union_id = p_union and status = 'solo' order by id limit 50) o), '[]'),
  'kyc', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', name, 'phone', coalesce(phone, email), 'nid4', nid_last4, 'dob', dob, 'grp', grp)) from (select * from profiles where union_id = p_union and kyc = 'pending' order by created_at limit 50) q), '[]')); end $$;
alter function mati.m_admin() set schema mati_private; alter function mati_private.m_admin() rename to admin0;
create function mati.m_admin() returns jsonb language plpgsql stable security definer set search_path = mati as $$ declare j jsonb := mati_private.admin0(); begin return j || jsonb_build_object('asks', (select count(*) from investments where status = 'asked'), 'solo_outs',
  coalesce((select jsonb_agg(jsonb_build_object('id', o.id, 'payee', o.payee, 'amount', o.amount)) from payouts o join roles r on r.user_id = o.user_id and r.role = 'solopreneur' and r.union_id = o.union_id where o.status = 'solo'), '[]')); end $$;

-- ───────────── one batch in full: whose money is in it, what each share has earned, day by day ─────────────
create function mati.m_batch(p_id bigint) returns jsonb language plpgsql stable security definer set search_path = mati as $$
declare u uuid := mati_private.me(); p purchases; b businesses; g bigint; pot bigint; begin
  select * into p from purchases where id = p_id; select * into b from businesses where id = p.business_id;
  if b.id is null or not (b.owner = u or mati_private.has(u, 'solopreneur', b.union_id) or mati_private.has(u, 'board', b.union_id) or mati_private.has(u, 'superadmin')) then raise exception 'not_found'; end if;
  g := p.sold_total - p.sold_cost; pot := case when p.gap is not null then coalesce((select sum(profit) from allocs where purchase_id = p.id), 0) else greatest(0, floor(g::numeric * (p.shares->>'inv')::int / 10000)) end;
  return mati_private.buy_json(p) || jsonb_build_object('gap_now', g, 'pot', pot, 'mine_now', greatest(0, floor(g::numeric * (p.shares->>'ent')::int / 10000)),
    'digital', coalesce((select sum(total) from sales where purchase_id = p.id and status = 'booked' and channel = 'digital'), 0), 'cash', coalesce((select sum(total) from sales where purchase_id = p.id and status = 'booked' and channel = 'cash'), 0), 'cash_in', coalesce((select sum(collected) from sales where purchase_id = p.id and status = 'booked' and channel = 'cash'), 0),
    'holders', (select count(*) from allocs where purchase_id = p.id),
    'parts', coalesce((select jsonb_agg(jsonb_build_object('name', case when i.kind <> 'pool' then n.name end, 'code', i.id, 'kind', i.kind, 'amount', a.amount, 'pct', round(a.amount * 100.0 / p.cost, 2),
       'profit', case when p.gap is null then floor(pot::numeric * a.amount / p.cost) else a.profit end, 'loss', a.loss) order by a.amount desc) from (select * from allocs where purchase_id = p.id order by amount desc limit 100) a join investments i on i.id = a.investment_id join profiles n on n.id = i.user_id), '[]'),
    'days', coalesce((select jsonb_agg(jsonb_build_object('d', d, 'qty', q, 'sales', s, 'gap', s - c, 'inv', floor((s - c) * (p.shares->>'inv')::int / 10000.0), 'mine', floor((s - c) * (p.shares->>'ent')::int / 10000.0)) order by d desc)
       from (select (at at time zone 'Asia/Dhaka')::date d, sum(qty) q, sum(total) s, sum(cost) c from sales where purchase_id = p.id and status = 'booked' group by 1) z), '[]')); end $$;

-- ───────────── live updates: an empty "look again" ping, never data ─────────────
create function mati_private.ping(topic text) returns void language plpgsql set search_path = mati as $$ begin
  execute 'select realtime.send(''{}''::jsonb, ''look'', $1, true)' using topic; exception when others then null; end $$;
create function mati_private.on_notice() returns trigger language plpgsql security definer set search_path = mati as $$ begin perform mati_private.ping('mati:user:' || new.user_id); return null; end $$;
create function mati_private.on_sale() returns trigger language plpgsql security definer set search_path = mati as $$ begin perform mati_private.ping('mati:shop:' || (select business_id from purchases where id = new.purchase_id)); return null; end $$;
create function mati_private.on_move() returns trigger language plpgsql security definer set search_path = mati as $$ begin perform mati_private.ping('mati:shop:' || new.business_id); return null; end $$;
create function mati_private.on_union() returns trigger language plpgsql security definer set search_path = mati as $$ begin perform mati_private.ping('mati:union:' || new.union_id); return null; end $$;
create trigger live after insert on sales for each row execute function mati_private.on_sale();
create trigger live2 after update of status, collected on sales for each row execute function mati_private.on_sale();
create trigger live after insert on item_moves for each row execute function mati_private.on_move();
create trigger live after insert or update of status on posts for each row execute function mati_private.on_union();
-- settling can write 20,000 notices at once: only small batches ping one by one, the rest arrive with the next refresh
create function mati_private.on_notices() returns trigger language plpgsql security definer set search_path = mati as $$ begin if (select count(*) from fresh) <= 200 then perform mati_private.ping('mati:user:' || user_id) from (select distinct user_id from fresh) q; end if; return null; end $$;
create trigger live after insert on notices referencing new table as fresh for each statement execute function mati_private.on_notices();
drop function mati_private.on_notice();
do $$ begin
  execute $p$ create policy mati_live on realtime.messages for select to authenticated using (realtime.topic() = 'mati:user:' || auth.uid() or realtime.topic() like 'mati:shop:%' or realtime.topic() like 'mati:union:%') $p$;
exception when others then raise notice 'realtime is not available here'; end $$;

-- the daily job also returns requests nobody answered for a week
alter function mati.m_daily() set schema mati_private; alter function mati_private.m_daily() rename to daily1;
create function mati.m_daily() returns jsonb language plpgsql security definer set search_path = mati as $$ declare r record; j jsonb := mati_private.daily1(); begin
  for r in select id from investments where status = 'asked' and created_at < now() - interval '7 days' limit 5000 loop perform mati_private.give_back(r.id, '৭ দিনে উত্তর আসেনি / no answer in 7 days'); end loop;
  update posts set status = 'closed' where status = 'open' and until < now(); return j; end $$;

do $$ declare f record; begin
  for f in select p.oid::regprocedure sig, s.nspname s, p.proname n from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'mati_private' or (s.nspname = 'mati' and (p.proname like 'm\_%' or p.proname like 's\_%')) loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    continue when f.s = 'mati_private';
    if f.n like 's\_%' or f.n = 'm_daily' then execute format('grant execute on function %s to service_role', f.sig); else execute format('grant execute on function %s to authenticated', f.sig); end if;
    if f.n in ('m_public','m_bill_view','m_bill_trx','m_feed','m_unions','m_districts') then execute format('grant execute on function %s to anon', f.sig); end if;
  end loop; end $$;
grant execute on function mati.m_feed(int, text, text, bigint) to service_role;
