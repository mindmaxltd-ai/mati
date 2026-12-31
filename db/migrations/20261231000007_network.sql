set search_path = mati, extensions;
-- Everything a shop sells is paid inside MATI · receipts · chat, files and calls · anchors (big suppliers) with balance and credit · transfers · photo KYC · fingerprint keys
set check_function_bodies = off;
insert into settings (key, value) values
  ('gateways', '{"eps":true,"ssl":false}'), ('ice', '[{"urls":"stun:stun.l.google.com:19302"}]'),
  ('transfer_open', 'false'), ('transfer_day_max', '2500000'), ('kyc_photos', 'true');

-- ───────────── the shop's own goods are paid into the shopkeeper's MATI wallet too ─────────────
alter table payments drop constraint payments_purpose_check, add constraint payments_purpose_check check (purpose in ('deposit','sale','remit','own'));
alter table payments add column item_id bigint references items, add column qty numeric(14,3);
create index on payments (business_id, id desc) where business_id is not null;

create function mati.m_own_bill(p_item bigint, p_qty numeric, p_total bigint) returns text language plpgsql security definer set search_path = mati as $$
declare i items; b businesses; o text := 'MATI-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 16)); begin
  select * into i from items where id = p_item; b := mati_private.my_shop(i.business_id);
  if p_qty is null or p_qty <= 0 or p_qty > i.qty then raise exception 'more_than_stock'; end if; if p_total is null or p_total < 1000 then raise exception 'bad_amount'; end if;
  insert into payments (user_id, union_id, purpose, amount, method, order_id, business_id, item_id, qty) values (b.owner, b.union_id, 'own', p_total, 'eps', o, b.id, i.id, p_qty); return o; end $$;
-- the printed (static) QR on the counter: the customer types the amount
create function mati.m_counter(p_business bigint) returns jsonb language sql stable security definer set search_path = mati as $$
  select jsonb_build_object('id', b.id, 'shop', b.name, 'category', b.category, 'open', b.status = 'approved') from businesses b where b.id = p_business and b.status in ('approved','suspended') $$;
create function mati.m_counter_pay(p_business bigint, p_total bigint) returns text language plpgsql security definer set search_path = mati as $$
declare b businesses; o text := 'MATI-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 16)); begin
  select * into b from businesses where id = p_business; if b.status is distinct from 'approved' then raise exception 'business_not_open'; end if;
  if p_total is null or p_total < 1000 or p_total > 20000000 then raise exception 'bad_amount'; end if;
  if (select count(*) from payments where business_id = b.id and purpose = 'own' and status = 'pending' and created_at > now() - interval '1 hour') >= 60 then raise exception 'too_many_pending'; end if;
  insert into payments (user_id, union_id, purpose, amount, method, order_id, business_id) values (b.owner, b.union_id, 'own', p_total, 'eps', o, b.id); return o; end $$;

alter function mati_private.confirm(bigint, text) rename to confirm0;
create function mati_private.confirm(pid bigint, who text) returns void language plpgsql set search_path = mati as $$
declare y payments; i items; q numeric; c bigint; begin
  select * into y from payments where id = pid for update;
  if y.purpose <> 'own' then perform mati_private.confirm0(pid, who);
    if y.status = 'pending' and y.purpose = 'sale' then perform mati_private.tell(y.user_id, 'বিক্রির ' || mati_private.tk(y.amount) || ' এসেছে।', 'A sale of ' || mati_private.tk(y.amount) || ' has been paid.');
    elsif y.status = 'pending' and y.purpose = 'remit' then perform mati_private.tell(y.user_id, 'নগদ বিক্রির ' || mati_private.tk(y.amount) || ' জমা হয়েছে।', mati_private.tk(y.amount) || ' of cash sales is in.'); end if;
    return; end if;
  if y.status = 'paid' then return; elsif y.status <> 'pending' then raise exception 'payment_closed'; end if;
  update payments set status = 'paid', done_at = now(), done_by = who where id = pid;
  perform mati_private.post(y.union_id, 'own_sale', 'pay:' || pid, jsonb_build_array(jsonb_build_array('trust', null, y.amount), jsonb_build_array('wallet', y.user_id, y.amount)));
  if y.item_id is not null then select * into i from items where id = y.item_id for update; q := least(y.qty, i.qty);
    if q > 0 then c := case when q = i.qty then i.value else round(i.value * q / i.qty) end; update items set qty = qty - q, value = value - c where id = i.id;
      insert into item_moves (business_id, item_id, dir, qty, total, cost, method) values (y.business_id, i.id, 'out', q, y.amount, c, y.method); end if; end if;
  perform mati_private.tell(y.user_id, 'ক্রেতা ' || mati_private.tk(y.amount) || ' দিয়েছেন। টাকা আপনার ওয়ালেটে।', 'A customer paid ' || mati_private.tk(y.amount) || ' into your wallet.'); end $$;

create or replace function mati_private.drop_bill(pid bigint, why text) returns void language plpgsql set search_path = mati as $$
declare y payments; s sales; begin select * into y from payments where id = pid for update; if y.status <> 'pending' then raise exception 'payment_closed'; end if;
  update payments set status = 'rejected', note = why, done_at = now() where id = pid; if y.sale_id is null then return; end if;
  update sales set status = 'void' where id = y.sale_id returning * into s; update purchases set sold_qty = sold_qty - s.qty where id = s.purchase_id; end $$;
create or replace function mati.m_bill_cancel(p_order text) returns void language plpgsql security definer set search_path = mati as $$
declare y payments; begin select * into y from payments where order_id = p_order and purpose in ('sale','own') and user_id = mati_private.me(); if y.id is null then raise exception 'not_found'; end if; perform mati_private.drop_bill(y.id, 'cancelled'); end $$;
create or replace function mati.m_bill_view(p_order text) returns jsonb language sql stable security definer set search_path = mati as $$
  select jsonb_build_object('order_id', y.order_id, 'business_id', b.id, 'shop', b.name, 'category', b.category, 'place', b.place, 'item', coalesce(p.item, i.item), 'unit', coalesce(p.unit, i.unit), 'qty', coalesce(s.qty, y.qty), 'amount', y.amount, 'status', y.status, 'sent', y.trx is not null, 'method', y.method, 'trx', coalesce(y.trx, y.note), 'at', y.created_at, 'paid_at', y.done_at,
    'numbers', mati_private.cfg('pay_numbers'), 'gateways', mati_private.cfg('gateways'))
  from payments y join businesses b on b.id = y.business_id left join sales s on s.id = y.sale_id left join purchases p on p.id = s.purchase_id left join items i on i.id = y.item_id where y.order_id = p_order and y.purpose in ('sale','own') $$;
