set search_path = mati, extensions;
-- MATI — rules. Browser code never decides money; it only calls these.
set check_function_bodies = off;

-- ───────────── helpers ─────────────
create function mati_private.cfg(k text) returns jsonb language sql stable set search_path = mati as $$ select value from settings where key = k $$;
create function mati_private.num(k text) returns bigint language sql stable set search_path = mati as $$ select (value #>> '{}')::bigint from settings where key = k $$;

create function mati_private.me() returns uuid language plpgsql stable set search_path = mati as $$
declare u uuid := auth.uid(); s boolean; begin
  if u is null then raise exception 'login_required'; end if;
  select suspended into s from profiles where id = u;
  if s is null then raise exception 'no_profile'; elsif s then raise exception 'account_suspended'; end if;
  return u;
end $$;

create function mati_private.has(u uuid, r text, un int default null) returns boolean language sql stable set search_path = mati as $$
  select exists (select 1 from roles where user_id = u and role = r and (r = 'superadmin' or union_id = un)) $$;
create function mati_private.need(r text, un int default null) returns uuid language plpgsql stable set search_path = mati as $$
declare u uuid := mati_private.me(); begin
  if not mati_private.has(u, r, un) then raise exception 'not_allowed'; end if; return u;
end $$;
create function mati_private.solo_of(un int) returns uuid language sql stable set search_path = mati as $$
  select user_id from roles where union_id = un and role = 'solopreneur' $$;
create function mati_private.tell(u uuid, b text, e text) returns void language sql set search_path = mati as $$
  insert into notices (user_id, bn, en) select u, b, e where u is not null $$;
create function mati_private.tk(p bigint) returns text language sql immutable as $$
  select '৳' || trim(to_char(p / 100.0, 'FM99,999,999,990.##'), '.') $$;

-- Double entry. Assets (trust, goods, due) must move by exactly as much as claims do. Lines: [[account, owner|null, amount], ...]
create function mati_private.post(un int, k text, r text, lines jsonb) returns uuid language plpgsql set search_path = mati, extensions as $$
declare l jsonb; a text; o uuid; m bigint; d bigint := 0; t uuid := gen_random_uuid(); s bigint; h text; nh text; ts timestamptz := clock_timestamp();
begin
  insert into mati_private.chain values (un, 0, repeat('0', 64)) on conflict do nothing;
  select seq, hash into s, h from mati_private.chain where union_id = un for update;
  for l in select * from jsonb_array_elements(lines) loop
    a := l->>0; o := coalesce((l->>1)::uuid, '00000000-0000-0000-0000-000000000000'); m := (l->>2)::bigint;
    continue when m = 0;
    d := d + case when a in ('trust','goods','due') then m else -m end;
    insert into balances values (a, un, o, 0) on conflict do nothing;
    begin update balances set amount = amount + m where account = a and union_id = un and owner = o;
    exception when check_violation then raise exception 'insufficient_%', a; end;
    s := s + 1;
    nh := encode(digest(concat_ws('|', h, un, s, t, k, a, o, m, r, to_char(ts at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US')), 'sha256'), 'hex');
    insert into ledger values (un, s, t, k, a, o, m, r, ts, h, nh); h := nh;
  end loop;
  if d <> 0 then raise exception 'ledger_out_of_balance'; end if;
  update mati_private.chain set seq = s, hash = h where union_id = un;
  return t;
end $$;

create function mati_private.verify_chain(un int) returns jsonb language plpgsql stable set search_path = mati, extensions as $$
declare r ledger; h text := repeat('0', 64); n bigint := 0; begin
  for r in select * from ledger where union_id = un order by seq loop
    n := n + 1;
    if r.seq <> n or r.prev <> h or r.hash <> encode(digest(concat_ws('|', h, r.union_id, r.seq, r.txn, r.kind, r.account, r.owner, r.amount, r.ref,
       to_char(r.at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US')), 'sha256'), 'hex')
    then return jsonb_build_object('ok', false, 'at', r.seq); end if;
    h := r.hash;
  end loop;
  return jsonb_build_object('ok', coalesce(h = (select hash from mati_private.chain where union_id = un), n = 0), 'count', n);
end $$;

-- The wallet a person spends from lives in their home union; investing elsewhere (migrants, city people) moves it across.
create function mati_private.move_wallet(u uuid, f int, t int, m bigint) returns void language plpgsql set search_path = mati as $$ begin
  if f = t or m = 0 then return; end if;
  perform mati_private.post(f, 'transfer_out', t::text, jsonb_build_array(jsonb_build_array('wallet', u, -m), jsonb_build_array('trust', null, -m)));
  perform mati_private.post(t, 'transfer_in', f::text, jsonb_build_array(jsonb_build_array('trust', null, m), jsonb_build_array('wallet', u, m)));
end $$;
create function mati_private.gather_wallet(u uuid, t int, m bigint) returns void language plpgsql set search_path = mati as $$
declare b record; need bigint; begin
  select m - coalesce((select amount from balances where account = 'wallet' and owner = u and union_id = t), 0) into need;
  for b in select union_id, amount from balances where account = 'wallet' and owner = u and union_id <> t and amount > 0 order by union_id loop
    exit when need <= 0;
    perform mati_private.move_wallet(u, b.union_id, t, least(need, b.amount)); need := need - least(need, b.amount);
  end loop;
  if need > 0 then raise exception 'insufficient_wallet'; end if;
end $$;

-- ───────────── money coming in ─────────────
create function mati_private.collect(p_business bigint, m bigint) returns bigint language plpgsql set search_path = mati as $$
declare s record; x bigint; got bigint := 0; begin   -- hands remitted cash to the oldest unpaid cash sales
  for s in select sa.id, sa.total - sa.collected as owe from sales sa join purchases p on p.id = sa.purchase_id
    where p.business_id = p_business and sa.channel = 'cash' and sa.status = 'booked' and sa.collected < sa.total order by sa.id for update of sa loop
    exit when m <= 0; x := least(m, s.owe); update sales set collected = collected + x where id = s.id; m := m - x; got := got + x;
  end loop; return got;
end $$;

create function mati_private.book_sale(p_sale bigint) returns void language plpgsql set search_path = mati as $$
declare s sales; p purchases; b businesses; begin
  select * into s from sales where id = p_sale for update; select * into p from purchases where id = s.purchase_id for update;
  select * into b from businesses where id = p.business_id;
  update sales set status = 'booked', collected = case when channel = 'digital' then total else 0 end where id = s.id;
  update purchases set sold_cost = sold_cost + s.cost, sold_total = sold_total + s.total where id = p.id;
  perform mati_private.post(p.union_id, 'sale', 'sale:' || s.id, jsonb_build_array(
    jsonb_build_array('goods', null, -s.cost),
    case when s.channel = 'digital' then jsonb_build_array('trust', null, s.total) else jsonb_build_array('due', b.owner, s.total) end,
    jsonb_build_array('batch', null, s.total - s.cost)));
  perform mati_private.try_settle(p.id);
end $$;

create function mati_private.confirm(pid bigint, who text) returns void language plpgsql set search_path = mati as $$
declare p payments; un int; g bigint; r record; begin
  select * into p from payments where id = pid for update;
  if p.status = 'paid' then return; elsif p.status <> 'pending' then raise exception 'payment_closed'; end if;
  update payments set status = 'paid', done_at = now(), done_by = who where id = pid;
  if p.purpose = 'deposit' then
    perform mati_private.post(p.union_id, 'deposit', 'pay:' || p.id, jsonb_build_array(jsonb_build_array('trust', null, p.amount), jsonb_build_array('wallet', p.user_id, p.amount)));
    perform mati_private.tell(p.user_id, mati_private.tk(p.amount) || ' আপনার ওয়ালেটে জমা হয়েছে।', mati_private.tk(p.amount) || ' has reached your wallet.');
  elsif p.purpose = 'sale' then perform mati_private.book_sale(p.sale_id);
  else
    select union_id into un from businesses where id = p.business_id;
    g := mati_private.collect(p.business_id, p.amount);
    -- anything beyond what was owed simply lands in the shopkeeper's wallet
    perform mati_private.post(un, 'remit', 'pay:' || p.id, jsonb_build_array(jsonb_build_array('trust', null, p.amount),
      jsonb_build_array('due', p.user_id, -g), jsonb_build_array('wallet', p.user_id, p.amount - g)));
    for r in select id from purchases where business_id = p.business_id and status = 'selling' order by id loop perform mati_private.try_settle(r.id); end loop;
  end if;
end $$;

create function mati_private.try_match(pid bigint) returns boolean language plpgsql set search_path = mati as $$
declare p payments; r sms_receipts; begin
  select * into p from payments where id = pid; if p.status <> 'pending' or p.trx is null then return false; end if;
  select * into r from sms_receipts where method = p.method and upper(trx) = upper(p.trx) and payment_id is null for update;
  -- amount must match, and the SMS must name the same sender; anything else waits for a person
  if r.id is null or r.amount <> p.amount or r.sender is null or right(r.sender, 11) <> right(coalesce(p.sender, ''), 11) then return false; end if;
  update sms_receipts set payment_id = pid where id = r.id; perform mati_private.confirm(pid, 'sms'); return true;
end $$;

-- ───────────── funding a purchase ─────────────
create function mati_private.fund(pid bigint) returns void language plpgsql set search_path = mati as $$
declare p purchases; b businesses; need bigint; tier int; tot bigint; r record; x bigint; base bigint;
  res int := mati_private.num('reserve_bps'); pm int := mati_private.num('pool_max_bps'); begin
  select * into p from purchases where id = pid for update; select * into b from businesses where id = p.business_id;
  perform 1 from investments where union_id = p.union_id and status in ('cooling','active') order by id for update;
  update investments set status = 'active' where union_id = p.union_id and status = 'cooling' and cooling_until <= now();
  need := p.cost;
  create temp table if not exists _fund (iid bigint primary key, avail bigint, give bigint) on commit drop;
  for tier in 1..3 loop      -- 1: money given for this very purchase, 2: money given to this shop, 3: the union pool
    exit when need = 0; truncate _fund;
    insert into _fund select i.id, greatest(0, case tier
        when 1 then i.capital - i.used - i.want_out
        when 2 then least(i.capital * (10000 - res) / 10000 - i.used, i.capital - i.used - i.want_out)
        else least(i.capital * (10000 - res) / 10000 - i.used, i.capital - i.used - i.want_out,
          i.capital * pm / 10000 - coalesce((select sum(a.amount) from allocs a join purchases q on q.id = a.purchase_id
             where a.investment_id = i.id and q.business_id = p.business_id and q.status not in ('settled','rejected')), 0)) end), 0
      from investments i where i.union_id = p.union_id and i.status = 'active' and i.user_id <> b.owner
        and case tier when 1 then i.purchase_id = p.id when 2 then i.kind = 'business' and i.business_id = p.business_id else i.kind = 'pool' end;
    delete from _fund where avail <= 0; select coalesce(sum(avail), 0) into tot from _fund; continue when tot = 0;
    base := need;
    update _fund set give = case when tot <= base then avail else floor(avail::numeric * base / tot)::bigint end;
    select base - coalesce(sum(give), 0) into need from _fund;
    for r in select * from _fund where give < avail order by iid loop
      exit when need = 0; x := least(need, r.avail - r.give); update _fund set give = give + x where iid = r.iid; need := need - x; end loop;
    insert into allocs (purchase_id, investment_id, amount) select p.id, iid, give from _fund where give > 0;
    update investments i set used = i.used + f.give from _fund f where f.iid = i.id and f.give > 0;
  end loop;
  if need > 0 then raise exception 'not_enough_capital:%', need; end if;
end $$;

-- ───────────── sharing the result ─────────────
create function mati_private.release(iid bigint) returns void language plpgsql set search_path = mati as $$
declare i investments; m bigint; begin
  select * into i from investments where id = iid for update;
  if i.want_out > 0 and i.out_at <= now() then
    m := least(i.want_out, i.capital - i.used);
    if m > 0 then
      update investments set capital = capital - m, want_out = want_out - m,
        status = case when capital - m = 0 then 'closed' else status end where id = iid;
      perform mati_private.post(i.union_id, 'capital_back', 'inv:' || iid, jsonb_build_array(jsonb_build_array('capital', i.user_id, -m), jsonb_build_array('wallet', i.user_id, m)));
      perform mati_private.tell(i.user_id, 'মূলধন ' || mati_private.tk(m) || ' ওয়ালেটে ফিরেছে।', 'Capital ' || mati_private.tk(m) || ' is back in your wallet.');
    end if;
  end if;
end $$;

create function mati_private.settle(pid bigint, solo_pays boolean default false) returns void language plpgsql set search_path = mati as $$
declare p purchases; b businesses; s jsonb; g bigint; inv bigint; ent bigint; solo bigint; ops bigint; buf bigint; left_ bigint; x bigint; r record;
  lines jsonb; cover bigint := 0; fault bigint := 0; su uuid; w bigint; begin
  select * into p from purchases where id = pid for update; select * into b from businesses where id = p.business_id;
  s := p.shares; g := p.sold_total - p.cost; su := mati_private.solo_of(p.union_id);
  perform 1 from investments i join allocs a on a.investment_id = i.id where a.purchase_id = pid order by i.id for update of i;
  if g > 0 then
    inv := floor(g::numeric * (s->>'inv')::int / 10000); ent := floor(g::numeric * (s->>'ent')::int / 10000);
    solo := case when su is null then 0 else floor(g::numeric * (s->>'solo')::int / 10000) end; ops := floor(g::numeric * (s->>'ops')::int / 10000);
    update allocs set profit = floor(inv::numeric * amount / p.cost) where purchase_id = pid;
    update investments i set used = i.used - a.amount, earned = i.earned + a.profit from allocs a where a.purchase_id = pid and i.id = a.investment_id;
    select jsonb_agg(jsonb_build_array('wallet', user_id, m)), sum(m) into lines, left_ from (select i.user_id, sum(a.profit) m from allocs a join investments i on i.id = a.investment_id where a.purchase_id = pid group by 1 order by 1) q;
    buf := g - left_ - ent - solo - ops;    -- the buffer keeps every odd poisha
    perform mati_private.post(p.union_id, 'profit', 'purchase:' || pid, lines || jsonb_build_array(jsonb_build_array('batch', null, -g),
      jsonb_build_array('wallet', b.owner, ent), jsonb_build_array('wallet', coalesce(su, b.owner), solo),
      jsonb_build_array('platform', null, ops), jsonb_build_array('buffer', null, buf)));
  else
    x := -g;   -- a loss
    if x > 0 and p.loss_honest then
      select least(floor(x::numeric * mati_private.num('buffer_cover_bps') / 10000)::bigint, coalesce((select amount from balances where account = 'buffer' and union_id = p.union_id), 0)) into cover;
    elsif x > 0 then     -- fraud or carelessness: the shopkeeper first, then the solopreneur if he failed to act
      select least(x, coalesce((select amount from balances where account = 'wallet' and union_id = p.union_id and owner = b.owner), 0)) into fault;
      lines := jsonb_build_array(jsonb_build_array('wallet', b.owner, -fault));
      if solo_pays and su is not null and fault < x then
        select least(x - fault, coalesce((select amount from balances where account = 'wallet' and union_id = p.union_id and owner = su), 0)) into w;
        lines := lines || jsonb_build_array(jsonb_build_array('wallet', su, -w)); fault := fault + w;
      end if;
    end if;
    inv := x - cover - fault;
    update allocs set loss = floor(inv::numeric * amount / p.cost) where purchase_id = pid;
    select inv - sum(loss) into left_ from allocs where purchase_id = pid;     -- odd poisha, one each
    update allocs a set loss = loss + 1 from (select investment_id from allocs where purchase_id = pid and loss < amount order by amount desc, investment_id limit left_) q where a.purchase_id = pid and a.investment_id = q.investment_id;
    update investments i set used = i.used - a.amount, capital = i.capital - a.loss, want_out = least(i.want_out, i.capital - a.loss), lost = i.lost + a.loss,
      status = case when i.capital - a.loss = 0 then 'closed' else i.status end from allocs a where a.purchase_id = pid and i.id = a.investment_id;
    lines := coalesce(lines, '[]') || jsonb_build_array(jsonb_build_array('batch', null, x), jsonb_build_array('buffer', null, -cover))
      || coalesce((select jsonb_agg(jsonb_build_array('capital', user_id, -m)) from (select i.user_id, sum(a.loss) m from allocs a join investments i on i.id = a.investment_id where a.purchase_id = pid group by 1 order by 1) q), '[]');
    if g < 0 then perform mati_private.post(p.union_id, 'loss', 'purchase:' || pid, lines); end if;
  end if;
  update purchases set status = 'settled', gap = g, buffer_used = cover, fault_paid = fault, settled_at = now() where id = pid;
  update investments i set want_out = capital, out_at = now() from allocs a where a.purchase_id = pid and i.id = a.investment_id and i.kind = 'purchase';
  for r in select i.id from allocs a join investments i on i.id = a.investment_id where a.purchase_id = pid and i.want_out > 0 and i.out_at <= now() loop perform mati_private.release(r.id); end loop;
  insert into notices (user_id, bn, en) select i.user_id,
      case when g >= 0 then b.name || '-এর ' || p.item || ' বিক্রি শেষ। আপনার মুনাফা ' || mati_private.tk(sum(a.profit)::bigint) || '।' else b.name || '-এর ' || p.item || ' বিক্রিতে লোকসান। আপনার অংশ ' || mati_private.tk(sum(a.loss)::bigint) || '।' end,
      case when g >= 0 then b.name || ' sold out ' || p.item || '. Your profit: ' || mati_private.tk(sum(a.profit)::bigint) || '.' else b.name || ' made a loss on ' || p.item || '. Your part: ' || mati_private.tk(sum(a.loss)::bigint) || '.' end
    from allocs a join investments i on i.id = a.investment_id where a.purchase_id = pid group by i.user_id;
  perform mati_private.check_business(b.id);
end $$;

create function mati_private.try_settle(pid bigint) returns void language plpgsql set search_path = mati as $$
declare p purchases; begin
  select * into p from purchases where id = pid;
  if p.status <> 'selling' or p.sold_cost < p.cost or exists (select 1 from sales where purchase_id = pid and (status = 'pending' or (status = 'booked' and collected < total))) then return; end if;
  if p.sold_total >= p.cost then perform mati_private.settle(pid);
  else update purchases set status = 'loss_review' where id = pid;    -- people, not code, decide whether a loss was honest
    perform mati_private.tell(mati_private.solo_of(p.union_id), 'একটি লোকসান যাচাই করুন: ' || p.item, 'Please review a loss: ' || p.item);
  end if;
end $$;

-- ───────────── checks: they only ask questions; people decide ─────────────
create function mati_private.raise_flag(b businesses, r text, d jsonb, pid bigint default null) returns void language sql set search_path = mati as $$
  insert into flags (union_id, business_id, purchase_id, rule, detail) values (b.union_id, b.id, pid, r, d) on conflict do nothing $$;
create function mati_private.check_business(bid bigint) returns void language plpgsql set search_path = mati as $$
declare b businesses; n int; sd numeric; av numeric; norm numeric; k numeric; begin
  select * into b from businesses where id = bid;
  select count(*), stddev_pop(m), avg(m) into n, sd, av from (select round(gap * 100.0 / cost, 2) m from purchases where business_id = bid and status = 'settled' order by id desc limit 8) q;
  if n >= 5 and sd < 0.05 then perform mati_private.raise_flag(b, 'same_margin', jsonb_build_object('margin', round(av, 1), 'n', n)); end if;
  select avg(gap * 100.0 / cost) into norm from (select p.gap, p.cost from purchases p join businesses o on o.id = p.business_id
     where o.category = b.category and o.id <> bid and p.status = 'settled' order by p.id desc limit 200) q;
  if n >= 3 and norm > 0 and av > norm * 2.5 then perform mati_private.raise_flag(b, 'high_margin', jsonb_build_object('margin', round(av, 1), 'norm', round(norm, 1))); end if;
  if n >= 3 and norm > 0 and av < norm * 0.4 then perform mati_private.raise_flag(b, 'low_margin', jsonb_build_object('margin', round(av, 1), 'norm', round(norm, 1))); end if;
  select count(*), max(c) * 100.0 / sum(c) into n, k from (select count(*) c from (select wholesaler_number from purchases where business_id = bid and status <> 'rejected' order by id desc limit 10) z group by wholesaler_number) q;
  if (select count(*) from purchases where business_id = bid and status <> 'rejected') >= 6 and k >= 90 then perform mati_private.raise_flag(b, 'one_wholesaler', jsonb_build_object('pct', round(k))); end if;
  select sum(total) filter (where channel = 'cash') * 100.0 / nullif(sum(total), 0) into k from sales s join purchases p on p.id = s.purchase_id where p.business_id = bid and s.status = 'booked' and s.at > now() - interval '30 days';
  if k > 70 then perform mati_private.raise_flag(b, 'mostly_cash', jsonb_build_object('pct', round(k))); end if;
  select coalesce(sum(cost) filter (where business_id = bid), 0) * 100.0 / nullif(sum(cost), 0), count(distinct business_id) into k, n from purchases where union_id = b.union_id and status in ('paying','sent','selling','loss_review');
  if n >= 4 and k > 50 then perform mati_private.raise_flag(b, 'union_share', jsonb_build_object('pct', round(k))); end if;
end $$;

-- run daily by the scheduler
create function mati.m_daily() returns jsonb language plpgsql security definer set search_path = mati as $$
declare r record; n int := 0; begin
  for r in select id from investments where want_out > 0 and out_at <= now() and capital > used and status = 'active' limit 5000 loop perform mati_private.release(r.id); n := n + 1; end loop;
  for r in select b, p.id, p.item from purchases p join businesses b on b.id = p.business_id where p.status = 'selling' and p.sold_qty < p.qty
     and p.received_at < now() - make_interval(days => (b).cycle_days * 2) limit 2000 loop perform mati_private.raise_flag(r.b, 'slow_sale', jsonb_build_object('item', r.item), r.id); end loop;
  delete from mati_private.otps where expires_at < now() - interval '1 day'; delete from mati_private.otp_log where at < now() - interval '2 days';
  delete from notices where at < now() - interval '180 days';
  return jsonb_build_object('released', n);
end $$;

-- ───────────── everyone ─────────────
create function mati.m_public() returns jsonb language sql stable security definer set search_path = mati as $$
  select jsonb_object_agg(key, value) from settings where is_public $$;

create function mati.m_unions(p_active boolean default true, p_district text default null) returns jsonb language sql stable security definer set search_path = mati as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'bn', name_bn, 'en', name_en, 'ubn', upazila_bn, 'uen', upazila_en, 'dbn', district_bn, 'den', district_en) order by district_en, upazila_en, name_en), '[]')
  from (select * from unions where (active or not p_active) and (p_district is null or district_en = p_district) limit 5000) u $$;
create function mati.m_districts(p_active boolean default true) returns jsonb language sql stable security definer set search_path = mati as $$
  select coalesce(jsonb_agg(x order by x->>'en'), '[]') from (select distinct jsonb_build_object('en', district_en, 'bn', district_bn) x from unions where active or not p_active) q $$;

create function mati.m_me() returns jsonb language plpgsql security definer set search_path = mati as $$
declare u uuid := mati_private.me(); r record; p profiles; begin
  for r in select id from investments where user_id = u and want_out > 0 and out_at <= now() and capital > used loop perform mati_private.release(r.id); end loop;
  update investments set status = 'active' where user_id = u and status = 'cooling' and cooling_until <= now();
  select * into p from profiles where id = u;
  return jsonb_build_object(
    'id', u, 'name', p.name, 'phone', p.phone, 'union_id', p.union_id, 'grp', p.grp, 'lang', p.lang, 'kyc', p.kyc, 'kyc_note', p.kyc_note, 'nid4', p.nid_last4,
    'risk_ok', p.risk_ok_at is not null, 'payout_method', p.payout_method, 'payout_number', p.payout_number,
    'union', (select jsonb_build_object('bn', name_bn, 'en', name_en, 'ubn', upazila_bn, 'uen', upazila_en, 'dbn', district_bn, 'den', district_en) from unions where id = p.union_id),
    'wallet', coalesce((select sum(amount) from balances where account = 'wallet' and owner = u), 0),
    'capital', coalesce((select sum(amount) from balances where account = 'capital' and owner = u), 0),
    'due', coalesce((select sum(amount) from balances where account = 'due' and owner = u), 0),
    'earned', coalesce((select sum(earned) from investments where user_id = u), 0), 'lost', coalesce((select sum(lost) from investments where user_id = u), 0),
    'roles', coalesce((select jsonb_agg(jsonb_build_object('role', role, 'union_id', union_id)) from roles where user_id = u), '[]'),
    'businesses', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', name, 'status', status, 'category', category, 'solo_note', solo_note) order by id) from businesses where owner = u), '[]'),
    'unseen', (select count(*) from notices where user_id = u and not seen),
    'notices', coalesce((select jsonb_agg(jsonb_build_object('bn', bn, 'en', en, 'at', at, 'seen', seen) order by id desc) from (select * from notices where user_id = u order by id desc limit 30) n), '[]'),
    'settings', mati.m_public());
end $$;

create function mati.m_seen() returns void language sql security definer set search_path = mati as $$ update notices set seen = true where user_id = mati_private.me() and not seen $$;

create function mati.m_profile(p_name text, p_union int, p_grp text, p_lang text, p_method text, p_number text) returns void language plpgsql security definer set search_path = mati as $$
declare u uuid := mati_private.me(); begin
  if length(trim(p_name)) < 2 then raise exception 'name_required'; end if;
  if p_number is not null and p_number !~ '^01[3-9][0-9]{8}$' and p_method <> 'bank' then raise exception 'bad_phone'; end if;
  if p_union is not null and not exists (select 1 from unions where id = p_union and active) then raise exception 'union_not_open'; end if;
  update profiles set name = left(trim(p_name), 80), union_id = coalesce(p_union, union_id), grp = p_grp, lang = coalesce(p_lang, lang), payout_method = p_method, payout_number = p_number where id = u;
end $$;

create function mati.m_nid(p_nid text, p_dob date) returns void language plpgsql security definer set search_path = mati, extensions as $$
declare u uuid := mati_private.me(); h text; begin
  if p_nid !~ '^([0-9]{10}|[0-9]{13}|[0-9]{17})$' then raise exception 'bad_nid'; end if;
  if p_dob is null or p_dob > current_date - interval '18 years' then raise exception 'adults_only'; end if;
  if exists (select 1 from profiles where id = u and kyc = 'verified') then raise exception 'already_verified'; end if;
  if (select union_id from profiles where id = u) is null then raise exception 'choose_union'; end if;
  h := encode(hmac(p_nid, (select value from mati_private.config where key = 'nid_pepper'), 'sha256'), 'hex');
  if exists (select 1 from profiles where nid_hash = h and id <> u) then raise exception 'nid_in_use'; end if;
  update profiles set nid_hash = h, nid_last4 = right(p_nid, 4), dob = p_dob, kyc = 'pending', kyc_note = null where id = u;
end $$;
create function mati.m_risk_ok() returns void language sql security definer set search_path = mati as $$ update profiles set risk_ok_at = now() where id = mati_private.me() $$;

create function mati_private.biz_json(b businesses) returns jsonb language sql stable set search_path = mati as $$
  select jsonb_build_object('id', b.id, 'name', b.name, 'category', b.category, 'about', b.about, 'place', b.place, 'cycle_days', b.cycle_days, 'risk', b.risk, 'want', b.want,
    'status', b.status, 'solo_note', b.solo_note, 'union_id', b.union_id,
    'owner', (select name from profiles where id = b.owner),
    'raised', coalesce((select sum(capital) from investments where business_id = b.id and status in ('cooling','active')), 0),
    'investors', (select count(distinct i.user_id) from investments i left join allocs a on a.investment_id = i.id left join purchases p on p.id = a.purchase_id where i.business_id = b.id or p.business_id = b.id),
    'batches', q.n, 'gap', q.g, 'cost', q.c, 'losses', q.l, 'avg_days', q.d)
  from (select count(*) n, coalesce(sum(gap), 0) g, coalesce(sum(cost), 0) c, count(*) filter (where gap < 0) l, round(avg(extract(epoch from settled_at - received_at) / 86400)::numeric, 1) d
        from purchases where business_id = b.id and status = 'settled') q $$;

create function mati_private.buy_json(p purchases) returns jsonb language sql stable set search_path = mati as $$
  select jsonb_build_object('id', p.id, 'business_id', p.business_id, 'item', p.item, 'unit', p.unit, 'qty', p.qty, 'sold_qty', p.sold_qty, 'cost', p.cost, 'sold_cost', p.sold_cost, 'sold_total', p.sold_total,
    'price_hint', p.price_hint, 'wholesaler', p.wholesaler, 'status', p.status, 'shares', p.shares, 'gap', p.gap, 'buffer_used', p.buffer_used, 'fault_paid', p.fault_paid, 'loss_reason', p.loss_reason, 'loss_honest', p.loss_honest, 'loss_note', p.loss_note, 'note', p.note,
    'created_at', p.created_at, 'received_at', p.received_at, 'settled_at', p.settled_at,
    'tied', coalesce((select sum(capital) from investments where purchase_id = p.id and status in ('cooling','active')), 0),
    'uncollected', coalesce((select sum(total - collected) from sales where purchase_id = p.id and status = 'booked'), 0),
    'sales', coalesce((select jsonb_agg(jsonb_build_object('qty', qty, 'total', total, 'cost', cost, 'channel', channel, 'status', status, 'at', at) order by id desc) from (select * from sales where purchase_id = p.id and status <> 'void' order by id desc limit 20) s), '[]')) $$;

create function mati.m_market(p_union int, p_after bigint default 0) returns jsonb language plpgsql stable security definer set search_path = mati as $$ begin
  perform mati_private.me();
  return coalesce((select jsonb_agg(mati_private.biz_json(b) order by b.id) from (select * from businesses where union_id = p_union and status = 'approved' and id > p_after order by id limit 40) b), '[]');
end $$;

create function mati.m_business(p_id bigint) returns jsonb language plpgsql stable security definer set search_path = mati as $$
declare u uuid := mati_private.me(); b businesses; begin
  select * into b from businesses where id = p_id;
  if b.id is null or not (b.status in ('approved','suspended') or b.owner = u or mati_private.has(u, 'solopreneur', b.union_id) or mati_private.has(u, 'board', b.union_id) or mati_private.has(u, 'superadmin')) then raise exception 'not_found'; end if;
  return mati_private.biz_json(b) || jsonb_build_object('mine', b.owner = u,
    'purchases', coalesce((select jsonb_agg(mati_private.buy_json(p) order by p.id desc) from (select * from purchases where business_id = p_id and (status <> 'rejected' or b.owner = u) order by id desc limit 30) p), '[]'));
end $$;

create function mati.m_investments() returns jsonb language plpgsql stable security definer set search_path = mati as $$
declare u uuid := mati_private.me(); begin
  return coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'kind', i.kind, 'business_id', i.business_id, 'business', b.name, 'item', pu.item, 'union_id', i.union_id, 'union_bn', un.name_bn, 'union_en', un.name_en,
    'amount', i.amount, 'capital', i.capital, 'used', i.used, 'want_out', i.want_out, 'out_at', i.out_at, 'earned', i.earned, 'lost', i.lost, 'status', i.status, 'cooling_until', i.cooling_until, 'created_at', i.created_at,
    'trail', coalesce((select jsonb_agg(jsonb_build_object('purchase_id', p.id, 'business', o.name, 'item', p.item, 'unit', p.unit, 'qty', p.qty, 'sold_qty', p.sold_qty, 'cost', p.cost, 'sold_cost', p.sold_cost, 'sold_total', p.sold_total, 'status', p.status,
       'mine', a.amount, 'profit', a.profit, 'loss', a.loss, 'gap', p.gap, 'inv_bps', (p.shares->>'inv')::int, 'at', p.created_at) order by p.id desc)
       from (select * from allocs where investment_id = i.id order by purchase_id desc limit 12) a join purchases p on p.id = a.purchase_id join businesses o on o.id = p.business_id), '[]')) order by i.id desc)
    from (select * from investments where user_id = u order by id desc limit 50) i left join businesses b on b.id = i.business_id left join purchases pu on pu.id = i.purchase_id join unions un on un.id = i.union_id), '[]');
end $$;

create function mati.m_invest(p_kind text, p_amount bigint, p_union int, p_business bigint default null, p_purchase bigint default null, p_single_ok boolean default false) returns bigint language plpgsql security definer set search_path = mati as $$
declare u uuid := mati_private.me(); pr profiles; b businesses; q purchases; id_ bigint; cap bigint; tot bigint; begin
  select * into pr from profiles where id = u for update;
  if pr.kyc <> 'verified' then raise exception 'kyc_needed'; end if;
  if pr.risk_ok_at is null then raise exception 'risk_needed'; end if;
  if p_amount < mati_private.num('min_invest') then raise exception 'below_minimum'; end if;
  cap := case when exists (select 1 from roles where user_id = u and role = 'solopreneur') then mati_private.num('max_solo') else mati_private.num('max_investor') end;
  select coalesce(sum(amount), 0) into tot from balances where account = 'capital' and owner = u;
  if tot + p_amount > cap then raise exception 'over_person_limit'; end if;
  if p_kind = 'purchase' then
    select * into q from purchases where id = p_purchase for update; p_business := q.business_id;
    if q.status is distinct from 'request' then raise exception 'purchase_closed'; end if;
    if p_amount + coalesce((select sum(capital) from investments where purchase_id = q.id and status in ('cooling','active')), 0) > q.cost then raise exception 'over_purchase_need'; end if;
  end if;
  if p_kind = 'pool' then p_business := null; p_purchase := null;
    if not exists (select 1 from unions where id = p_union and active) then raise exception 'union_not_open'; end if;
  else
    select * into b from businesses where id = p_business for update;
    if b.status is distinct from 'approved' then raise exception 'business_not_open'; end if;
    if b.owner = u then raise exception 'own_business'; end if;
    if p_amount + coalesce((select sum(capital) from investments where business_id = b.id and status in ('cooling','active')), 0) > b.want then raise exception 'business_full'; end if;
    -- a first-time investor is spread over five shops unless they say otherwise in so many words
    if not p_single_ok and not exists (select 1 from investments where user_id = u and status <> 'cancelled') then raise exception 'first_time_pool'; end if;
    p_union := b.union_id; if p_kind <> 'purchase' then p_purchase := null; end if;
  end if;
  if p_amount + coalesce((select sum(amount) from balances where account = 'capital' and union_id = p_union), 0) > mati_private.num('union_cap') then raise exception 'union_full'; end if;
  perform mati_private.gather_wallet(u, p_union, p_amount);
  insert into investments (user_id, union_id, kind, business_id, purchase_id, amount, capital, cooling_until)
    values (u, p_union, p_kind, p_business, p_purchase, p_amount, p_amount, now() + make_interval(days => mati_private.num('cooling_days')::int)) returning id into id_;
  perform mati_private.post(p_union, 'invest', 'inv:' || id_, jsonb_build_array(jsonb_build_array('wallet', u, -p_amount), jsonb_build_array('capital', u, p_amount)));
  return id_;
end $$;

create function mati.m_cancel(p_id bigint) returns void language plpgsql security definer set search_path = mati as $$
declare u uuid := mati_private.me(); i investments; begin
  select * into i from investments where id = p_id and user_id = u for update;
  if i.id is null then raise exception 'not_found'; end if;
  if i.status <> 'cooling' or i.used > 0 or i.cooling_until <= now() then raise exception 'cooling_over'; end if;
  update investments set status = 'cancelled', capital = 0 where id = p_id;
  perform mati_private.post(i.union_id, 'cancel', 'inv:' || p_id, jsonb_build_array(jsonb_build_array('capital', u, -i.capital), jsonb_build_array('wallet', u, i.capital)));
end $$;

-- up to the 10% reserve comes back at once; the rest after the notice period, as goods are sold
create function mati.m_withdraw_capital(p_id bigint, p_amount bigint) returns jsonb language plpgsql security definer set search_path = mati as $$
declare u uuid := mati_private.me(); i investments; quick bigint; begin
  select * into i from investments where id = p_id and user_id = u for update;
  if i.id is null then raise exception 'not_found'; end if;
  if i.status <> 'active' then raise exception 'still_cooling'; end if;
  if i.want_out > 0 then raise exception 'already_asked'; end if;
  if p_amount <= 0 or p_amount > i.capital then raise exception 'bad_amount'; end if;
  quick := case when p_amount <= i.capital * mati_private.num('reserve_bps') / 10000 then least(p_amount, i.capital - i.used) else 0 end;
  update investments set want_out = p_amount, out_at = now() where id = p_id;
  if quick < p_amount then update investments set out_at = now() + make_interval(days => mati_private.num('notice_days')::int) where id = p_id;
  else perform mati_private.release(p_id); end if;
  return jsonb_build_object('now', case when quick = p_amount then quick else 0 end);
end $$;

create function mati.m_pay(p_purpose text, p_amount bigint, p_method text, p_sender text default null, p_trx text default null, p_business bigint default null) returns jsonb language plpgsql security definer set search_path = mati as $$
declare u uuid := mati_private.me(); pr profiles; id_ bigint; o text; begin
  select * into pr from profiles where id = u;
  if p_purpose not in ('deposit','remit') then raise exception 'bad_request'; end if;
  if p_amount is null or p_amount < 1000 or p_amount > 100000000 then raise exception 'bad_amount'; end if;
  if (select count(*) from payments where user_id = u and status = 'pending') >= 10 then raise exception 'too_many_pending'; end if;
  if p_purpose = 'deposit' then
    if not (mati_private.cfg('money_open'))::boolean then raise exception 'money_closed'; end if;
    if pr.kyc <> 'verified' then raise exception 'kyc_needed'; end if;
  elsif not exists (select 1 from businesses where id = p_business and owner = u) then raise exception 'not_allowed'; end if;
  if p_method <> 'eps' and (length(trim(coalesce(p_trx, ''))) < 6 or coalesce(p_sender, '') = '') then raise exception 'trx_needed'; end if;
  if p_method = 'eps' then o := 'MATI-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 14)); p_trx := null; end if;
  begin insert into payments (user_id, union_id, purpose, amount, method, sender, trx, order_id, business_id)
    values (u, pr.union_id, p_purpose, p_amount, p_method, p_sender, upper(trim(p_trx)), o, p_business) returning id into id_;
  exception when unique_violation then raise exception 'trx_used'; end;
  if p_method <> 'eps' then perform mati_private.try_match(id_); end if;
  return (select jsonb_build_object('id', id, 'status', status, 'order_id', order_id) from payments where id = id_);
end $$;

create function mati.m_payout(p_amount bigint) returns bigint language plpgsql security definer set search_path = mati as $$
declare u uuid := mati_private.me(); p profiles; id_ bigint; home int; begin
  select * into p from profiles where id = u for update;
  if p.kyc <> 'verified' then raise exception 'kyc_needed'; end if;
  if p.payout_number is null then raise exception 'payout_account_needed'; end if;
  if p_amount < 1000 then raise exception 'bad_amount'; end if;
  home := p.union_id; perform mati_private.gather_wallet(u, home, p_amount);
  insert into payouts (user_id, union_id, payee, method, number, amount) values (u, home, p.name, p.payout_method, p.payout_number, p_amount) returning id into id_;
  perform mati_private.post(home, 'payout_ask', 'out:' || id_, jsonb_build_array(jsonb_build_array('wallet', u, -p_amount), jsonb_build_array('payable', null, p_amount)));
  return id_;
end $$;

create function mati.m_history(p_before timestamptz default null) returns jsonb language plpgsql stable security definer set search_path = mati as $$
declare u uuid := mati_private.me(); begin return jsonb_build_object(
  'lines', coalesce((select jsonb_agg(jsonb_build_object('kind', kind, 'account', account, 'amount', amount, 'at', at, 'ref', ref, 'hash', left(hash, 10)) order by at desc, seq desc) from (select * from ledger where owner = u and account = 'wallet' and kind not like 'transfer%' and (p_before is null or at < p_before) order by at desc, seq desc limit 50) l), '[]'),
  'payments', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'purpose', purpose, 'amount', amount, 'method', method, 'trx', trx, 'status', status, 'note', note, 'order_id', order_id, 'at', created_at) order by id desc) from (select * from payments where user_id = u order by id desc limit 20) p), '[]'),
  'payouts', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'amount', amount, 'method', method, 'number', number, 'status', status, 'ref', ref, 'at', created_at) order by id desc) from (select * from payouts where user_id = u order by id desc limit 20) p), '[]'));
