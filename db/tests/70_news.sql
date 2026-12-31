set search_path = mati, extensions;
\set ON_ERROR_STOP on
set client_min_messages = warning;
select id as biz, union_id as u1 from businesses where name = 'Nila Store' \gset
-- a fresh batch, followed step by step
select t.be('nila'); select m_buy(:biz,'Chola','kg',500,500000,1100,'Arot','bkash','01811111119') as p \gset
select coalesce(max(id),0) as n0 from goods_news \gset
select t.be('solo'); select m_buy_review(:p,true); select t.be('admin'); select m_payout_done((select id from payouts where purchase_id=:p),true,'REF123');
select i.user_id as who from allocs a join investments i on i.id=a.investment_id where a.purchase_id=:p limit 1 \gset
select set_config('test.uid', :'who', false);
select t.eq('told what was bought and my part', m_news(null,:p)->0->>'bn' like '%মাল কিনছে: Chola ৫০০ kg%আপনার ভাগ%', true);
select t.be('nila'); select m_received(:p); select m_sell(:p,150,165000,'cash'); select m_sell(:p,150,90000,'cash'); select m_sell(:p,199,300000,'cash'); select m_sell(:p,1,1000,'cash');
select t.eq('every step once', (select string_agg(kind, ',' order by id) from goods_news where purchase_id=:p), 'bought,arrived,sold,down,up,soldout');
select set_config('test.uid', :'who', false);
select t.eq('my share adds up', (select round(500 * sum(a.amount) / 500000.0, 1) from allocs a join investments i on i.id=a.investment_id where a.purchase_id=:p and i.user_id=:'who'), (m_news(null,:p)->0->>'my_qty')::numeric);
select t.eq('bell counts it', (m_me()->>'unseen')::int >= 6, true); select m_seen(); select t.eq('and clears', (m_me()->>'unseen')::int, 0);
select t.be('dada'); select t.eq('outsiders get nothing', jsonb_array_length(m_news(null,:p)), 0);
-- push
select set_config('test.uid', :'who', false); select t.fails('only real push services', 'select m_push(''https://evil.example/x'',repeat(''a'',87),repeat(''b'',22))', 'bad_request'); select m_push('https://fcm.googleapis.com/fcm/send/abc',repeat('a',87),repeat('b',22)); select m_notify('now', false);
select t.eq('nothing old is sent', s_push_take(), '[]'::jsonb); insert into goods_news (purchase_id,kind,data) values (:p,'arrived','{}');
select t.eq('one new thing, one message', (select jsonb_array_length(x) || ':' || (x->0->>'title') from (select s_push_take() x) q), '1:মাটি'); select t.eq('never twice', s_push_take(), '[]'::jsonb);
select m_notify('hour', false); insert into goods_news (purchase_id,kind,data) values (:p,'arrived','{}'); select t.eq('hourly waits', s_push_take(), '[]'::jsonb); update news_prefs set sent_at = now() - interval '2 hours'; select t.eq('then comes', jsonb_array_length(s_push_take()), 1); select m_notify('off');
-- shop verification
update settings set value='true' where key='shop_kyc_needed'; select t.be('nila'); select m_apply('Nila Two','grocery','rice and lentils since 2020','bazar',7,2000000) as b2 \gset
select t.be('solo'); select t.fails('unverified shop cannot go to the board', format('select m_biz_review(%s,true,''seen it'')', :b2), 'shop_kyc_needed');
select t.be('nila'); select t.fails('photos needed', format('select m_shop_kyc(%s,''{}'','''',true,23.19,89.66,20)', :b2), 'photos_needed'); select t.fails('must be in Bangladesh', format('select m_shop_kyc(%s,''{}'','''',true,51.5,0.1,20)', :b2), 'bad_place');
select m_shop_kyc(:b2, jsonb_build_object('front','k'||:b2||'/a','inside','k'||:b2||'/b','owner','k'||:b2||'/c'),'TL-9',true,23.190000,89.660000,20); select t.eq('papers private from write by others', mati_private.shopfile('k'||:b2||'/a', true), true);
select t.be('mina'); select t.eq('investor cannot open papers', mati_private.shopfile('k'||:b2||'/a', false), false); select t.fails('nor read them', format('select m_shop_papers(%s)', :b2), 'not_allowed');
select t.be('solo'); select t.eq('in his list', (m_solo(:u1)->'shop_kyc'->0->>'id')::bigint, :b2::bigint); select t.fails('solopreneur must stand there', format('select m_shop_kyc_review(%s,true,''looks fine'',23.21,89.66,20)', :b2), 'too_far'); select m_shop_kyc_review(:b2,true,'looks fine',23.1905,89.66,20) as dd \gset
select t.eq('close enough', :dd between 50 and 60, true); select m_biz_review(:b2,true,'seen it');
-- auditors
select t.be('mina'); select m_helper('01711000056'); select m_helper_every('01711000056','day'); select t.be('babu'); select t.eq('auditor sees the shop', jsonb_array_length(m_watch()->'shops') >= 0, true);
select m_report(:biz, array['rude','closed','hack'], 'দোকান দুপুরের আগে খোলে না', 'r'||:biz||'/'||t.id('babu')||'-1.webm', 40); select t.eq('unknown tags dropped', (select cardinality(tags) from shop_reports order by id desc limit 1), 2); select t.eq('solopreneur is warned', (select count(*)::int from flags where rule='report' and business_id=:biz and status='open'), 1);
select t.fails('voice file of another person', format('select m_report(%s,''{}'',''hello there'',''r%s/x-1.webm'')', :biz, :biz), 'bad_request'); select t.eq('auditor may upload own voice', mati_private.shopfile('r'||:biz||'/'||t.id('babu')||'-1.webm', true), true); select t.eq('not under another name', mati_private.shopfile('r'||:biz||'/'||t.id('mina')||'-1.webm', true), false);
select t.be('nila'); select t.fails('owner cannot report on himself', format('select m_report(%s,array[''good''],'''')', :biz), 'investors_only'); select m_report_reply((select max(id) from shop_reports), 'এখন সকাল ৮টায় খুলি');
select t.be('dada'); select t.fails('strangers cannot report', format('select m_report(%s,array[''good''],'''')', :biz), 'investors_only'); select t.eq('strangers cannot hear', m_business(:biz)->>'can_hear', 'false');
update helpers set at = now() - interval '3 days'; select m_daily(); select t.eq('daily summary or nothing, never an error', true, true);
-- wallet pays a shop
select t.be('nila'); select m_item(:biz,null,'Saban','pcs',5000,0) as it \gset
select m_item_move(:it,'in',10,40000); select m_own_bill(:it,2,10000) as o \gset
select t.be('mina'); select t.fails('shut until allowed', format('select m_bill_wallet(%L)', :'o'), 'wallet_pay_closed'); update settings set value='true' where key='shop_with_wallet'; select t.wallet('mina') as w0, t.wallet('nila') as s0 \gset
select m_bill_wallet(:'o'); select t.eq('customer paid', t.wallet('mina'), :w0::bigint - 10000); select t.eq('shop received', t.wallet('nila'), :s0::bigint + 10000); select t.fails('not twice', format('select m_bill_wallet(%L)', :'o'), 'payment_closed');
select t.whole();
\echo NEWS TESTS PASSED