create or replace function mati.m_bill_trx(p_order text, p_method text, p_sender text, p_trx text) returns text language plpgsql security definer set search_path = mati as $$
declare y payments; begin select * into y from payments where order_id = p_order and purpose in ('sale','own') for update;
  if y.id is null then raise exception 'not_found'; end if; if y.status <> 'pending' or y.trx is not null then raise exception 'payment_closed'; end if;
  if p_method not in ('bkash','nagad','rocket','qr','bank') or length(trim(coalesce(p_trx, ''))) not between 6 and 40 or length(coalesce(p_sender, '')) not between 6 and 30 then raise exception 'trx_needed'; end if;
  begin update payments set method = p_method, sender = p_sender, trx = upper(trim(p_trx)) where id = y.id; exception when unique_violation then raise exception 'trx_used'; end;
  perform mati_private.try_match(y.id); return (select status from payments where id = y.id); end $$;

-- ───────────── receipts: nothing extra is stored; each one is read from the permanent ledger or sale record ─────────────
-- numbers: L<union>-<line> wallet movement · S<id> sale of investors' goods · M<id> sale of own goods · MATI-… customer bill
create function mati.m_receipt(p_no text) returns jsonb language plpgsql stable security definer set search_path = mati as $$
declare u uuid := mati_private.me(); l ledger; r jsonb; y payments; o payouts; b businesses; begin
  if p_no ~ '^L[0-9]+-[0-9]+$' then
    select * into l from ledger where union_id = split_part(substr(p_no, 2), '-', 1)::int and seq = split_part(p_no, '-', 2)::bigint;
    if l.seq is null or not (l.owner = u or mati_private.has(u, 'superadmin')) or l.account <> 'wallet' then raise exception 'not_found'; end if;
    if l.ref like 'pay:%' then select * into y from payments where id = substr(l.ref, 5)::bigint; elsif l.ref like 'out:%' then select * into o from payouts where id = substr(l.ref, 5)::bigint; end if;
    return jsonb_build_object('no', p_no, 'type', l.kind, 'amount', l.amount, 'at', l.at, 'name', (select name from profiles where id = l.owner), 'method', coalesce(y.method, o.method), 'trx', coalesce(y.trx, y.note, o.ref), 'number', coalesce(y.sender, o.number), 'state', o.status, 'hash', l.hash,
      'union', (select jsonb_build_object('bn', name_bn, 'en', name_en) from unions where id = l.union_id),
      'about', case when l.ref like 'purchase:%' then (select jsonb_build_object('shop', x.name, 'item', p.item) from purchases p join businesses x on x.id = p.business_id where p.id = substr(l.ref, 10)::bigint)
                    when l.ref like 'inv:%' then (select jsonb_build_object('shop', x.name, 'item', p.item, 'kind', i.kind) from investments i left join businesses x on x.id = i.business_id left join purchases p on p.id = i.purchase_id where i.id = substr(l.ref, 5)::bigint)
                    when l.ref like 'order:%' then (select jsonb_build_object('shop', a.name, 'item', d.item) from orders d join anchors a on a.id = d.anchor_id where d.id = substr(l.ref, 7)::bigint) end);
  elsif p_no ~ '^[SM][0-9]+$' then
    if p_no like 'S%' then select jsonb_build_object('no', p_no, 'type', 'memo', 'amount', s.total, 'at', s.at, 'item', p.item, 'unit', p.unit, 'qty', s.qty, 'method', case s.channel when 'cash' then 'cash' else y2.method end, 'trx', y2.trx, 'b', p.business_id) into r from sales s join purchases p on p.id = s.purchase_id left join payments y2 on y2.sale_id = s.id where s.id = substr(p_no, 2)::bigint and s.status = 'booked' and s.channel <> 'writeoff';
    else select jsonb_build_object('no', p_no, 'type', 'memo', 'amount', m.total, 'at', m.at, 'item', i.item, 'unit', i.unit, 'qty', m.qty, 'method', m.method, 'b', m.business_id) into r from item_moves m join items i on i.id = m.item_id where m.id = substr(p_no, 2)::bigint and m.dir = 'out'; end if;
    select * into b from businesses where id = (r->>'b')::bigint; if b.id is null or not (b.owner = u or mati_private.has(u, 'superadmin') or mati_private.has(u, 'solopreneur', b.union_id)) then raise exception 'not_found'; end if;
    return (r - 'b') || jsonb_build_object('shop', b.name, 'place', b.place, 'union', (select jsonb_build_object('bn', name_bn, 'en', name_en) from unions where id = b.union_id));
  end if; raise exception 'not_found'; end $$;
-- movements and history carry their receipt number
drop function mati_private.sum_since(bigint, timestamptz); 
alter function mati_private.moves(bigint, timestamptz) rename to moves0;
create function mati_private.moves(bid bigint, since timestamptz) returns table (at timestamptz, dir text, src text, item text, unit text, qty numeric, total bigint, cost bigint, method text, share int, inv int, no text) language sql stable set search_path = mati as $$
  select s.at, case s.channel when 'writeoff' then 'lost' else 'out' end, 'mati', p.item, p.unit, s.qty, s.total, s.cost, case s.channel when 'digital' then coalesce((select y.method from payments y where y.sale_id = s.id limit 1), 'qr') else 'cash' end, (p.shares->>'ent')::int, (p.shares->>'inv')::int, case when s.channel <> 'writeoff' then 'S' || s.id end
    from sales s join purchases p on p.id = s.purchase_id where p.business_id = bid and s.status = 'booked' and s.at >= since
  union all select m.*, null from mati_private.moves0(bid, since) m where m.src = 'mati' and m.dir = 'in'
  union all select m.at, m.dir, 'own', i.item, i.unit, m.qty, m.total, m.cost, m.method, 10000, 0, case when m.dir = 'out' then 'M' || m.id end from item_moves m join items i on i.id = m.item_id where m.business_id = bid and m.at >= since
  -- counter QR: we know the money but not the goods, so it counts as sales and not as profit
  union all select y.done_at, 'out', 'own', 'কাউন্টার QR', '', 1, y.amount, y.amount, y.method, 10000, 0, null from payments y where y.business_id = bid and y.purpose = 'own' and y.status = 'paid' and y.item_id is null and y.done_at >= since $$;