end $$;

create function mati.m_verify(p_union int) returns jsonb language plpgsql stable security definer set search_path = mati as $$ declare u uuid := mati_private.me(); begin
  if not (mati_private.has(u, 'superadmin') or mati_private.has(u, 'solopreneur', p_union) or mati_private.has(u, 'board', p_union)) then raise exception 'not_allowed'; end if;
  return mati_private.verify_chain(p_union); end $$;

create function mati.m_complain(p_body text, p_business bigint default null) returns void language plpgsql security definer set search_path = mati as $$
declare u uuid := mati_private.me(); un int; begin
  if length(trim(p_body)) < 5 then raise exception 'write_more'; end if;
  un := coalesce((select union_id from businesses where id = p_business), (select union_id from profiles where id = u)); if un is null then raise exception 'choose_union'; end if;
  insert into complaints (user_id, union_id, business_id, body, due_at) values (u, un, p_business, left(p_body, 2000), now() + make_interval(days => mati_private.num('complaint_days')::int));
end $$;
create function mati.m_my_complaints() returns jsonb language sql stable security definer set search_path = mati as $$
  select coalesce(jsonb_agg(jsonb_build_object('body', body, 'status', status, 'reply', reply, 'at', at, 'due_at', due_at) order by id desc), '[]') from (select * from complaints where user_id = mati_private.me() order by id desc limit 20) c $$;

