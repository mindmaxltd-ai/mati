set search_path = mati, extensions;
\set ON_ERROR_STOP on
set client_min_messages = warning;
select id as biz from businesses where name = 'Nila Store' \gset
select union_id as u1 from roles where role = 'solopreneur' limit 1 \gset
-- dues book
select t.be('nila'); select m_debt(:biz,null,'Rina','01712345678',50000,'chal','2020-01-01') as d \gset
select t.fails('cannot repay more than owed', format('select m_debt(%s,%s,null,null,-60000)', :biz, :d), 'more_than_due'); select m_debt(:biz,:d,null,null,-20000);
select t.eq('still owes', (m_khata(:biz)->>'total')::int, 30000); select t.eq('overdue', m_khata(:biz)->'list'->0->>'late', 'true'); select t.eq('two lines', jsonb_array_length(m_debtor(:d)->'lines'), 2);
select t.be('mina'); select t.fails('dues book is private', format('select m_khata(%s)', :biz), ''); select t.fails('one customer too', format('select m_debtor(%s)', :d), '');
-- auto-invest asks by itself and keeps what the person wants to keep
update payouts set status = 'failed' where user_id = t.id('mina') and status = 'solo';
select t.wallet('mina') as w \gset
select m_auto(true, 500000); select t.be('nobody'); select m_daily();
select t.eq('auto-invest asked', (select count(*)::int from investments where user_id = t.id('mina') and kind = 'pool' and status = 'asked'), 1); select t.eq('kept back', t.wallet('mina') between 500000 and 509999, true);
select t.eq('identity cleared after the run', coalesce(current_setting('request.jwt.claim.sub', true), ''), ''); select m_daily(); select t.eq('does not pile up', (select count(*)::int from investments where user_id = t.id('mina') and kind = 'pool' and status = 'asked'), 1);
-- statement adds up
select t.be('mina'); select t.eq('statement balances', (select (j->>'open')::bigint + (select sum((k->>'amount')::bigint) from jsonb_array_elements(j->'kinds') k) from (select m_statement(current_date - 400, current_date + 1) j) q)::bigint, t.wallet('mina')); select m_auto(false);
select t.fails('dates the wrong way round', 'select m_statement(current_date, current_date - 5)', 'bad_date');
-- nominee
select m_nominee('Salma','স্ত্রী','01799999999'); select t.eq('nominee on profile', m_me()->'nominee'->>'name', 'Salma'); select t.fails('nominee needs a phone', 'select m_nominee(''Salma'',''wife'',''12'')', 'bad_phone');
select t.be('admin'); select t.eq('super admin sees it', m_find('01711000055')->0->'nominee'->>'name', 'Salma');
-- questions
select t.be('nila'); select m_post(:biz,'Need money for lentils','',100000,5) as p \gset
select t.be('mina'); select m_question(:p,'Koto dine bikri hobe?'); select (m_questions(:p)->0->>'id')::bigint as q \gset
select t.fails('only the shop answers', format('select m_question_reply(%s,''x yz'')', :q), 'not_allowed'); select t.be('nila'); select m_question_reply(:q,'20 din'); select t.fails('shop cannot hide questions', format('select m_question_hide(%s)', :q), 'not_allowed'); select t.eq('answered', m_questions(:p)->0->>'answer', '20 din');
-- groups keep each person's money private
select t.be('mina'); select m_group('Shapla Somiti') as g \gset
select t.be('babu'); select t.fails('wrong code', 'select m_group_join(''zzzz'')', 'bad_group'); select m_group_join(:'g'); select t.eq('no total for two', m_groups()->'mine'->0->>'capital', null); select t.be('dada'); select m_group_join(lower(:'g')); select t.eq('total from three', (m_groups()->'mine'->0->>'capital') is not null, true); select t.eq('code hidden in ranking', (m_groups()->'top'->0) ? 'code', false);
-- open numbers match the books
select t.eq('public capital', (m_stats()->>'capital')::bigint, t.bal('capital')); select t.eq('wins + losses', (m_stats()->>'wins')::int + (m_stats()->>'losses')::int <= (m_stats()->>'batches')::int, true);
-- assistant limits, and no personal details leave
update settings set value = '2' where key = 'ai_user_day'; select s_assist(t.id('nila'), null) as a \gset
select t.eq('facts carry no phone', :'a' ~ '01[3-9][0-9]{8}', false); select t.eq('sees goods', :'a' like '%left%', true); select s_assist(t.id('nila'), null); select t.fails('daily limit', format('select s_assist(%L,null)', t.id('nila')), 'ai_limit'); select t.eq('visitor gets no person', s_assist(null, '1.2.3.4')->>'person', null);
select t.eq('visitors: only what is meant for them', (select string_agg(p.proname, ',' order by p.proname) from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'mati' and p.proname ~ '^(m|s)_' and has_function_privilege('anon', p.oid, 'execute')), 'm_bill_trx,m_bill_view,m_counter,m_counter_pay,m_districts,m_feed,m_public,m_questions,m_seal,m_seals,m_stats,m_unions');
select t.whole();
\echo GROWTH TESTS PASSED