create function mati_private.sum_since(bid bigint, since timestamptz) returns jsonb language sql stable set search_path = mati as $$
  select jsonb_build_object('sales', coalesce(sum(total) filter (where dir = 'out'), 0), 'n', count(*) filter (where dir = 'out'), 'in', coalesce(sum(total) filter (where dir = 'in'), 0), 'gap', coalesce(sum(total - cost) filter (where dir <> 'in'), 0),
    'mine', coalesce(sum(case when src = 'own' then total - cost else floor((total - cost) * coalesce(share, 6000) / 10000.0) end) filter (where dir <> 'in'), 0)::bigint) from mati_private.moves(bid, since) $$;
create or replace function mati.m_history(p_before timestamptz default null) returns jsonb language plpgsql stable security definer set search_path = mati as $$
declare u uuid := mati_private.me(); begin return jsonb_build_object(
  'lines', coalesce((select jsonb_agg(jsonb_build_object('no', 'L' || union_id || '-' || seq, 'kind', kind, 'account', account, 'amount', amount, 'at', at, 'ref', ref, 'hash', left(hash, 10)) order by at desc, seq desc) from (select * from ledger where owner = u and account = 'wallet' and kind not like 'transfer%' and (p_before is null or at < p_before) order by at desc, seq desc limit 50) l), '[]'),
  'payments', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'purpose', purpose, 'amount', amount, 'method', method, 'trx', trx, 'status', status, 'note', note, 'order_id', order_id, 'at', created_at) order by id desc) from (select * from payments where user_id = u and purpose <> 'own' order by id desc limit 20) p), '[]'),
  'payouts', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'amount', amount, 'method', method, 'number', number, 'status', status, 'ref', ref, 'at', created_at) order by id desc) from (select * from payouts where user_id = u order by id desc limit 20) p), '[]')); end $$;

-- messages the older functions did not send
create function mati_private.on_invest() returns trigger language plpgsql security definer set search_path = mati as $$ begin perform mati_private.tell(new.user_id, mati_private.tk(new.amount) || ' বিনিয়োগের জন্য রাখা হয়েছে।', mati_private.tk(new.amount) || ' is set aside to invest.'); return null; end $$;
create trigger say after insert on investments for each row execute function mati_private.on_invest();
create function mati_private.on_payout() returns trigger language plpgsql security definer set search_path = mati as $$ begin if new.user_id is not null then perform mati_private.tell(new.user_id, mati_private.tk(new.amount) || ' তোলার আবেদন পেয়েছি।', 'We have your request to cash out ' || mati_private.tk(new.amount) || '.'); end if; return null; end $$;
create trigger say after insert on payouts for each row execute function mati_private.on_payout();

-- ───────────── anchors: big suppliers inside MATI ─────────────
create table anchors (id bigint generated by default as identity primary key, user_id uuid not null unique references profiles, name text not null, about text not null default '', area text not null default '', phone text, status text not null default 'pending' check (status in ('pending','approved','suspended')), created_at timestamptz not null default now());
create table anchor_items (id bigint generated by default as identity primary key, anchor_id bigint not null references anchors, item text not null, unit text not null, price bigint not null check (price > 0), min_qty numeric(14,3) not null default 1, active boolean not null default true);
create index on anchor_items (anchor_id) where active;
create table credit_lines (anchor_id bigint not null references anchors, business_id bigint not null references businesses, max bigint not null check (max >= 0), days int not null default 15 check (days between 1 and 90), primary key (anchor_id, business_id));
create table orders (id bigint generated by default as identity primary key, anchor_id bigint not null references anchors, business_id bigint not null references businesses, item text not null, unit text not null, qty numeric(14,3) not null check (qty > 0), total bigint not null check (total > 0),
  pay text not null check (pay in ('invest','balance','credit')), status text not null default 'new' check (status in ('solo','new','sent','done','declined')), purchase_id bigint unique references purchases, owed bigint not null default 0 check (owed >= 0), due_at timestamptz, note text, created_at timestamptz not null default now(), done_at timestamptz);
create index on orders (anchor_id, id desc); create index on orders (business_id, id desc); create index on orders (business_id) where owed > 0;

create function mati_private.my_anchor() returns anchors language plpgsql stable set search_path = mati as $$ declare a anchors; begin select * into a from anchors where user_id = mati_private.me() and status = 'approved'; if a.id is null then raise exception 'not_allowed'; end if; return a; end $$;
create function mati.m_anchor_apply(p_name text, p_about text, p_area text, p_phone text) returns void language plpgsql security definer set search_path = mati as $$ declare u uuid := mati_private.me(); begin
  if (select kyc from profiles where id = u) <> 'verified' then raise exception 'kyc_needed'; end if; if length(trim(p_name)) < 2 then raise exception 'name_required'; end if;
  insert into anchors (user_id, name, about, area, phone) values (u, left(trim(p_name), 80), left(p_about, 500), left(p_area, 200), left(p_phone, 20)) on conflict (user_id) do update set name = excluded.name, about = excluded.about, area = excluded.area, phone = excluded.phone; end $$;
create function mati.m_anchor_set(p_id bigint, p_status text) returns void language plpgsql security definer set search_path = mati as $$ declare a anchors; begin perform mati_private.need('superadmin'); update anchors set status = p_status where id = p_id returning * into a; perform mati_private.tell(a.user_id, case p_status when 'approved' then a.name || ' এখন মাটির অ্যাঙ্কার।' else a.name || ' স্থগিত।' end, case p_status when 'approved' then a.name || ' is now a MATI anchor.' else a.name || ' is suspended.' end); end $$;
create function mati.m_anchor_item(p_id bigint, p_item text, p_unit text, p_price bigint, p_min numeric, p_active boolean default true) returns void language plpgsql security definer set search_path = mati as $$ declare a anchors := mati_private.my_anchor(); begin
  if length(trim(coalesce(p_item, ''))) < 2 then raise exception 'name_required'; end if; if p_price is null or p_price <= 0 then raise exception 'bad_amount'; end if;
  if p_id is null then insert into anchor_items (anchor_id, item, unit, price, min_qty) values (a.id, left(trim(p_item), 80), left(p_unit, 20), p_price, greatest(0.001, coalesce(p_min, 1)));
  else update anchor_items set item = left(trim(p_item), 80), unit = p_unit, price = p_price, min_qty = greatest(0.001, coalesce(p_min, 1)), active = p_active where id = p_id and anchor_id = a.id; end if; end $$;