-- ───────────── entrepreneur ─────────────
create function mati.m_apply(p_name text, p_category text, p_about text, p_place text, p_cycle int, p_want bigint) returns bigint language plpgsql security definer set search_path = mati as $$
declare u uuid := mati_private.me(); pr profiles; id_ bigint; begin
  select * into pr from profiles where id = u;
  if pr.kyc <> 'verified' then raise exception 'kyc_needed'; end if;
  if length(trim(p_name)) < 2 then raise exception 'name_required'; end if;
  if p_want < 1000000 or p_want > 100000000 then raise exception 'bad_amount'; end if;
  if (select count(*) from businesses where owner = u and status in ('solo','board')) >= 2 then raise exception 'too_many_pending'; end if;
  insert into businesses (owner, union_id, name, category, about, place, cycle_days, risk, want) values (u, pr.union_id, left(trim(p_name), 80), p_category, left(p_about, 1000), left(p_place, 200), greatest(1, least(p_cycle, 240)),
    case p_category when 'farm' then 'high' when 'grocery' then 'low' when 'fuel' then 'low' else 'mid' end, p_want) returning id into id_;
  perform mati_private.tell(mati_private.solo_of(pr.union_id), 'নতুন ব্যবসার আবেদন: ' || p_name, 'New business application: ' || p_name);
  return id_;
