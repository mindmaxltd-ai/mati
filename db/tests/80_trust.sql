set search_path = mati, extensions;
\set ON_ERROR_STOP on
set client_min_messages = warning;
select id as biz, union_id as u1 from businesses where name = 'Nila Store' \gset
update profiles set dob = '1980-01-01' where phone in ('01711000056','01711000057');
-- witness and guarantor
select t.be('nila'); select m_guarantor_ask(:biz,'01711000056','surety','ভাই',500000); select m_guarantor_ask(:biz,'01711000057','witness','ইমাম'); select t.fails('a guarantee needs a limit', format('select m_guarantor_ask(%s,''01711000055'',''surety'',''wife'',0)', :biz), 'bad_amount');
select t.be('babu'); select (m_guarantees()->0->>'id')::bigint as g \gset
select t.eq('honest losses are excluded in writing', m_guarantees()->0->>'terms' like '%সৎ ব্যবসায় লোকসান হলে আমার কোনো দায় নেই%', true); select t.eq('bell in profile', (m_me()->>'asked_to_vouch')::int, 1);
select t.be('mina'); select t.fails('nobody can agree for him', format('select m_guarantor_answer(%s,true)', :g), 'wrong_step'); update profiles set dob = current_date - 6000 where phone='01711000056'; select t.be('babu'); select t.fails('adults only', format('select m_guarantor_answer(%s,true)', :g), 'adults_only'); update profiles set dob = '1980-01-01' where phone='01711000056'; select m_guarantor_answer(:g,true);
select t.be('dada'); select m_guarantor_answer((m_guarantees()->0->>'id')::bigint,true); select t.be('mina'); select t.eq('investors see who stands behind', jsonb_array_length(m_business(:biz)->'vouched'), 2); select t.eq('but not the sum', (m_business(:biz)->'vouched'->0) ? 'max', false);
select t.be('nila'); select t.fails('terms cannot be changed after agreeing', format('select m_guarantor_ask(%s,''01711000056'',''surety'',''ভাই'',5000000)', :biz), 'already_agreed');
-- proven misuse calls on the guarantor; honest loss does not
select t.be('nila'); select m_buy(:biz,'Atta','kg',10,100000,11000,'Arot','bkash','01811111119') as p \gset
select t.be('solo'); select m_buy_review(:p,true); select t.be('admin'); select m_payout_done((select id from payouts where purchase_id=:p),true,'REF1234'); select t.be('nila'); select m_received(:p); select m_sell(:p,10,40000,'cash');
update sales set collected = total where purchase_id=:p; select id as boardman from profiles where id in (select user_id from roles where role='board' and union_id=:u1) limit 1 \gset
select count(*)::int as c0 from notices where user_id = t.id('babu') \gset
begin; update purchases set status='settled', loss_honest=true where id=:p; select t.eq('honest: silent', (select count(*)::int from notices where user_id = t.id('babu')), :c0); rollback;
begin; update purchases set status='settled', loss_honest=false where id=:p; select t.eq('misuse: told', (select count(*)::int from notices where user_id = t.id('babu')), :c0 + 1); rollback;
-- central board
select t.be('admin'); select t.fails('needs verified identity', 'select m_role(''01711999999'',''central'',null)', 'no_such_user'); select m_role('01711000055','central',null); select m_role('01711000056','central',null);
select t.be('nila'); select t.fails('others cannot look', 'select m_central()', 'not_allowed'); update settings set value='2' where key='central_quorum';
select t.be('mina'); select t.eq('sees the union', (m_central()->'unions'->0->>'id') is not null, true); select t.eq('one vote is not enough', m_central_vote(:u1,'too many alerts'), null); select t.eq('same person twice still one', m_central_vote(:u1,'too many alerts'), null); select t.be('babu'); select t.eq('paused together', m_central_vote(:u1,'agree with that'), true);
select t.be('dada'); select t.fails('no new money while paused', format('select m_invest(''pool'',100000,%s)', :u1), ''); update unions set paused = false where id=:u1;
select t.be('babu'); select t.eq('auditor flag', (m_me()->>'auditor')::int, 1); select t.eq('own reports', jsonb_array_length(m_my_reports()) >= 1, true);
\echo TRUST TESTS PASSED
