set search_path = mati, extensions;
\set ON_ERROR_STOP on
set client_min_messages = warning;
select union_id as u1 from roles where role = 'solopreneur' limit 1 \gset
select id as biz from businesses where name = 'Nila Store' \gset
select t.join('anc','01711000099'), t.join('tuli','01711000098'); update profiles set union_id=:u1 where id in (t.id('anc'), t.id('tuli'));
-- photos before approval
select t.be('tuli'); select m_nid('5555555555','1991-01-01'); select t.be('solo'); select t.fails('no approval without photos', format('select m_kyc(%L,true)', t.id('tuli')), 'photos_needed');
select t.be('tuli'); select t.fails('photos of someone else', format('select m_kyc_files(jsonb_build_object(''selfie'',''%s/a'',''selfie2'',''x'',''front'',''x'',''back'',''x''))', t.id('anc')), 'photos_needed');
select m_kyc_files(jsonb_build_object('selfie',auth.uid()||'/a.jpg','selfie2',auth.uid()||'/b.jpg','front',auth.uid()||'/c.jpg','back',auth.uid()||'/d.jpg')); select t.be('karim'); select t.fails('photos are private', format('select m_kyc_view(%L)', t.id('tuli')), 'not_allowed'); select t.be('solo'); select t.eq('solopreneur sees photos', m_kyc_view(t.id('tuli')) is not null, true); select m_kyc(t.id('tuli'),true);
update profiles set kyc='verified', risk_ok_at=now(), payout_method='bank', payout_number='999' where id=t.id('anc');
-- own goods paid inside MATI
select id as soap from items where item='Soap' \gset
select t.be('nila'); select t.wallet('nila') as w0 \gset
select m_own_bill(:soap,2,10000) as o1 \gset
select (m_bill_view(:'o1')->>'item'); select s_order_paid(:'o1',10000,'EPSX'); select t.eq('own sale lands in the MATI wallet', t.wallet('nila'), (:w0+10000)::bigint); select t.eq('stock went down', (select qty from items where id=:soap), 12::numeric);
set role anon; select mati.m_counter_pay(:biz,25000) as o2 \gset
reset role; select s_order_paid(:'o2',25000,'EPSY'); select t.eq('counter QR', t.wallet('nila'), (:w0+35000)::bigint);
select t.eq('counter money counts as sales', (select total from mati_private.moves(:biz, now() - interval '1 hour') where item = 'কাউন্টার QR'), 25000::bigint);
select t.eq('receipt', (m_receipt(m_history()->'lines'->0->>'no')->>'amount')::bigint, 25000::bigint); select t.eq('cash memo', m_receipt((select 'M'||max(id) from item_moves where dir='out' and item_id=:soap))->>'shop', 'Nila Store');
select m_history()->'lines'->0->>'no' as rno \gset
select t.be('karim'); select t.fails('someone else''s receipt', format('select m_receipt(%L)', :'rno'), 'not_found'); select t.whole();
-- anchor
select t.be('anc'); select m_anchor_apply('Boro Arot','rice','Khulna','01711000099'); select t.fails('not before approval','select m_anchor_item(null,''Dal'',''kg'',10000,1)','not_allowed'); select t.be('admin'); select m_anchor_set((select id from anchors),'approved'); select t.be('anc'); select m_anchor_item(null,'Dal','kg',10000,5);
select id as dal from anchor_items \gset
select t.be('nila'); select t.fails('minimum order', format('select m_order(%s,%s,1,''balance'')', :biz,:dal),'below_min_order'); select t.fails('no credit yet', format('select m_order(%s,%s,10,''credit'')', :biz,:dal),'over_credit');
select t.wallet('nila') as w1 \gset
select m_order(:biz,:dal,10,'balance') as r1 \gset
select t.eq('money is held', t.wallet('nila'), (:w1-100000)::bigint); select t.be('anc'); select t.eq('supplier not paid yet', t.wallet('anc'), 0::bigint); select m_order_answer(:r1,true); select t.be('nila'); select m_order_got(:r1,12000);
select t.eq('supplier paid on delivery', t.wallet('anc'), 100000::bigint); select t.eq('goods in stock', (select qty from items where item='Dal'), 10::numeric); select t.whole();
select t.be('anc'); select m_credit(:biz,150000,15); select t.be('nila'); select m_order(:biz,:dal,10,'credit') as r2 \gset
select t.fails('over the credit limit', format('select m_order(%s,%s,10,''credit'')', :biz,:dal),'over_credit'); select t.be('anc'); select m_order_answer(:r2,true); select t.be('nila'); select m_order_got(:r2); select t.eq('owed', (select owed from orders where id=:r2), 100000::bigint);
select (mati_private.score(:biz)->>'score')::int as s0 \gset
update orders set due_at = now() - interval '1 day' where id=:r2; select t.eq('late credit lowers the score', (mati_private.score(:biz)->>'score')::int, :s0 - 5); select t.fails('no new credit while late', format('select m_order(%s,%s,5,''credit'')', :biz,:dal),'credit_overdue');
select m_order_pay(:r2,100000); select t.eq('repaid', t.wallet('anc'), 200000::bigint); select t.whole();
select m_order(:biz,:dal,20,'invest',12000) as r3 \gset
select purchase_id as p3 from orders where id=:r3 \gset
select t.be('solo'); select m_buy_review(:p3,true); select t.eq('held for the anchor', (select status from purchases where id=:p3),'sent'); select t.whole(); select t.be('anc'); select m_order_answer(:r3,true); select t.be('nila'); select m_received(:p3); select t.eq('investors'' money reached the anchor inside MATI', t.wallet('anc'), 400000::bigint); select t.whole();
-- transfer
select t.be('karim'); select t.fails('transfer shut','select m_transfer(''01711000098'',50000)','transfer_closed'); select t.be('admin'); select m_set('transfer_open','true'); select t.be('karim'); select t.wallet('karim') as k0 \gset
select m_transfer('01711000098',50000); select t.eq('free transfer', t.wallet('tuli'), 50000::bigint); select t.eq('no fee', t.wallet('karim'), (:k0-50000)::bigint); select t.fails('day limit','select m_transfer(''01711000098'',2460000)','over_day_limit'); select t.be('nila'); select t.fails('shops cannot send money out','select m_transfer(''01711000098'',1000)','shop_no_transfer'); select t.whole();
-- chat and calls
select t.be('karim'); select m_chat_open('shop:'||:biz) as c \gset
select m_chat_send(:c,'সালাম, মাল এসেছে?'); select t.be('nila'); select t.eq('unread', (m_me()->>'unread')::int, 1); select t.eq('message arrives', m_chat(:c)->'messages'->0->>'body', 'সালাম, মাল এসেছে?'); select t.eq('read', (m_me()->>'unread')::int, 0);
select t.be('rahima'); select t.fails('others cannot read', format('select m_chat(%s)', :c),'not_found'); select t.fails('others cannot call', format('select m_signal(%s,''{}'')', :c),'not_found');
select t.be('nila'); select t.fails('file from another chat', format('select m_chat_send(%s,'''',''{"path":"999/x","name":"x"}'')', :c),'bad_request'); select m_signal(:c,'{"t":"offer"}'); select t.be('karim'); select t.eq('ring', m_signals()->0->'data'->>'t', 'offer'); select t.eq('taken once', jsonb_array_length(m_signals()), 0); select m_chat_block(:c,true); select t.be('nila'); select t.fails('blocked', format('select m_chat_send(%s,''hi'')', :c),'chat_blocked');
-- fingerprint
select s_passkey_add(t.id('karim'),'cred1','spki','phone'); update mati_private.touched set at = now() - interval '10 minutes'; select t.be('karim'); select t.fails('cash-out needs a fresh touch','select m_payout(5000)','touch_needed'); select s_passkey_ok(t.id('karim'),'cred1',1); select m_payout(5000) > 0;
set role authenticated; do $$ begin begin perform mati_private.fund(1); raise exception 'FAIL'; exception when insufficient_privilege then raise warning 'ok   inner functions stay closed'; end; end $$; reset role; select t.whole();
\echo NETWORK TESTS PASSED