end $$;

create function mati_private.my_buy(pid bigint) returns purchases language plpgsql set search_path = mati as $$
declare p purchases; begin
  select p1.* into p from purchases p1 join businesses b on b.id = p1.business_id where p1.id = pid and b.owner = mati_private.me() for update of p1;
  if p.id is null then raise exception 'not_found'; end if; return p;
end $$;

create function mati.m_buy(p_business bigint, p_item text, p_unit text, p_qty numeric, p_cost bigint, p_hint bigint, p_wholesaler text, p_method text, p_number text) returns bigint language plpgsql security definer set search_path = mati as $$
declare u uuid := mati_private.me(); b businesses; id_ bigint; begin
  select * into b from businesses where id = p_business and owner = u for update;
  if b.status is distinct from 'approved' then raise exception 'business_not_open'; end if;
  if p_cost < 10000 or p_qty <= 0 then raise exception 'bad_amount'; end if;
  if p_cost + coalesce((select sum(cost) from purchases where business_id = b.id and status in ('request','paying','sent','selling','loss_review')), 0) > b.want then raise exception 'over_business_limit'; end if;
  if length(trim(p_item)) < 2 or length(trim(p_wholesaler)) < 2 then raise exception 'name_required'; end if;
  if p_method <> 'bank' and p_number !~ '^01[3-9][0-9]{8}$' then raise exception 'bad_phone'; end if;
  if p_number in (select phone from profiles where id = u union select payout_number from profiles where id = u and payout_number is not null) then raise exception 'self_wholesaler'; end if;
  insert into purchases (business_id, union_id, item, unit, qty, cost, price_hint, wholesaler, wholesaler_method, wholesaler_number)
    values (b.id, b.union_id, left(trim(p_item), 80), left(p_unit, 20), p_qty, p_cost, p_hint, left(trim(p_wholesaler), 80), p_method, p_number) returning id into id_;
  perform mati_private.tell(mati_private.solo_of(b.union_id), b.name || ' মাল কিনতে চায়: ' || p_item || ', ' || mati_private.tk(p_cost), b.name || ' wants to buy ' || p_item || ', ' || mati_private.tk(p_cost));
  return id_;