create function mati_private.owed(bid bigint, aid bigint default null) returns bigint language sql stable set search_path = mati as $$ select coalesce(sum(case when status = 'done' then owed when pay = 'credit' and status in ('new','sent') then total else 0 end), 0)::bigint from orders where business_id = bid and (aid is null or anchor_id = aid) $$;

create function mati.m_anchors(p_business bigint) returns jsonb language plpgsql stable security definer set search_path = mati as $$ declare b businesses := mati_private.my_shop(p_business); begin return jsonb_build_object(
  'anchors', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name, 'about', a.about, 'area', a.area, 'credit', coalesce(c.max, 0), 'days', c.days, 'used', mati_private.owed(b.id, a.id),
     'items', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'item', i.item, 'unit', i.unit, 'price', i.price, 'min_qty', i.min_qty) order by i.item) from anchor_items i where i.anchor_id = a.id and i.active), '[]')) order by a.name) from (select * from anchors where status = 'approved' and user_id <> b.owner order by name limit 100) a left join credit_lines c on c.anchor_id = a.id and c.business_id = b.id), '[]'),
  'orders', coalesce((select jsonb_agg(to_jsonb(o) || jsonb_build_object('anchor', a.name) order by o.id desc) from (select * from orders where business_id = b.id order by id desc limit 40) o join anchors a on a.id = o.anchor_id), '[]')); end $$;
create function mati.m_order(p_business bigint, p_item bigint, p_qty numeric, p_pay text, p_hint bigint default null) returns bigint language plpgsql security definer set search_path = mati as $$
declare b businesses := mati_private.my_shop(p_business); i anchor_items; a anchors; t bigint; r bigint; pid bigint; c credit_lines; begin
  if b.status <> 'approved' then raise exception 'business_not_open'; end if;
  select * into i from anchor_items where id = p_item and active; select * into a from anchors where id = i.anchor_id and status = 'approved'; if a.id is null or a.user_id = b.owner then raise exception 'not_found'; end if;
  if p_qty is null or p_qty < i.min_qty then raise exception 'below_min_order'; end if; t := round(i.price * p_qty);
  if p_pay = 'invest' then
    pid := mati.m_buy(b.id, i.item, i.unit, p_qty, t, p_hint, a.name, 'bank', 'MATI-A' || a.id); update purchases set wholesaler_method = 'mati' where id = pid;
    insert into orders (anchor_id, business_id, item, unit, qty, total, pay, status, purchase_id) values (a.id, b.id, i.item, i.unit, p_qty, t, 'invest', 'solo', pid) returning id into r; return r;
  elsif p_pay = 'credit' then select * into c from credit_lines where anchor_id = a.id and business_id = b.id for update;
    if exists (select 1 from orders where business_id = b.id and owed > 0 and due_at < now()) then raise exception 'credit_overdue'; end if;
    if t + mati_private.owed(b.id, a.id) > coalesce(c.max, 0) then raise exception 'over_credit'; end if;
  elsif p_pay <> 'balance' then raise exception 'bad_request'; end if;
  insert into orders (anchor_id, business_id, item, unit, qty, total, pay) values (a.id, b.id, i.item, i.unit, p_qty, t, p_pay) returning id into r;
  if p_pay = 'balance' then perform mati_private.gather_wallet(b.owner, b.union_id, t); perform mati_private.post(b.union_id, 'order', 'order:' || r, jsonb_build_array(jsonb_build_array('wallet', b.owner, -t), jsonb_build_array('payable', null, t))); end if;
  perform mati_private.tell(a.user_id, b.name || ' অর্ডার দিয়েছে: ' || i.item || ', ' || mati_private.tk(t), b.name || ' ordered ' || i.item || ', ' || mati_private.tk(t)); return r; end $$;
create function mati.m_order_answer(p_id bigint, p_ok boolean, p_note text default null) returns void language plpgsql security definer set search_path = mati as $$
declare a anchors := mati_private.my_anchor(); o orders; b businesses; begin select * into o from orders where id = p_id and anchor_id = a.id for update; if o.id is null or o.status <> 'new' then raise exception 'wrong_step'; end if; select * into b from businesses where id = o.business_id;
  if p_ok then update orders set status = 'sent' where id = p_id;
  else if o.pay = 'invest' then raise exception 'wrong_step'; end if; if length(trim(coalesce(p_note, ''))) < 5 then raise exception 'reason_needed'; end if; update orders set status = 'declined', note = p_note where id = p_id;
    if o.pay = 'balance' then perform mati_private.post(b.union_id, 'order_back', 'order:' || p_id, jsonb_build_array(jsonb_build_array('payable', null, -o.total), jsonb_build_array('wallet', b.owner, o.total))); end if; end if;
  perform mati_private.tell(b.owner, a.name || case when p_ok then ' মাল পাঠিয়েছে: ' || o.item else ' অর্ডার নেয়নি: ' || p_note end, a.name || case when p_ok then ' has sent your ' || o.item else ' declined: ' || p_note end); end $$;
create function mati_private.order_done(o orders, b businesses) returns void language plpgsql set search_path = mati as $$ declare a anchors; begin select * into a from anchors where id = o.anchor_id;
  if o.pay <> 'credit' then perform mati_private.post(b.union_id, 'supply', 'order:' || o.id, jsonb_build_array(jsonb_build_array('payable', null, -o.total), jsonb_build_array('wallet', a.user_id, o.total))); end if;
  update orders set status = 'done', done_at = now(), owed = case when o.pay = 'credit' then o.total else 0 end, due_at = case when o.pay = 'credit' then now() + make_interval(days => (select days from credit_lines where anchor_id = o.anchor_id and business_id = o.business_id)) end where id = o.id;
  perform mati_private.tell(a.user_id, b.name || ' মাল বুঝে পেয়েছে। ' || case when o.pay = 'credit' then mati_private.tk(o.total) || ' বাকি রইল।' else mati_private.tk(o.total) || ' আপনার ওয়ালেটে।' end, b.name || ' received the goods. ' || mati_private.tk(o.total) || case when o.pay = 'credit' then ' is on credit.' else ' is in your wallet.' end); end $$;
