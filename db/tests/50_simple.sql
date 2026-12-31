set search_path = mati, extensions;
\set ON_ERROR_STOP on
set client_min_messages = warning;
update settings set value = 'true' where key in ('home_union_only','cash_ok'); update settings set value = '"all"' where key = 'payout_check'; delete from passkeys; delete from flags where rule = 'mostly_cash';
select union_id as u1 from roles where role = 'solopreneur' limit 1 \gset
select id as biz from businesses where name = 'Nila Store' \gset
-- home union only, and the union cannot be swapped after identity is checked
select t.be('karim'); select t.fails('money from another union', format('select m_invest(''pool'',100000,%s)', :u1), 'own_union_only'); select t.fails('union is locked', format('select m_profile(''Karim'',%s,null,''bn'',''bkash'',''01711000004'')', :u1), 'union_locked');
select t.join('mina','01711000055'), t.join('babu','01711000056'), t.join('dada','01711000057'); update profiles set kyc='verified', risk_ok_at=now(), union_id=:u1, payout_method='bkash', payout_number=phone where phone in ('01711000055','01711000056','01711000057');
select s_receipt('bkash','MINA0001',5000000,'01711000055'); select t.be('mina'); select m_pay('deposit',5000000,'bkash','01711000055','MINA0001'); select m_invest('business',2000000,:u1,:biz,null,true) as i1 \gset
select t.be('solo'); select m_invest_review(:i1,true); update investments set cooling_until = now() - interval '1 second' where id = :i1;
-- one challan, three goods
select t.be('nila'); select t.fails('photo of another shop', format('select m_chalan(%s,''{"wholesaler":"Arot","method":"bkash","number":"01811111119","photo":"c999/x"}'',''[{"item":"Dal","unit":"kg","qty":1,"cost":10000}]'')', :biz), 'bad_request');
select m_chalan(:biz,'{"wholesaler":"Khulna Arot","method":"bkash","number":"01811111119","no":"A-17","how":"scan"}','[{"item":"Chal","unit":"kg","qty":100,"cost":600000,"price":6500},{"item":"Chini","unit":"kg","qty":20,"cost":240000,"price":12800},{"item":"Lobon","unit":"kg","qty":50,"cost":160000,"price":4000}]') as c \gset
select t.fails('same challan twice', format('select m_chalan(%s,''{"wholesaler":"khulna arot","method":"bkash","number":"01811111119","no":"a-17"}'',''[{"item":"Chal","unit":"kg","qty":100,"cost":600000}]'')', :biz), 'chalan_used');
select t.eq('three batches', (select count(*)::int from purchases where chalan_id=:c), 3); select t.be('solo'); select m_chalan_review(:c,true); select t.be('admin'); select t.eq('grouped for payment', (select count(*)::int from jsonb_array_elements(m_admin()->'payouts') x where (x->>'chalan')::bigint = :c), 3); select m_chalan_paid(:c,true,'BK777777'); select t.be('nila'); select m_chalan_got(:c); select t.eq('all in stock', (select count(*)::int from purchases where chalan_id=:c and status='selling'), 3); select t.whole();
select id as rice from purchases where chalan_id=:c and item='Chal' \gset
-- neighbours
select m_sell(:rice,30,195000,'cash'); select t.eq('cash alone is not a problem', (select count(*)::int from flags where rule='mostly_cash'), 0);
select t.fails('owner cannot audit himself', format('select m_audit(%s,70,true)', :rice), 'investors_only'); select t.be('babu'); select t.fails('strangers cannot audit', format('select m_audit(%s,70,true)', :rice), 'investors_only');
select t.be('mina'); select t.eq('goods to look at', jsonb_array_length(m_watch()->'todo') >= 3, true); select (mati_private.score(:biz)->'parts'->>'audit')::int as a0 \gset
select m_audit(:rice,70,true); select t.eq('audit raises the score', (mati_private.score(:biz)->'parts'->>'audit')::int > :a0, true); select m_helper('01711000056');
select t.be('babu'); select t.eq('relative sees the list', (m_watch()->'todo'->0->>'for') is not null, true); select m_audit(:rice,50,true); select t.eq('missing goods are flagged', (select detail->>'expected' from flags where rule='audit_short'), '70.000'); select t.eq('seen on the shop page', (m_business(:biz)->'audits'->>'week')::int, 2);
select t.be('mina'); select m_helper('01711000056',false); select t.be('babu'); select t.fails('trust withdrawn', format('select m_audit(%s,70,true)', :rice), 'investors_only');
-- nothing leaves without permission, and nobody can sit on it for ever
select t.be('mina'); select m_payout(100000) as o \gset
select t.eq('investors wait too', (select status from payouts where id=:o), 'solo'); update payouts set created_at = now() - interval '4 days' where id=:o; select t.be('admin'); select t.eq('late ones reach the super admin', (select count(*)::int from jsonb_array_elements(m_admin()->'solo_outs') x where (x->>'id')::bigint = :o), 1); select m_payout_review(:o,true);
select t.fails('no move while invested', format('select m_move_union(%L,1)', t.id('mina')), 'still_invested'); select t.whole();
select s_scan(t.id('nila')); select t.fails('only shops scan', format('select s_scan(%L)', t.id('mina')), 'not_allowed');
\echo SIMPLE TESTS PASSED