end $$;

create function mati.m_received(p_id bigint) returns void language plpgsql security definer set search_path = mati as $$
declare p purchases := mati_private.my_buy(p_id); begin
  if p.status <> 'sent' then raise exception 'wrong_step'; end if; update purchases set status = 'selling', received_at = now() where id = p_id; end $$;

create function mati.m_sell(p_id bigint, p_qty numeric, p_total bigint, p_channel text, p_method text default null, p_sender text default null, p_trx text default null) returns jsonb language plpgsql security definer set search_path = mati as $$
declare p purchases := mati_private.my_buy(p_id); c bigint; before bigint; s bigint; pay bigint; begin
  if p.status <> 'selling' then raise exception 'wrong_step'; end if;
  if p_qty <= 0 or p.sold_qty + p_qty > p.qty then raise exception 'more_than_stock'; end if;
  if p_total <= 0 or p_channel not in ('digital','cash') then raise exception 'bad_amount'; end if;
  select coalesce(sum(cost), 0) into before from sales where purchase_id = p_id and status <> 'void';
  c := case when p.sold_qty + p_qty = p.qty then p.cost - before else least(p.cost - before, round(p.cost * p_qty / p.qty)::bigint) end;
  update purchases set sold_qty = sold_qty + p_qty where id = p_id;
  insert into sales (purchase_id, qty, total, cost, channel, status) values (p_id, p_qty, p_total, c, p_channel, case p_channel when 'cash' then 'booked' else 'pending' end) returning id into s;
  if p_channel = 'cash' then perform mati_private.book_sale(s); return jsonb_build_object('status', 'booked'); end if;
  if p_method not in ('bkash','nagad','rocket','qr','bank') or length(trim(coalesce(p_trx, ''))) < 6 or coalesce(p_sender, '') = '' then raise exception 'trx_needed'; end if;
  begin insert into payments (user_id, union_id, purpose, amount, method, sender, trx, business_id, sale_id) values (auth.uid(), p.union_id, 'sale', p_total, p_method, p_sender, upper(trim(p_trx)), p.business_id, s) returning id into pay;
  exception when unique_violation then raise exception 'trx_used'; end;
  perform mati_private.try_match(pay);
  return (select jsonb_build_object('status', case status when 'paid' then 'booked' else 'pending' end) from payments where id = pay);