create function mati.m_order_got(p_id bigint, p_price bigint default null) returns void language plpgsql security definer set search_path = mati as $$
declare o orders; b businesses; i bigint; begin select * into o from orders where id = p_id for update; b := mati_private.my_shop(o.business_id); if o.status <> 'sent' or o.pay = 'invest' then raise exception 'wrong_step'; end if;
  select id into i from items where business_id = b.id and lower(item) = lower(o.item) and unit = o.unit; if i is null then i := mati.m_item(b.id, null, o.item, o.unit, p_price, 0); elsif p_price is not null then update items set price = p_price where id = i; end if;
  perform mati.m_item_move(i, 'in', o.qty, o.total, 'mati'); perform mati_private.order_done(o, b); end $$;
create function mati.m_order_pay(p_id bigint, p_amount bigint) returns void language plpgsql security definer set search_path = mati as $$
declare o orders; b businesses; a anchors; begin select * into o from orders where id = p_id for update; b := mati_private.my_shop(o.business_id); select * into a from anchors where id = o.anchor_id; if p_amount is null or p_amount <= 0 or p_amount > o.owed then raise exception 'bad_amount'; end if;
  perform mati_private.gather_wallet(b.owner, b.union_id, p_amount); perform mati_private.post(b.union_id, 'credit_pay', 'order:' || p_id, jsonb_build_array(jsonb_build_array('wallet', b.owner, -p_amount), jsonb_build_array('wallet', a.user_id, p_amount))); update orders set owed = owed - p_amount where id = p_id;
  perform mati_private.tell(a.user_id, b.name || ' বাকির ' || mati_private.tk(p_amount) || ' শোধ করেছে।', b.name || ' repaid ' || mati_private.tk(p_amount) || '.'); end $$;
create function mati.m_credit(p_business bigint, p_max bigint, p_days int) returns void language plpgsql security definer set search_path = mati as $$ declare a anchors := mati_private.my_anchor(); begin
  if not exists (select 1 from orders where anchor_id = a.id and business_id = p_business) then raise exception 'not_found'; end if; insert into credit_lines values (a.id, p_business, p_max, p_days) on conflict (anchor_id, business_id) do update set max = excluded.max, days = excluded.days;
  perform mati_private.tell((select owner from businesses where id = p_business), a.name || ' আপনাকে ' || mati_private.tk(p_max) || ' পর্যন্ত বাকি দেবে।', a.name || ' gives you credit up to ' || mati_private.tk(p_max) || '.'); end $$;
create function mati.m_anchor() returns jsonb language plpgsql stable security definer set search_path = mati as $$ declare a anchors; begin select * into a from anchors where user_id = mati_private.me(); if a.id is null then return null; end if; return to_jsonb(a) || jsonb_build_object(
  'items', coalesce((select jsonb_agg(to_jsonb(i) order by item) from anchor_items i where anchor_id = a.id), '[]'),
  'orders', coalesce((select jsonb_agg(to_jsonb(o) || jsonb_build_object('shop', b.name, 'place', b.place, 'owner', p.name, 'score', (select score from scores where business_id = b.id order by day desc limit 1)) order by o.id desc) from (select * from orders where anchor_id = a.id and status <> 'solo' order by id desc limit 60) o join businesses b on b.id = o.business_id join profiles p on p.id = b.owner), '[]'),
  'shops', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name, 'bought', q.t, 'n', q.n, 'owed', q.o, 'late', q.l, 'max', coalesce(c.max, 0), 'days', coalesce(c.days, 15), 'score', (select score from scores where business_id = b.id order by day desc limit 1)) order by q.o desc, q.t desc) from (select business_id, sum(total) filter (where status = 'done') t, count(*) n, sum(owed) o, sum(owed) filter (where due_at < now()) l from orders where anchor_id = a.id group by 1) q join businesses b on b.id = q.business_id left join credit_lines c on c.anchor_id = a.id and c.business_id = b.id), '[]'),
  'sold', coalesce((select sum(total) from orders where anchor_id = a.id and status = 'done'), 0), 'owed', coalesce((select sum(owed) from orders where anchor_id = a.id), 0), 'held', coalesce((select sum(total) from orders where anchor_id = a.id and status in ('new','sent') and pay <> 'credit'), 0)); end $$;

-- a purchase from an anchor never leaves MATI: the money waits until the shop confirms the goods
alter function mati.m_buy_review(bigint, boolean, text) set schema mati_private; alter function mati_private.m_buy_review(bigint, boolean, text) rename to buy_review1;
create function mati.m_buy_review(p_id bigint, p_ok boolean, p_note text default null) returns void language plpgsql security definer set search_path = mati as $$ declare o orders; p purchases; begin perform mati_private.buy_review1(p_id, p_ok, p_note);
  select * into o from orders where purchase_id = p_id for update; if o.id is null then return; end if; select * into p from purchases where id = p_id;
  if not p_ok then update orders set status = 'declined', note = p_note where id = o.id; return; end if;
  update payouts set status = 'sent', ref = 'MATI', done_at = now() where purchase_id = p_id and status = 'queued'; update purchases set status = 'sent' where id = p_id; update orders set status = 'new' where id = o.id;
  perform mati_private.post(p.union_id, 'goods_paid', 'purchase:' || p_id, jsonb_build_array(jsonb_build_array('goods', null, p.cost), jsonb_build_array('payable', null, p.cost)));
  perform mati_private.tell((select user_id from anchors where id = o.anchor_id), 'নতুন অর্ডার, টাকা জমা আছে: ' || o.item || ', ' || mati_private.tk(o.total), 'New order, money is held: ' || o.item || ', ' || mati_private.tk(o.total)); end $$;
