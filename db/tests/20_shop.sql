set search_path = mati, extensions;
-- runs after 10_money.sql in the same database (helpers live in schema t)
\set ON_ERROR_STOP on
set client_min_messages = warning;
update ledger set amount = amount - 1 where seq = 5 and union_id = (select union_id from ledger where seq = 5 order by union_id limit 1); alter table ledger enable trigger ledger_frozen;
select union_id as u1 from roles where role = 'solopreneur' limit 1 \gset
select t.join('nila','01711000077'); update profiles set kyc = 'verified', risk_ok_at = now(), union_id = :u1, payout_method='bkash', payout_number=phone where phone = '01711000077';
insert into businesses (owner, union_id, name, category, want, status, cycle_days) values (t.id('nila'), :u1, 'Nila Store', 'grocery', 100000000, 'approved', 4) returning id as biz \gset
select t.be('karim'); select m_invest('business', 2000000, :u1, :biz, null, true) as inv \gset
select t.ok(:inv);
update investments set cooling_until = now() - interval '1 second' where id = :inv;
-- own goods: average cost, profit, limits
select t.be('nila'); select m_item(:biz, null, 'Soap', 'piece', 5000, 10) as soap \gset
select t.fails('same item twice', format('select m_item(%s,null,''soap'',''piece'',1,1)', :biz), 'item_exists');
select m_item_move(:soap,'in',10,40000); select m_item_move(:soap,'in',10,50000); select m_item_move(:soap,'out',5,25000,'bkash');
select t.eq('average cost', (select value from items where id = :soap), 67500::bigint);
select t.fails('own oversell', format('select m_item_move(%s,''out'',16,100)', :soap), 'more_than_stock'); select m_item_move(:soap,'lost',1,0);
select t.eq('own profit today', (m_shop_live(:biz)->'today'->>'mine')::bigint, (25000 - 22500 - 4500)::bigint);
select t.be('karim'); select t.fails('not my shop', format('select m_shop_live(%s)', :biz), 'not_found'); select t.fails('not my item', format('select m_item_move(%s,''out'',1,100)', :soap), 'not_found');
-- a batch sold by customer bills
create function t.batch(b bigint, c bigint) returns bigint language plpgsql as $$ declare p bigint; begin perform t.be('nila'); p := m_buy(b,'Rice','kg',100,c,null,'Arot','bkash','01811111119'); perform t.be('solo'); perform m_buy_review(p,true);
  perform t.be('admin'); perform m_payout_done((select id from payouts where purchase_id=p),true,'BK99999'); perform t.be('nila'); perform m_received(p); return p; end $$;
select t.batch(:biz, 1000000) as p1 \gset
select m_bill(:p1, 60, 660000) as o1 \gset
select m_bill(:p1, 40, 440000) as o2 \gset
select t.fails('bills reserve the goods', format('select m_bill(%s,1,10000)', :p1), 'more_than_stock');
set role anon; select t_ok from (select (mati.m_bill_view(:'o1')->>'amount') = '660000' as t_ok) q; reset role;
select t.eq('bill paid by EPS', s_order_paid(:'o1', 660000, 'EPS9'), 'paid');
select m_bill_cancel(:'o2'); select t.eq('cancel frees the goods', (select sold_qty from purchases where id = :p1), 60::numeric);
select t.wallet('nila') as w0 \gset
select t.eq('late money is not lost', s_order_paid(:'o2', 440000, 'EPS10'), 'paid'); select t.eq('late money in wallet', t.wallet('nila'), (:w0 + 440000)::bigint); select s_order_paid(:'o2', 440000, 'EPS10'); select t.eq('credited once', t.wallet('nila'), (:w0 + 440000)::bigint);
select m_bill(:p1, 40, 440000) as o3 \gset
select s_receipt('bkash','CUST0001',440000,'01999999991'); select t.eq('customer pays by TrxID', m_bill_trx(:'o3','bkash','01999999991','cust0001'), 'paid');
select t.eq('batch settled', (select status from purchases where id = :p1), 'settled'); select t.whole();
-- what the investor sees
select t.be('karim'); select t.eq('my profit in this shop', (select (x->>'my_profit')::bigint from jsonb_array_elements(m_my_shops()->'shops') x where (x->>'id')::bigint = :biz), 30000::bigint);
select t.eq('sold today', (select (x->>'today_sales')::bigint from jsonb_array_elements(m_my_shops()->'shops') x where (x->>'id')::bigint = :biz), 1100000::bigint);
select t.eq('profit today', (m_my_shops()->>'today')::bigint > 0, true);
select t.eq('no score before 3 batches', m_business(:biz)->'score_now'->>'score', null);
select m_rate(:biz, 5, 'honest'); select t.be('rahima'); select t.fails('only investors rate', format('select m_rate(%s,1,''x'')', :biz), 'investors_only');
select t.be('nila'); select t.fails('no self rating', format('select m_rate(%s,5,''x'')', :biz), 'investors_only'); select m_rate_reply((select id from feedback where business_id = :biz), 'thank you');
-- score
do $$ declare b bigint := (select id from businesses where name = 'Nila Store'); p bigint; o text; begin for k in 1..2 loop p := t.batch(b, 1000000); o := m_bill(p, 100, 1080000 + k * 10000); perform s_order_paid(o, 1080000 + k * 10000, 'E' || k); end loop; end $$;
select t.eq('score after 3 batches', (m_shop_live(:biz)->'score'->>'score')::int, 25 + 20 + 5 + 15 + 3 + 10 + 5);
select t.eq('score is on the shop card', (select (x->>'score')::int from jsonb_array_elements(m_market(:u1)) x where (x->>'id')::bigint = :biz), 83);
-- same goods in both piles -> a question for the solopreneur
select t.batch(:biz, 500000) as p4 \gset
select m_item(:biz, null, 'rice', 'kg', 1200, 0) as r \gset
select m_item_move(:r,'in',5,5000); select t.eq('same goods flagged', (select count(*)::int from flags where rule = 'same_item' and business_id = :biz), 1);
-- old unpaid bills expire
select m_bill(:p4, 10, 60000) as o5 \gset
update payments set created_at = now() - interval '2 days' where order_id = :'o5'; select m_daily(); select t.eq('bill expired', (select sold_qty from purchases where id = :p4), 0::numeric); select t.whole();
set role anon; do $$ begin begin perform mati.m_shop_live(1); raise exception 'FAIL'; exception when insufficient_privilege then raise warning 'ok   visitors see bills only'; end; end $$; reset role;
\echo SHOP TESTS PASSED