end $$;

create function mati.m_writeoff(p_id bigint, p_reason text) returns void language plpgsql security definer set search_path = mati as $$
declare p purchases := mati_private.my_buy(p_id); c bigint; s bigint; begin
  if p.status <> 'selling' or p.sold_qty >= p.qty then raise exception 'wrong_step'; end if;
  if length(trim(p_reason)) < 5 then raise exception 'write_more'; end if;
  select p.cost - coalesce(sum(cost), 0) into c from sales where purchase_id = p_id and status <> 'void';
  update purchases set loss_reason = left(p_reason, 500), sold_qty = qty where id = p_id;
  insert into sales (purchase_id, qty, total, cost, channel, status) values (p_id, p.qty - p.sold_qty, 0, c, 'writeoff', 'booked') returning id into s;
  update purchases set sold_cost = sold_cost + c where id = p_id;
  perform mati_private.post(p.union_id, 'writeoff', 'sale:' || s, jsonb_build_array(jsonb_build_array('goods', null, -c), jsonb_build_array('batch', null, -c)));
  perform mati_private.raise_flag(b, 'writeoff', jsonb_build_object('item', p.item, 'cost', c), p_id) from businesses b where b.id = p.business_id;
  perform mati_private.try_settle(p_id);
end $$;

-- ───────────── solopreneur ─────────────
create function mati.m_solo(p_union int) returns jsonb language plpgsql stable security definer set search_path = mati as $$
declare u uuid := mati_private.me(); begin
  if not (mati_private.has(u, 'solopreneur', p_union) or mati_private.has(u, 'superadmin')) then raise exception 'not_allowed'; end if;
  return jsonb_build_object(
  'bal', (select coalesce(jsonb_object_agg(account, s), '{}') from (select account, sum(amount) s from balances where union_id = p_union group by account) q),
  'investors', (select count(distinct user_id) from investments where union_id = p_union and status in ('cooling','active')),
  'members', (select count(*) from profiles where union_id = p_union), 'shops', (select count(*) from businesses where union_id = p_union and status = 'approved'),
  'solo_earned', (select coalesce(sum(amount), 0) from ledger where owner = u and union_id = p_union and account = 'wallet' and kind = 'profit'),
  'kyc', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'name', name, 'phone', phone, 'nid4', nid_last4, 'dob', dob, 'grp', grp)) from (select * from profiles where union_id = p_union and kyc = 'pending' order by created_at limit 50) q), '[]'),
  'kyc_n', (select count(*) from profiles where union_id = p_union and kyc = 'pending'),
  'biz', coalesce((select jsonb_agg(mati_private.biz_json(b) order by b.id) from (select * from businesses where union_id = p_union and status = 'solo' order by id limit 50) b), '[]'),
  'buys', coalesce((select jsonb_agg(mati_private.buy_json(p) || jsonb_build_object('business', (select name from businesses where id = p.business_id)) order by p.id) from (select * from purchases where union_id = p_union and status in ('request','loss_review') order by id limit 50) p), '[]'),
  'flags', coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'rule', f.rule, 'detail', f.detail, 'business', b.name, 'business_id', b.id, 'at', f.at) order by f.id desc) from (select * from flags where union_id = p_union and status = 'open' order by id desc limit 50) f join businesses b on b.id = f.business_id), '[]'),
  'dues', coalesce((select jsonb_agg(jsonb_build_object('name', p.name, 'phone', p.phone, 'amount', b.amount) order by b.amount desc) from (select * from balances where union_id = p_union and account = 'due' and amount > 0 order by amount desc limit 20) b join profiles p on p.id = b.owner), '[]'));
end $$;

create function mati.m_kyc(p_user uuid, p_ok boolean, p_note text default null) returns void language plpgsql security definer set search_path = mati as $$
declare un int; u uuid := mati_private.me(); begin
  select union_id into un from profiles where id = p_user and kyc = 'pending' for update;
  if not (mati_private.has(u, 'solopreneur', un) or mati_private.has(u, 'superadmin')) then raise exception 'not_allowed'; end if;
  if u = p_user and not mati_private.has(u, 'superadmin') then raise exception 'not_your_own'; end if;
  update profiles set kyc = case when p_ok then 'verified' else 'rejected' end, kyc_note = p_note, nid_hash = case when p_ok then nid_hash end where id = p_user;
  perform mati_private.tell(p_user, case when p_ok then 'আপনার পরিচয় যাচাই হয়েছে। এখন বিনিয়োগ করতে পারবেন।' else 'পরিচয় যাচাই হয়নি: ' || coalesce(p_note, '') end, case when p_ok then 'Your identity is verified. You can invest now.' else 'Identity not verified: ' || coalesce(p_note, '') end);
end $$;

create function mati.m_biz_review(p_id bigint, p_ok boolean, p_note text) returns void language plpgsql security definer set search_path = mati as $$
declare b businesses; u uuid; r record; begin
  select * into b from businesses where id = p_id for update; u := mati_private.need('solopreneur', b.union_id);
  if b.status <> 'solo' then raise exception 'wrong_step'; end if; if b.owner = u then raise exception 'not_your_own'; end if;
  if length(trim(coalesce(p_note, ''))) < 5 then raise exception 'reason_needed'; end if;
  update businesses set status = case when p_ok then 'board' else 'rejected' end, solo_note = p_note where id = p_id;
  if p_ok then for r in select user_id from roles where union_id = b.union_id and role = 'board' loop perform mati_private.tell(r.user_id, 'বোর্ডের ভোট দরকার: ' || b.name, 'Board vote needed: ' || b.name); end loop;
  else perform mati_private.tell(b.owner, 'আবেদন এখন অনুমোদন হয়নি। কারণ: ' || p_note, 'Not approved for now. Reason: ' || p_note); end if;
end $$;

create function mati.m_buy_review(p_id bigint, p_ok boolean, p_note text default null) returns void language plpgsql security definer set search_path = mati as $$
declare p purchases; b businesses; u uuid; r record; begin
  select * into p from purchases where id = p_id for update; u := mati_private.need('solopreneur', p.union_id); select * into b from businesses where id = p.business_id;
  if p.status <> 'request' then raise exception 'wrong_step'; end if; if b.owner = u then raise exception 'not_your_own'; end if;
  if p_ok then
    if b.status <> 'approved' then raise exception 'business_not_open'; end if;
    perform mati_private.fund(p_id);
    update purchases set status = 'paying', shares = mati_private.cfg('shares') where id = p_id;
    -- money tied to this purchase that was still cooling off is no longer needed: hand it back
    for r in select id from investments where purchase_id = p_id and status in ('cooling','active') and used = 0 loop
      update investments set status = 'active', want_out = capital, out_at = now() where id = r.id; perform mati_private.release(r.id); end loop;
    insert into payouts (purchase_id, union_id, payee, method, number, amount) values (p_id, p.union_id, p.wholesaler, p.wholesaler_method, p.wholesaler_number, p.cost);
  else
    if length(trim(coalesce(p_note, ''))) < 5 then raise exception 'reason_needed'; end if;
    update purchases set status = 'rejected', note = p_note where id = p_id;
    for r in select * from investments where purchase_id = p_id and status in ('cooling','active') for update loop
      update investments set status = 'active', want_out = capital, out_at = now() where id = r.id; perform mati_private.release(r.id); end loop;
  end if;
  perform mati_private.tell(b.owner, p.item || case when p_ok then ' কেনার অনুমোদন হয়েছে। টাকা পাইকারের কাছে যাচ্ছে।' else ' কেনা অনুমোদন হয়নি: ' || p_note end, p.item || case when p_ok then ' approved. The money is going to the wholesaler.' else ' not approved: ' || p_note end);
end $$;

create function mati.m_loss_note(p_id bigint, p_honest boolean, p_note text) returns void language plpgsql security definer set search_path = mati as $$
declare p purchases; begin select * into p from purchases where id = p_id for update; perform mati_private.need('solopreneur', p.union_id);
  if p.status <> 'loss_review' then raise exception 'wrong_step'; end if; if length(trim(coalesce(p_note, ''))) < 5 then raise exception 'reason_needed'; end if;
  update purchases set loss_honest = p_honest, loss_note = p_note where id = p_id; end $$;

create function mati.m_flag(p_id bigint, p_ok boolean, p_note text) returns void language plpgsql security definer set search_path = mati as $$
declare f flags; begin select * into f from flags where id = p_id for update; perform mati_private.need('solopreneur', f.union_id);
  if length(trim(coalesce(p_note, ''))) < 5 then raise exception 'reason_needed'; end if;
  update flags set status = case when p_ok then 'cleared' else 'upheld' end, note = p_note, done_at = now() where id = p_id and status = 'open'; end $$;