alter function mati.m_received(bigint) set schema mati_private; alter function mati_private.m_received(bigint) rename to received0;
create function mati.m_received(p_id bigint) returns void language plpgsql security definer set search_path = mati as $$ declare o orders; begin perform mati_private.received0(p_id); select * into o from orders where purchase_id = p_id for update; if o.id is not null then perform mati_private.order_done(o, (select b from businesses b where b.id = o.business_id)); end if; end $$;
-- unpaid credit shows in the score
alter function mati_private.score(bigint) rename to score0;
create function mati_private.score(bid bigint) returns jsonb language plpgsql stable set search_path = mati as $$ declare s jsonb := mati_private.score0(bid); late int; al int; was int; begin select count(*) into late from orders where business_id = bid and owed > 0 and due_at < now(); if late = 0 then return s; end if;
  was := (s->'parts'->>'alerts')::int; al := greatest(0, was - 5 * late); return jsonb_set(jsonb_set(s, '{parts,alerts}', to_jsonb(al)), '{score}', case when s->>'score' is null then 'null'::jsonb else to_jsonb((s->>'score')::int - was + al) end); end $$;

-- ───────────── free transfer inside MATI. Shut until allowed; a shopkeeper cannot use it to get round the solopreneur ─────────────
create function mati.m_transfer(p_to text, p_amount bigint) returns text language plpgsql security definer set search_path = mati as $$
declare u uuid := mati_private.me(); r profiles; m profiles; begin if not mati_private.cfg('transfer_open')::boolean then raise exception 'transfer_closed'; end if; select * into m from profiles where id = u for update; select * into r from profiles where id = mati_private.person(p_to);
  if r.id is null or r.id = u then raise exception 'no_such_user'; end if; if m.kyc <> 'verified' or r.kyc <> 'verified' then raise exception 'kyc_needed'; end if; if r.suspended then raise exception 'not_allowed'; end if;
  if exists (select 1 from businesses where owner = u and status in ('approved','suspended')) then raise exception 'shop_no_transfer'; end if;
  if p_amount is null or p_amount < 1000 then raise exception 'bad_amount'; end if; if p_amount + coalesce((select -sum(amount) from ledger where owner = u and kind = 'send' and amount < 0 and at >= mati_private.today()), 0) > mati_private.num('transfer_day_max') then raise exception 'over_day_limit'; end if;
  perform mati_private.fresh(u); perform mati_private.gather_wallet(u, r.union_id, p_amount); perform mati_private.post(r.union_id, 'send', 'to:' || right(coalesce(r.phone, r.email), 6), jsonb_build_array(jsonb_build_array('wallet', u, -p_amount), jsonb_build_array('wallet', r.id, p_amount)));
  perform mati_private.tell(r.id, m.name || ' আপনাকে ' || mati_private.tk(p_amount) || ' পাঠিয়েছেন।', m.name || ' sent you ' || mati_private.tk(p_amount) || '.'); perform mati_private.tell(u, r.name || '-কে ' || mati_private.tk(p_amount) || ' পাঠানো হয়েছে।', mati_private.tk(p_amount) || ' sent to ' || r.name || '.'); return r.name; end $$;

-- ───────────── chat, files, calls ─────────────
create table chats (id bigint generated by default as identity primary key, a uuid not null references profiles, b uuid not null references profiles, last_at timestamptz not null default now(), blocked_by uuid, check (a < b), unique (a, b));
create index on chats (a, last_at desc); create index on chats (b, last_at desc);
create table messages (id bigint generated by default as identity primary key, chat_id bigint not null references chats, sender uuid not null references profiles, body text not null default '', file jsonb, at timestamptz not null default now(), seen boolean not null default false);
create index on messages (chat_id, id desc); create index on messages (chat_id) where not seen;
create table signals (id bigint generated by default as identity primary key, chat_id bigint not null references chats on delete cascade, dest uuid not null, data jsonb not null, at timestamptz not null default now()); create index on signals (dest, id);
create function mati_private.in_chat(cid bigint, u uuid) returns boolean language sql stable security definer set search_path = mati as $$ select exists (select 1 from chats where id = cid and u in (a, b)) $$;
create function mati_private.other(cid bigint) returns uuid language plpgsql stable set search_path = mati as $$ declare u uuid := mati_private.me(); c chats; begin select * into c from chats where id = cid and u in (a, b); if c.id is null then raise exception 'not_found'; end if; if c.blocked_by is not null then raise exception 'chat_blocked'; end if; return case when c.a = u then c.b else c.a end; end $$;
-- p_to: 'shop:<id>', 'solo', 'anchor:<id>', or an exact mobile number / e-mail
create function mati.m_chat_open(p_to text) returns bigint language plpgsql security definer set search_path = mati as $$ declare u uuid := mati_private.me(); t uuid; r bigint; begin
  t := case when p_to like 'shop:%' then (select owner from businesses where id = substr(p_to, 6)::bigint) when p_to like 'anchor:%' then (select user_id from anchors where id = substr(p_to, 8)::bigint) when p_to = 'solo' then mati_private.solo_of((select union_id from profiles where id = u)) else mati_private.person(p_to) end;
  if t is null or t = u then raise exception 'no_such_user'; end if;
  select id into r from chats where a = least(u, t) and b = greatest(u, t); if r is not null then return r; end if;
  if (select count(*) from chats where u in (a, b) and last_at > now() - interval '1 day' and not exists (select 1 from messages m where m.chat_id = chats.id and m.sender <> u)) >= 20 then raise exception 'too_many_pending'; end if;
  insert into chats (a, b) values (least(u, t), greatest(u, t)) on conflict (a, b) do update set last_at = chats.last_at returning id into r; return r; end $$;
create function mati.m_chats() returns jsonb language plpgsql stable security definer set search_path = mati as $$ declare u uuid := mati_private.me(); begin return coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'name', p.name, 'role', (select role from roles where user_id = p.id limit 1), 'shop', (select name from businesses where owner = p.id and status = 'approved' order by id limit 1), 'at', c.last_at, 'blocked', c.blocked_by is not null,
   'last', (select case when m.file is not null then '📎 ' || (m.file->>'name') else m.body end from messages m where m.chat_id = c.id order by id desc limit 1), 'new', (select count(*) from messages m where m.chat_id = c.id and not m.seen and m.sender <> u)) order by c.last_at desc) from (select * from chats where u in (a, b) order by last_at desc limit 50) c join profiles p on p.id = case when c.a = u then c.b else c.a end), '[]'); end $$;
