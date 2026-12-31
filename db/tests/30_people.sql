set search_path = mati, extensions;
\set ON_ERROR_STOP on
set client_min_messages = warning;
select union_id as u1 from roles where role = 'solopreneur' limit 1 \gset
select id as biz from businesses where name = 'Nila Store' \gset
-- e-mail or mobile
select t.fails('not a contact', 'select s_otp_new(''hello'',''signup'',''2.2.2.2'')', 'bad_contact');
select s_otp_new('jui@example.com','signup','2.2.2.2') as c \gset
select t.eq('e-mail code', s_otp_check('jui@example.com','signup',:'c'), true);
select t.join('jui','jui@example.com'); select t.eq('no phone needed', (select phone from profiles where email='jui@example.com'), null);
select t.join('mm','mindmaxltd@gmail.com'); select t.eq('MindMax e-mail is super admin', (select role from roles where user_id = t.id('mm')), 'superadmin');
update profiles set kyc='verified', risk_ok_at=now(), union_id=:u1, payout_method='bank', payout_number='111222' where id = t.id('jui');
select t.be('mm'); select m_role('jui@example.com','board',:u1); select t.eq('role by e-mail', (select count(*)::int from roles where user_id=t.id('jui')), 1); select t.eq('phone still empty', (select phone from profiles where id=t.id('jui')), null); select t.eq('found by e-mail', jsonb_array_length(m_find('jui@ex')), 1);
-- post -> visitor -> ask -> solopreneur
select t.be('nila'); select t.fails('asks above the limit', format('select m_post(%s,''Need rice money'','''',999999999999,14)', :biz), 'over_business_limit');
select m_post(:biz,'ধান কাটার মৌসুমে চাল কিনতে টাকা দরকার','১০০ বস্তা চাল',5000000,14) as post \gset
set role anon; select (mati.m_feed(:u1)->0->>'title'), (mati.m_feed(null,'চাল')->0->>'shop'), jsonb_array_length(mati.m_feed(null,'zzzzqqq')); reset role;
select s_embed(:post, '[' || array_to_string(array_fill(0.1::float, array[384]), ',') || ']'); select t.eq('vector search', jsonb_array_length(m_feed(null,'zzzzqqq','[' || array_to_string(array_fill(0.1::float, array[384]), ',') || ']')), 1);
select t.be('karim'); select t.wallet('karim') as w \gset
select m_invest('business',100000,:u1,null,null,true,:post) as i1 \gset
select t.eq('only asked', (select status from investments where id=:i1),'asked'); select t.fails('investor cannot approve', format('select m_invest_review(%s,true)', :i1), 'not_allowed');
select t.eq('not counted as raised', (m_feed(:u1)->0->>'got')::bigint, 0::bigint); select m_cancel(:i1); select t.eq('can change mind', t.wallet('karim'), :w::bigint);
select m_invest('business',100000,:u1,null,null,true,:post) as i2 \gset
select t.be('solo'); select t.eq('solopreneur sees it', jsonb_array_length(m_solo(:u1)->'asks'), 1); select t.fails('no needs a reason', format('select m_invest_review(%s,false)', :i2), 'reason_needed'); select m_invest_review(:i2,false,'shop is on holiday'); select t.eq('refused = refunded', t.wallet('karim'), :w::bigint);
select t.be('karim'); select m_invest('business',100000,:u1,null,null,true,:post) as i3 \gset
select t.ok(:i3); select t.eq('counted now', (m_feed(:u1)->0->>'got')::bigint, 100000::bigint);
select m_invest('pool',100000,:u1) as i4 \gset
update investments set created_at = now() - interval '8 days' where id=:i4; select m_daily(); select t.eq('unanswered goes back', (select status from investments where id=:i4),'cancelled');
-- money leaving a shop
select t.be('nila'); select m_payout(5000) as o \gset
select t.eq('waits for the solopreneur', (select status from payouts where id=:o),'solo'); select t.fails('not by himself', format('select m_payout_review(%s,true)', :o),'not_allowed');
select t.be('admin'); select t.fails('cannot be sent before that', format('select m_payout_done(%s,true,''abcd'')', :o),'payment_closed');
select t.be('solo'); select m_payout_review(:o,true); select t.eq('released', (select status from payouts where id=:o),'queued');
select t.be('nila'); select t.wallet('nila') as nw \gset
select m_payout(5000) as o2 \gset
select t.be('solo'); select m_payout_review(:o2,false,'cash not handed in'); select t.eq('refused = back in wallet', t.wallet('nila'), :nw::bigint);
select t.be('karim'); select m_payout(5000) as o3 \gset
select t.eq('an investor''s own money is free', (select status from payouts where id = :o3), 'queued');
-- one batch
select t.be('nila'); select t.eq('shares add up to 100%', (select round(sum((x->>'pct')::numeric)) from purchases p, jsonb_array_elements(m_batch(p.id)->'parts') x where p.business_id=:biz and p.status='settled' group by p.id limit 1), 100::numeric);
select t.be('rahima'); select t.fails('others cannot open it', format('select m_batch((select id from purchases where business_id=%s limit 1))', :biz),'not_found'); select t.whole();
\echo PEOPLE TESTS PASSED