-- ───────────── union board ─────────────
create function mati.m_board(p_union int) returns jsonb language plpgsql stable security definer set search_path = mati as $$
declare u uuid := mati_private.me(); begin
  if not (mati_private.has(u, 'board', p_union) or mati_private.has(u, 'superadmin')) then raise exception 'not_allowed'; end if;
  return jsonb_build_object('quorum', mati_private.num('board_quorum'), 'members', (select count(*) from roles where union_id = p_union and role = 'board'),
  'biz', coalesce((select jsonb_agg(mati_private.biz_json(b) || jsonb_build_object('yes', (select count(*) from board_votes where business_id = b.id and yes), 'no', (select count(*) from board_votes where business_id = b.id and not yes),
     'mine', (select yes from board_votes where business_id = b.id and member = u)) order by b.id) from (select * from businesses where union_id = p_union and status = 'board' order by id limit 50) b), '[]'),
  'shops', coalesce((select jsonb_agg(mati_private.biz_json(b) || jsonb_build_object('flags', (select count(*) from flags where business_id = b.id and status in ('open','upheld'))) order by b.id) from (select * from businesses where union_id = p_union and status in ('approved','suspended') order by id limit 100) b), '[]'),
  'losses', coalesce((select jsonb_agg(mati_private.buy_json(p) || jsonb_build_object('business', (select name from businesses where id = p.business_id)) order by p.id) from (select * from purchases where union_id = p_union and status = 'loss_review' order by id limit 50) p), '[]'),
  'complaints', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'body', c.body, 'name', p.name, 'due_at', c.due_at, 'business', b.name) order by c.due_at) from (select * from complaints where union_id = p_union and status = 'open' order by due_at limit 50) c join profiles p on p.id = c.user_id left join businesses b on b.id = c.business_id), '[]'));
end $$;

create function mati.m_vote(p_id bigint, p_yes boolean, p_reason text default '') returns text language plpgsql security definer set search_path = mati as $$
declare b businesses; u uuid; q int := mati_private.num('board_quorum'); y int; n int; begin
  select * into b from businesses where id = p_id for update; u := mati_private.need('board', b.union_id);
  if b.status <> 'board' then raise exception 'wrong_step'; end if; if b.owner = u then raise exception 'not_your_own'; end if;
  if not p_yes and length(trim(coalesce(p_reason, ''))) < 5 then raise exception 'reason_needed'; end if;
  insert into board_votes values (p_id, u, p_yes, coalesce(p_reason, '')) on conflict (business_id, member) do update set yes = excluded.yes, reason = excluded.reason, at = now();
  select count(*) filter (where yes), count(*) filter (where not yes) into y, n from board_votes where business_id = p_id;
  if y >= q then update businesses set status = 'approved', approved_at = now() where id = p_id;
    perform mati_private.tell(b.owner, 'অভিনন্দন! ' || b.name || ' অনুমোদন পেয়েছে।', 'Congratulations! ' || b.name || ' is approved.'); return 'approved';
  elsif n >= q then update businesses set status = 'rejected' where id = p_id;
    perform mati_private.tell(b.owner, b.name || ' বোর্ডে অনুমোদন পায়নি। কারণ: ' || p_reason, b.name || ' was not approved. Reason: ' || p_reason); return 'rejected'; end if;
  return 'counted';
end $$;

create function mati.m_shop_stop(p_id bigint, p_stop boolean) returns void language plpgsql security definer set search_path = mati as $$
declare b businesses; u uuid := mati_private.me(); begin select * into b from businesses where id = p_id for update;
  if not (mati_private.has(u, 'board', b.union_id) or mati_private.has(u, 'superadmin')) then raise exception 'not_allowed'; end if;
  if b.status not in ('approved','suspended') then raise exception 'wrong_step'; end if;
  update businesses set status = case when p_stop then 'suspended' else 'approved' end where id = p_id;
  perform mati_private.tell(b.owner, b.name || case when p_stop then ' স্থগিত করা হয়েছে।' else ' আবার চালু হয়েছে।' end, b.name || case when p_stop then ' is suspended.' else ' is open again.' end); end $$;

create function mati.m_answer(p_id bigint, p_reply text) returns void language plpgsql security definer set search_path = mati as $$
declare c complaints; begin select * into c from complaints where id = p_id for update; perform mati_private.need('board', c.union_id);
  if length(trim(p_reply)) < 5 then raise exception 'write_more'; end if;
  update complaints set status = 'answered', reply = p_reply, done_at = now() where id = p_id;
  perform mati_private.tell(c.user_id, 'আপনার অভিযোগের উত্তর এসেছে।', 'Your complaint has an answer.'); end $$;

create function mati.m_loss_decide(p_id bigint, p_honest boolean, p_solo_pays boolean default false) returns void language plpgsql security definer set search_path = mati as $$
declare p purchases; u uuid := mati_private.me(); begin select * into p from purchases where id = p_id for update;
  if not (mati_private.has(u, 'board', p.union_id) or mati_private.has(u, 'superadmin')) then raise exception 'not_allowed'; end if;
  if p.status <> 'loss_review' then raise exception 'wrong_step'; end if;
  if exists (select 1 from businesses where id = p.business_id and owner = u) then raise exception 'not_your_own'; end if;
  update purchases set loss_honest = p_honest where id = p_id;
  if not p_honest then update businesses set status = 'suspended' where id = p.business_id; end if;
  perform mati_private.settle(p_id, p_solo_pays and not p_honest); end $$;

-- ───────────── super admin (MindMax) ─────────────
create function mati.m_admin() returns jsonb language plpgsql stable security definer set search_path = mati as $$ begin perform mati_private.need('superadmin');
  return jsonb_build_object(
  'bal', (select coalesce(jsonb_object_agg(account, s), '{}') from (select account, sum(amount) s from balances group by account) q),
  'users', (select count(*) from profiles), 'unions', (select count(*) from unions where active), 'unions_all', (select count(*) from unions),
  'shops', (select count(*) from businesses where status = 'approved'), 'investors', (select count(distinct owner) from balances where account = 'capital' and amount > 0),
  'flags', (select count(*) from flags where status = 'open'),
  'payments', coalesce((select jsonb_agg(jsonb_build_object('id', y.id, 'purpose', y.purpose, 'amount', y.amount, 'method', y.method, 'trx', y.trx, 'sender', y.sender, 'name', p.name, 'at', y.created_at) order by y.id) from (select * from payments where status = 'pending' and method <> 'eps' order by id limit 50) y join profiles p on p.id = y.user_id), '[]'),
  'payouts', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'payee', payee, 'method', method, 'number', number, 'amount', amount, 'goods', purchase_id is not null, 'at', created_at) order by id) from (select * from payouts where status = 'queued' order by id limit 50) o), '[]'),
  'active', coalesce((select jsonb_agg(jsonb_build_object('id', un.id, 'bn', un.name_bn, 'en', un.name_en, 'ubn', un.upazila_bn, 'uen', un.upazila_en, 'solo', p.name, 'solo_phone', p.phone,
     'capital', coalesce((select sum(amount) from balances where union_id = un.id and account = 'capital'), 0), 'members', (select count(*) from profiles where union_id = un.id),
     'board', (select count(*) from roles where union_id = un.id and role = 'board')) order by un.id) from (select * from unions where active order by id limit 200) un left join profiles p on p.id = mati_private.solo_of(un.id)), '[]')); end $$;

create function mati.m_pay_decide(p_id bigint, p_ok boolean, p_note text default null) returns void language plpgsql security definer set search_path = mati as $$
declare u uuid := mati_private.need('superadmin'); p payments; begin
  select * into p from payments where id = p_id for update; if p.status <> 'pending' then raise exception 'payment_closed'; end if;
  if p.user_id = u then raise exception 'not_your_own'; end if;
  if p_ok then update sms_receipts set payment_id = p_id where method = p.method and upper(trx) = p.trx and payment_id is null; perform mati_private.confirm(p_id, 'admin:' || u); return; end if;
  update payments set status = 'rejected', note = p_note, done_at = now(), done_by = 'admin:' || u where id = p_id;
  if p.sale_id is not null then update sales set status = 'void' where id = p.sale_id;
    update purchases set sold_qty = sold_qty - (select qty from sales where id = p.sale_id) where id = (select purchase_id from sales where id = p.sale_id); end if;
  perform mati_private.tell(p.user_id, 'পেমেন্ট মেলেনি (' || coalesce(p.trx, p.order_id) || '): ' || coalesce(p_note, ''), 'Payment not matched (' || coalesce(p.trx, p.order_id) || '): ' || coalesce(p_note, '')); end $$;

create function mati.m_payout_done(p_id bigint, p_ok boolean, p_ref text) returns void language plpgsql security definer set search_path = mati as $$
declare o payouts; b businesses; p purchases; begin perform mati_private.need('superadmin');
  select * into o from payouts where id = p_id for update; if o.status <> 'queued' then raise exception 'payment_closed'; end if;
  if length(trim(coalesce(p_ref, ''))) < 4 then raise exception 'ref_needed'; end if;
  update payouts set status = case when p_ok then 'sent' else 'failed' end, ref = p_ref, done_at = now() where id = p_id;
  if o.purchase_id is not null then
    select * into p from purchases where id = o.purchase_id for update; select * into b from businesses where id = p.business_id;
    if p_ok then update purchases set status = 'sent' where id = p.id;
      perform mati_private.post(p.union_id, 'goods_paid', 'purchase:' || p.id, jsonb_build_array(jsonb_build_array('trust', null, -p.cost), jsonb_build_array('goods', null, p.cost)));
      perform mati_private.tell(b.owner, 'পাইকার ' || p.wholesaler || ' টাকা পেয়েছেন। মাল বুঝে নিয়ে জানান।', p.wholesaler || ' has been paid. Confirm when the goods arrive.');
    else  -- wrong number etc: the money goes back to the investors' idle capital and the shopkeeper asks again
      update investments i set used = i.used - a.amount from allocs a where a.purchase_id = p.id and a.investment_id = i.id;
      delete from allocs where purchase_id = p.id; update purchases set status = 'request', note = p_ref where id = p.id;
    end if;
  elsif p_ok then perform mati_private.post(o.union_id, 'payout', 'out:' || p_id, jsonb_build_array(jsonb_build_array('payable', null, -o.amount), jsonb_build_array('trust', null, -o.amount)));
    perform mati_private.tell(o.user_id, mati_private.tk(o.amount) || ' পাঠানো হয়েছে। রেফ: ' || p_ref, mati_private.tk(o.amount) || ' sent. Ref: ' || p_ref);
  else perform mati_private.post(o.union_id, 'payout_back', 'out:' || p_id, jsonb_build_array(jsonb_build_array('payable', null, -o.amount), jsonb_build_array('wallet', o.user_id, o.amount)));
    perform mati_private.tell(o.user_id, mati_private.tk(o.amount) || ' পাঠানো যায়নি, ওয়ালেটে ফিরেছে: ' || p_ref, mati_private.tk(o.amount) || ' could not be sent and is back in your wallet: ' || p_ref); end if; end $$;