create function mati.m_chat(p_id bigint, p_before bigint default null) returns jsonb language plpgsql security definer set search_path = mati as $$ declare u uuid := mati_private.me(); c chats; begin select * into c from chats where id = p_id and u in (a, b); if c.id is null then raise exception 'not_found'; end if;
  update messages set seen = true where chat_id = p_id and sender <> u and not seen; return jsonb_build_object('id', p_id, 'name', (select name from profiles where id = case when c.a = u then c.b else c.a end), 'blocked', c.blocked_by is not null, 'mine_block', c.blocked_by = u,
   'messages', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'me', sender = u, 'body', body, 'file', file, 'at', at, 'seen', seen) order by id) from (select * from messages where chat_id = p_id and (p_before is null or id < p_before) order by id desc limit 50) m), '[]')); end $$;
create function mati.m_chat_send(p_id bigint, p_body text, p_file jsonb default null) returns void language plpgsql security definer set search_path = mati as $$ declare t uuid := mati_private.other(p_id); begin
  if length(trim(coalesce(p_body, ''))) = 0 and p_file is null then raise exception 'write_more'; end if; if p_file is not null and (p_file->>'path') not like p_id || '/%' then raise exception 'bad_request'; end if;
  if (select count(*) from messages where chat_id = p_id and sender = auth.uid() and at > now() - interval '1 minute') >= 40 then raise exception 'wait_a_minute'; end if;
  insert into messages (chat_id, sender, body, file) values (p_id, auth.uid(), left(coalesce(p_body, ''), 4000), case when p_file is not null then jsonb_build_object('path', p_file->>'path', 'name', left(p_file->>'name', 120), 'type', left(p_file->>'type', 80), 'size', (p_file->>'size')::bigint) end); update chats set last_at = now() where id = p_id; perform mati_private.ping('mati:user:' || t); end $$;
create function mati.m_chat_block(p_id bigint, p_on boolean) returns void language plpgsql security definer set search_path = mati as $$ declare u uuid := mati_private.me(); begin update chats set blocked_by = case when p_on then u end where id = p_id and u in (a, b) and (blocked_by is null or blocked_by = u); if not found then raise exception 'not_allowed'; end if; end $$;
create function mati.m_signal(p_id bigint, p_data jsonb) returns void language plpgsql security definer set search_path = mati as $$ declare t uuid := mati_private.other(p_id); begin if length(p_data::text) > 30000 then raise exception 'bad_request'; end if;
  insert into signals (chat_id, dest, data) values (p_id, t, p_data || jsonb_build_object('name', (select name from profiles where id = auth.uid()))); perform mati_private.ping('mati:user:' || t); end $$;
create function mati.m_signals() returns jsonb language plpgsql security definer set search_path = mati as $$ declare u uuid := mati_private.me(); r jsonb; begin with d as (delete from signals where dest = u returning *) select coalesce(jsonb_agg(jsonb_build_object('chat', chat_id, 'data', data) order by id) filter (where at > now() - interval '60 seconds'), '[]') into r from d; return r; end $$;

-- ───────────── photos for identity checks ─────────────
alter table profiles add column kyc_files jsonb;
create function mati.m_kyc_files(p_files jsonb) returns void language plpgsql security definer set search_path = mati as $$ declare u uuid := mati_private.me(); k text; begin foreach k in array array['selfie','selfie2','front','back'] loop if coalesce(p_files->>k, '') not like u || '/%' then raise exception 'photos_needed'; end if; end loop;
  update profiles set kyc_files = jsonb_build_object('selfie', p_files->>'selfie', 'selfie2', p_files->>'selfie2', 'front', p_files->>'front', 'back', p_files->>'back', 'pose', left(p_files->>'pose', 40), 'at', now()) where id = u and kyc <> 'verified'; end $$;
create function mati_private.sees_kyc(uid text) returns boolean language sql stable security definer set search_path = mati as $$ select uid = auth.uid()::text or mati_private.has(auth.uid(), 'superadmin') or exists (select 1 from profiles p where p.id::text = uid and p.kyc = 'pending' and mati_private.has(auth.uid(), 'solopreneur', p.union_id)) $$;
alter function mati.m_kyc(uuid, boolean, text) set schema mati_private; alter function mati_private.m_kyc(uuid, boolean, text) rename to kyc0;
create function mati.m_kyc(p_user uuid, p_ok boolean, p_note text default null) returns void language plpgsql security definer set search_path = mati as $$ begin perform mati_private.kyc0(p_user, p_ok, p_note); if p_ok and mati_private.cfg('kyc_photos')::boolean and not exists (select 1 from profiles where id = p_user and kyc_files is not null) then raise exception 'photos_needed'; end if; end $$;
create function mati.m_kyc_view(p_user uuid) returns jsonb language plpgsql stable security definer set search_path = mati as $$ begin perform mati_private.me(); if not mati_private.sees_kyc(p_user::text) then raise exception 'not_allowed'; end if; return (select kyc_files from profiles where id = p_user); end $$;