create function mati.m_role(p_phone text, p_role text, p_union int, p_on boolean default true) returns void language plpgsql security definer set search_path = mati as $$
declare t uuid; begin perform mati_private.need('superadmin'); select id into t from profiles where phone = p_phone;
  if t is null then raise exception 'no_such_user'; end if; if p_role not in ('solopreneur','board') then raise exception 'bad_request'; end if;
  if not p_on then delete from roles where user_id = t and role = p_role and union_id = p_union; return; end if;
  if (select kyc from profiles where id = t) <> 'verified' then raise exception 'kyc_needed'; end if;
  if exists (select 1 from roles where user_id = t and union_id = p_union and role <> p_role) then raise exception 'one_role_per_union'; end if;
  if p_role = 'board' and (select count(*) from roles where union_id = p_union and role = 'board') >= 9 then raise exception 'board_full'; end if;
  if p_role = 'solopreneur' then delete from roles where union_id = p_union and role = 'solopreneur'; update unions set active = true where id = p_union; end if;
  insert into roles values (t, p_role, p_union) on conflict do nothing;
  perform mati_private.tell(t, 'আপনাকে নতুন দায়িত্ব দেওয়া হয়েছে।', 'You have been given a new role.'); end $$;
create function mati.m_union_open(p_union int, p_open boolean) returns void language plpgsql security definer set search_path = mati as $$ begin perform mati_private.need('superadmin'); update unions set active = p_open where id = p_union; end $$;

create function mati.m_set(p_key text, p_value jsonb) returns void language plpgsql security definer set search_path = mati as $$ begin perform mati_private.need('superadmin');
  if not exists (select 1 from settings where key = p_key) then raise exception 'bad_request'; end if;
  if p_key = 'shares' and ((p_value->>'ent')::int + (p_value->>'inv')::int + (p_value->>'solo')::int + (p_value->>'ops')::int + (p_value->>'buffer')::int <> 10000
     or least((p_value->>'ent')::int, (p_value->>'inv')::int, (p_value->>'solo')::int, (p_value->>'ops')::int, (p_value->>'buffer')::int) < 0) then raise exception 'shares_must_be_100'; end if;
  if p_key = 'money_open' and jsonb_typeof(p_value) <> 'boolean' then raise exception 'bad_request'; end if;
  if jsonb_typeof((select value from settings where key = p_key)) = 'number' and (jsonb_typeof(p_value) <> 'number' or (p_value #>> '{}')::numeric < 0) then raise exception 'bad_amount'; end if;
  update settings set value = p_value where key = p_key; end $$;
create function mati.m_find(p_q text) returns jsonb language plpgsql stable security definer set search_path = mati as $$ begin perform mati_private.need('superadmin');
  return coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'phone', p.phone, 'kyc', p.kyc, 'nid4', p.nid_last4, 'suspended', p.suspended, 'union_id', p.union_id, 'roles', (select coalesce(jsonb_agg(jsonb_build_object('role', role, 'union_id', union_id)), '[]') from roles where user_id = p.id)))
    from (select * from profiles where phone like regexp_replace(p_q, '[^0-9]', '', 'g') || '%' and length(regexp_replace(p_q, '[^0-9]', '', 'g')) >= 5 limit 20) p), '[]'); end $$;
create function mati.m_suspend(p_user uuid, p_on boolean) returns void language plpgsql security definer set search_path = mati as $$ declare u uuid := mati_private.need('superadmin'); begin
  if u = p_user then raise exception 'not_your_own'; end if; update profiles set suspended = p_on where id = p_user; end $$;

-- ───────────── called only by the server functions (service key) ─────────────
create function mati.s_otp_new(p_phone text, p_purpose text, p_ip text) returns text language plpgsql security definer set search_path = mati, extensions as $$
declare c text; begin
  if p_phone !~ '^01[3-9][0-9]{8}$' then raise exception 'bad_phone'; end if;
  if p_purpose = 'signup' and exists (select 1 from profiles where phone = p_phone) then raise exception 'phone_exists'; end if;
  if p_purpose = 'reset' and not exists (select 1 from profiles where phone = p_phone) then raise exception 'no_such_user'; end if;
  if exists (select 1 from mati_private.otps where phone = p_phone and purpose = p_purpose and sent_at > now() - interval '60 seconds') then raise exception 'wait_a_minute'; end if;
  if (select count(*) from mati_private.otp_log where phone = p_phone and at > now() - interval '1 day') >= 6 or (select count(*) from mati_private.otp_log where ip = p_ip and at > now() - interval '1 hour') >= 20 then raise exception 'too_many_codes'; end if;
  c := lpad((('x' || encode(gen_random_bytes(4), 'hex'))::bit(32)::bigint % 1000000)::text, 6, '0');
  insert into mati_private.otps values (p_phone, p_purpose, encode(hmac(c, p_phone || (select value from mati_private.config where key = 'otp_pepper'), 'sha256'), 'hex'), now() + interval '5 minutes', 0, now())
    on conflict (phone, purpose) do update set code_hash = excluded.code_hash, expires_at = excluded.expires_at, tries = 0, sent_at = now();
  insert into mati_private.otp_log values (p_phone, p_ip); return c; end $$;
-- returns false instead of raising, so that the failed try is really counted
create function mati.s_otp_check(p_phone text, p_purpose text, p_code text) returns boolean language plpgsql security definer set search_path = mati, extensions as $$
declare o mati_private.otps; begin
  select * into o from mati_private.otps where phone = p_phone and purpose = p_purpose for update;
  if o.phone is null or o.expires_at < now() or o.tries >= 5 then return false; end if;
  if o.code_hash = encode(hmac(p_code, p_phone || (select value from mati_private.config where key = 'otp_pepper'), 'sha256'), 'hex') then delete from mati_private.otps where phone = p_phone and purpose = p_purpose; return true; end if;
  update mati_private.otps set tries = tries + 1 where phone = p_phone and purpose = p_purpose; return false; end $$;
create function mati.s_profile(p_id uuid, p_phone text, p_name text) returns void language plpgsql security definer set search_path = mati as $$ begin
  insert into profiles (id, phone, name) values (p_id, p_phone, left(trim(p_name), 80));
  if p_phone = any (string_to_array((select value from mati_private.config where key = 'superadmin_phones'), ',')) then insert into roles values (p_id, 'superadmin', null); end if; end $$;
create function mati.s_uid(p_phone text) returns uuid language sql stable security definer set search_path = mati as $$ select id from profiles where phone = p_phone $$;
create function mati.s_order(p_order text) returns jsonb language sql stable security definer set search_path = mati as $$
  select jsonb_build_object('id', y.id, 'user_id', y.user_id, 'amount', y.amount, 'status', y.status, 'purpose', y.purpose, 'name', p.name, 'phone', p.phone) from payments y join profiles p on p.id = y.user_id where y.order_id = p_order $$;
create function mati.s_order_paid(p_order text, p_amount bigint, p_txn text) returns text language plpgsql security definer set search_path = mati as $$
declare p payments; begin select * into p from payments where order_id = p_order for update;
  if p.id is null then raise exception 'not_found'; end if; if p.status = 'paid' then return 'paid'; end if;
  if p_amount < p.amount then raise exception 'amount_mismatch'; end if;
  update payments set note = p_txn where id = p.id; perform mati_private.confirm(p.id, 'eps'); return 'paid'; end $$;
create function mati.s_receipt(p_method text, p_trx text, p_amount bigint, p_sender text) returns text language plpgsql security definer set search_path = mati as $$
declare pid bigint; begin
  insert into sms_receipts (method, trx, amount, sender) values (p_method, upper(trim(p_trx)), p_amount, p_sender) on conflict do nothing;
  select id into pid from payments where method = p_method and upper(trx) = upper(trim(p_trx)) and status = 'pending';
  if pid is not null and mati_private.try_match(pid) then return 'matched'; end if; return 'kept'; end $$;

-- ───────────── who may call what ─────────────
do $$ declare f record; begin
  for f in select p.oid::regprocedure sig, p.proname n from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'mati' and (p.proname like 'm\_%' or p.proname like 's\_%') loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig);
    if f.n like 's\_%' or f.n = 'm_daily' then execute format('grant execute on function %s to service_role', f.sig);
    else execute format('grant execute on function %s to authenticated', f.sig); end if;
    if f.n in ('m_public') then execute format('grant execute on function %s to anon', f.sig); end if;
  end loop;
  for f in select p.oid::regprocedure sig from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'mati_private' loop
    execute format('revoke all on function %s from public', f.sig); end loop;
end $$;