-- ───────────── fingerprint / face keys (passkeys). The print itself never leaves the phone; we keep only a public key ─────────────
create table passkeys (id text primary key, user_id uuid not null references profiles, spki text not null, counter bigint not null default 0, device text, created_at timestamptz not null default now()); create index on passkeys (user_id);
create table mati_private.challenges (user_id uuid primary key, value text not null, at timestamptz not null default now()); create table mati_private.touched (user_id uuid primary key, at timestamptz not null);
create function mati.s_challenge(p_user uuid, p_value text) returns jsonb language plpgsql security definer set search_path = mati as $$ begin insert into mati_private.challenges values (p_user, p_value, now()) on conflict (user_id) do update set value = excluded.value, at = now(); return coalesce((select jsonb_agg(id) from passkeys where user_id = p_user), '[]'); end $$;
create function mati.s_take_challenge(p_user uuid) returns text language sql security definer set search_path = mati as $$ delete from mati_private.challenges where user_id = p_user returning case when at > now() - interval '3 minutes' then value end $$;
create function mati.s_passkey_add(p_user uuid, p_id text, p_spki text, p_device text) returns void language sql security definer set search_path = mati as $$ insert into passkeys (id, user_id, spki, device) values (p_id, p_user, p_spki, left(p_device, 60)); insert into mati_private.touched values (p_user, now()) on conflict (user_id) do update set at = now() $$;
create function mati.s_passkey(p_user uuid, p_id text) returns jsonb language sql stable security definer set search_path = mati as $$ select jsonb_build_object('spki', spki, 'counter', counter) from passkeys where id = p_id and user_id = p_user $$;
create function mati.s_passkey_ok(p_user uuid, p_id text, p_counter bigint) returns void language sql security definer set search_path = mati as $$ update passkeys set counter = p_counter where id = p_id; insert into mati_private.touched values (p_user, now()) on conflict (user_id) do update set at = now() $$;
create function mati.s_passkey_gate(p_user uuid) returns void language plpgsql stable security definer set search_path = mati as $$ begin perform mati_private.fresh(p_user); if (select count(*) from passkeys where user_id = p_user) >= 5 then raise exception 'too_many_pending'; end if; end $$;
create function mati_private.fresh(u uuid) returns void language plpgsql stable set search_path = mati as $$ begin if exists (select 1 from passkeys where user_id = u) and not exists (select 1 from mati_private.touched where user_id = u and at > now() - interval '3 minutes') then raise exception 'touch_needed'; end if; end $$;
alter function mati.m_payout(bigint) set schema mati_private; alter function mati_private.m_payout(bigint) rename to payout1;
create function mati.m_payout(p_amount bigint) returns bigint language plpgsql security definer set search_path = mati as $$ begin perform mati_private.fresh(mati_private.me()); return mati_private.payout1(p_amount); end $$;
create function mati_private.me_touch() returns void language sql as $$ select mati_private.fresh(mati_private.me()) $$;
alter function mati.m_invest_review(bigint, boolean, text) set schema mati_private; alter function mati_private.m_invest_review(bigint, boolean, text) rename to invest_review0;
create function mati.m_invest_review(p_id bigint, p_ok boolean, p_note text default null) returns void language plpgsql security definer set search_path = mati as $$ begin if p_ok then perform mati_private.me_touch(); end if; perform mati_private.invest_review0(p_id, p_ok, p_note); end $$;

alter function mati.m_me() set schema mati_private; alter function mati_private.m_me() rename to me1;
create function mati.m_me() returns jsonb language plpgsql security definer set search_path = mati as $$ declare j jsonb := mati_private.me1(); u uuid := auth.uid(); begin return j || jsonb_build_object('passkeys', (select count(*) from passkeys where user_id = u), 'kyc_photos', (select kyc_files is not null from profiles where id = u), 'anchor', (select status from anchors where user_id = u), 'unread', (select count(*) from messages m join chats c on c.id = m.chat_id where u in (c.a, c.b) and m.sender <> u and not m.seen)); end $$;
alter function mati.m_admin() set schema mati_private; alter function mati_private.m_admin() rename to admin1;
create function mati.m_admin() returns jsonb language plpgsql stable security definer set search_path = mati as $$ declare j jsonb := mati_private.admin1(); begin return j || jsonb_build_object('anchors', coalesce((select jsonb_agg(jsonb_build_object('id', a.id, 'name', a.name, 'about', a.about, 'area', a.area, 'phone', a.phone, 'status', a.status, 'owner', p.name) order by a.status desc, a.id) from anchors a join profiles p on p.id = a.user_id), '[]')); end $$;

-- private file storage (only where Supabase Storage exists)
do $$ begin
  insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values ('mati-files', 'mati-files', false, 10485760, array['image/jpeg','image/png','image/webp','application/pdf','audio/mpeg','audio/mp4','audio/ogg','audio/webm','video/mp4','text/plain','text/csv','application/msword','application/vnd.openxmlformats-officedocument.wordprocessingml.document','application/vnd.ms-excel','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet']), ('mati-kyc', 'mati-kyc', false, 5242880, array['image/jpeg']) on conflict (id) do nothing;
  execute $p$ create policy mati_files_put on storage.objects for insert to authenticated with check (bucket_id = 'mati-files' and (storage.foldername(name))[1] ~ '^[0-9]+$' and mati_private.in_chat((storage.foldername(name))[1]::bigint, auth.uid())) $p$;
  execute $p$ create policy mati_files_get on storage.objects for select to authenticated using (bucket_id = 'mati-files' and (storage.foldername(name))[1] ~ '^[0-9]+$' and mati_private.in_chat((storage.foldername(name))[1]::bigint, auth.uid())) $p$;
  execute $p$ create policy mati_kyc_put on storage.objects for insert to authenticated with check (bucket_id = 'mati-kyc' and (storage.foldername(name))[1] = auth.uid()::text) $p$;
  execute $p$ create policy mati_kyc_get on storage.objects for select to authenticated using (bucket_id = 'mati-kyc' and mati_private.sees_kyc((storage.foldername(name))[1])) $p$;
exception when others then raise notice 'storage is not available here'; end $$;

do $$ declare t text; begin foreach t in array array['anchors','anchor_items','credit_lines','orders','chats','messages','signals','passkeys'] loop execute format('alter table mati.%I enable row level security', t); execute format('revoke all on mati.%I from anon, authenticated', t); end loop; end $$;
do $$ declare f record; begin
  for f in select p.oid::regprocedure sig, s.nspname s, p.proname n from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'mati_private' or (s.nspname = 'mati' and (p.proname like 'm\_%' or p.proname like 's\_%')) loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig); continue when f.s = 'mati_private';
    if f.n like 's\_%' or f.n = 'm_daily' then execute format('grant execute on function %s to service_role', f.sig); else execute format('grant execute on function %s to authenticated', f.sig); end if;
    if f.n in ('m_public','m_bill_view','m_bill_trx','m_feed','m_unions','m_districts','m_counter','m_counter_pay') then execute format('grant execute on function %s to anon', f.sig); end if;
  end loop; end $$;
grant execute on function mati.m_feed(int, text, text, bigint) to service_role;
-- storage policies run as the signed-in person, so they may call these two (and nothing else in "private")
grant usage on schema mati_private to authenticated; grant execute on function mati_private.in_chat(bigint, uuid), mati_private.sees_kyc(text) to authenticated;
