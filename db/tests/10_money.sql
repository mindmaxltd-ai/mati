set search_path = mati, extensions;
\set ON_ERROR_STOP on
set client_min_messages = warning;
create schema t;
create function t.id(n text) returns uuid language sql immutable as $$ select md5(n)::uuid $$;
create function t.be(n text) returns void language sql as $$ select set_config('test.uid', t.id(n)::text, false) $$;
create function t.eq(what text, got anyelement, want anyelement) returns void language plpgsql as $$ begin
  if got is distinct from want then raise exception 'FAIL %: got %, want %', what, got, want; end if; raise warning 'ok   %  = %', what, got; end $$;
create function t.fails(what text, q text, err text) returns void language plpgsql as $$ begin
  begin execute q; exception when others then if sqlerrm like err || '%' then raise warning 'ok   % -> %', what, err; return; end if; raise exception 'FAIL %: %', what, sqlerrm; end;
  raise exception 'FAIL %: no error', what; end $$;
create function t.wallet(n text) returns bigint language sql as $$ select coalesce(sum(amount), 0)::bigint from balances where account = 'wallet' and owner = t.id(n) $$;
create function t.bal(a text) returns bigint language sql as $$ select coalesce(sum(amount), 0)::bigint from balances where account = a $$;
create function t.join(n text, ph text) returns void language plpgsql as $$ begin insert into auth.users values (t.id(n)); perform s_profile(t.id(n), ph, n); end $$;
-- the solopreneur's click, then back to whoever was acting
create function t.ok(i bigint) returns void language plpgsql as $$ declare w text := current_setting('test.uid'); begin perform t.be('solo'); perform m_invest_review(i, true); perform set_config('test.uid', w, false); end $$;
create function t.whole() returns void language plpgsql as $$ declare r record; begin   -- assets = claims, capital rows = investments, chain intact
  perform t.eq('assets = claims', (t.bal('trust') + t.bal('goods') + t.bal('due'))::bigint, (t.bal('wallet') + t.bal('capital') + t.bal('batch') + t.bal('buffer') + t.bal('platform') + t.bal('payable'))::bigint);
  perform t.eq('capital = investments', t.bal('capital'), (select coalesce(sum(capital), 0)::bigint from investments));
  for r in select distinct union_id u from ledger loop perform t.eq('chain ' || r.u, mati_private.verify_chain(r.u)->>'ok', 'true'); end loop; end $$;

-- the rules added later are switched off here and tested in 50_simple.sql
update settings set value = 'false' where key in ('home_union_only','cash_ok'); update settings set value = '"shops"' where key = 'payout_check';
select id as u1 from unions where district_en = 'Narail' order by id limit 1 \gset
select id as u2 from unions where district_en = 'Dhaka' order by id limit 1 \gset
select t.join('admin','01745069310'), t.join('solo','01711000001'), t.join('rahima','01711000002'), t.join('mithu','01711000003'), t.join('karim','01711000004');
select t.join('b'||g, '0171100010'||g), t.join('shop'||g, '0171100020'||g) from generate_series(1,6) g;
select t.eq('admin role', (select role from roles where user_id = t.id('admin')), 'superadmin');
select t.eq('all unions seeded', (select count(*) > 4500 from unions), true);
update unions set active = true where id in (:u1, :u2);
update profiles set union_id = :u1 where phone <> '01745069310';
update profiles set union_id = :u2 where id = t.id('karim');

-- identity
select t.be('rahima'); select t.fails('invest without id', format('select m_invest(''pool'',100000,%s)', :u1), 'kyc_needed');
select t.fails('minor', 'select m_nid(''1234567890'', (current_date - interval ''17 years'')::date)', 'adults_only');
select m_nid('1234567890','1990-01-01'); select t.be('mithu'); select t.fails('same nid twice','select m_nid(''1234567890'',''1990-01-01'')','nid_in_use');
select t.be('rahima'); select t.fails('self verify', format('select m_kyc(%L,true)', t.id('rahima')), 'not_allowed');
update profiles set kyc = 'verified', risk_ok_at = now(), payout_method = 'bkash', payout_number = phone;
select t.be('admin'); select m_role('01711000001','solopreneur',:u1); select m_role('0171100010'||g,'board',:u1) from generate_series(1,6) g;
select t.fails('two roles in one union', format('select m_role(''01711000001'',''board'',%s)', :u1), 'one_role_per_union');

-- deposits stay shut until opened; then SMS match
select t.be('rahima'); select t.fails('money closed','select m_pay(''deposit'',1000000,''bkash'',''01711000002'',''TRX00001'')','money_closed');
select t.be('admin'); select m_set('money_open','true');
select t.fails('shares must be 100','select m_set(''shares'',''{"ent":6000,"inv":3000,"solo":250,"ops":550,"buffer":300}'')','shares_must_be_100');
select s_receipt('bkash','TRX00001',1000000,'01711000002');
select t.be('rahima'); select t.eq('sms match', m_pay('deposit',1000000,'bkash','01711000002','trx00001')->>'status','paid');
select t.eq('wallet after deposit', t.wallet('rahima'), 1000000::bigint);
select t.fails('trx reused','select m_pay(''deposit'',1000000,''bkash'',''01711000002'',''TRX00001'')','trx_used');
select t.eq('wrong sender waits', m_pay('deposit',500000,'nagad','01711000002','NGD00001')->>'status','pending');
select t.eq('sender mismatch kept', s_receipt('nagad','NGD00001',500000,'01999999999'),'kept');
select t.fails('user cannot approve', 'select m_pay_decide((select max(id) from payments),true)', 'not_allowed');
select t.be('admin'); select m_pay_decide((select max(id) from payments),false,'wrong sender');
select t.be('karim'); select m_pay('deposit',5000000,'eps')->>'order_id' as ord \gset
select t.fails('eps short amount', format('select s_order_paid(%L,4999900,''x'')', :'ord'), 'amount_mismatch');
select s_order_paid(:'ord',5000000,'EPS1'), s_order_paid(:'ord',5000000,'EPS1');
select t.eq('eps credited once', t.wallet('karim'), 5000000::bigint);

-- shop: apply -> solopreneur -> 5 of 9 board votes
select t.be('mithu'); select m_apply('Mithu Store','grocery','rice','bazar',4,50000000) as biz \gset
select t.be('b1'); select t.fails('board before solo', format('select m_vote(%s,true)', :biz), 'wrong_step');
select t.be('solo'); select m_biz_review(:biz,true,'visited the shop');
select t.be('b'||g), m_vote(:biz,true) from generate_series(1,4) g; select t.eq('4 votes not enough', (select status from businesses where id=:biz),'board');
select t.be('b5'); select t.eq('5th vote', m_vote(:biz,true),'approved');

-- paper section 4.3: Tk 10,000 of goods sold for 11,000 -> 600 / 300 / 25 / 75 (55 + 20 buffer)
select t.be('mithu'); select m_buy(:biz,'Rice','kg',100,1000000,11000,'Wholesaler','bkash','01811111111') as buy \gset
select t.fails('self wholesaler', format('select m_buy(%s,''Rice'',''kg'',1,100000,1,''me me'',''bkash'',''01711000003'')', :biz), 'self_wholesaler');
select t.be('rahima'); select t.fails('first timer into one shop', format('select m_invest(''purchase'',1000000,%s,null,%s)', :u1, :buy), 'first_time_pool');
select m_invest('purchase',1000000,:u1,null,:buy,true) as inv \gset
select t.ok(:inv);
select t.eq('wallet empty', t.wallet('rahima'), 0::bigint);
select t.be('solo'); update investments set cooling_until = now() - interval '1 second' where id = :inv;
select m_buy_review(:buy,true); select t.be('admin'); select m_payout_done((select id from payouts where purchase_id=:buy),true,'BK12345');
select t.be('mithu'); select m_received(:buy); select t.fails('oversell', format('select m_sell(%s,101,1,''cash'')', :buy), 'more_than_stock');
select m_sell(:buy,40,440000,'cash'); select m_sell(:buy,60,660000,'cash');
select t.eq('not shared before cash is handed in', (select status from purchases where id=:buy),'selling'); select t.whole();
select s_receipt('bkash','REMIT001',1100000,'01711000003'); select m_pay('remit',1100000,'bkash','01711000003','REMIT001',:biz);
select t.eq('batch settled', (select status from purchases where id=:buy),'settled');
select t.eq('entrepreneur 600', t.wallet('mithu'), 60000::bigint); select t.eq('Rahima 10,000 + 300', t.wallet('rahima'), 1030000::bigint);
select t.eq('solopreneur 25', t.wallet('solo'), 2500::bigint); select t.eq('platform 55', t.bal('platform'), 5500::bigint); select t.eq('buffer 20', t.bal('buffer'), 2000::bigint); select t.whole();

-- pool: spread, 10% reserve, cross-union investor
select t.be('karim'); select m_invest('pool',5000000,:u1) as pool \gset
select t.ok(:pool);
select t.fails('over purchase limit', format('select m_invest(''pool'',200000000,%s)', :u1), 'over_person_limit');
select t.be('mithu'); select m_buy(:biz,'Oil','litre',10,1000000,null,'Wholesaler','bkash','01811111111') as b2 \gset
select t.be('solo'); select t.fails('cooling money untouched', format('select m_buy_review(%s,true)', :b2), 'not_enough_capital');
update investments set cooling_until = now() - interval '1 second' where id = :pool; select m_buy_review(:b2,true);
select t.eq('at most a fifth per shop', (select amount from allocs where purchase_id=:b2), 1000000::bigint);
select t.be('mithu'); select m_buy(:biz,'Salt','kg',10,100000,null,'Wholesaler','bkash','01811111111') as b3 \gset
select t.be('solo'); select t.fails('no more for the same shop', format('select m_buy_review(%s,true)', :b3), 'not_enough_capital');

-- honest loss: paper's 500 loss, buffer covers 20% (only Tk 20 in the buffer so far)
select t.be('admin'); select m_payout_done((select id from payouts where purchase_id=:b2),true,'BK12346');
select t.be('mithu'); select m_received(:b2); select m_sell(:b2,5,500000,'digital','bkash','01911111111','SALE0001'); select m_sell(:b2,3,300000,'digital','bkash','01911111111','SALE0002');
select t.be('admin'); select m_pay_decide((select id from payments where trx='SALE0001'),true); select m_pay_decide((select id from payments where trx='SALE0002'),true);
select t.be('mithu'); select m_writeoff(:b2,'two cans leaked in the flood'); select t.eq('waits for people', (select status from purchases where id=:b2),'loss_review');
select t.be('solo'); select t.fails('solo cannot decide', format('select m_loss_decide(%s,true)', :b2),'not_allowed'); select m_loss_note(:b2,true,'saw the leaking cans');
select t.be('b1'); select m_loss_decide(:b2,true);
select t.eq('buffer used', (select buffer_used from purchases where id=:b2), 2000::bigint); select t.eq('investor bears the rest', (select capital from investments where id=:pool), (5000000-198000)::bigint);
select t.eq('entrepreneur owes nothing', t.wallet('mithu'), 60000::bigint); select t.whole();

-- fraud: shopkeeper's wallet first, then the solopreneur's
select t.be('solo'); select m_buy_review(:b3,true); select t.be('admin'); select m_payout_done((select id from payouts where purchase_id=:b3),true,'BK12347');
select t.be('mithu'); select m_received(:b3); select m_writeoff(:b3,'goods are gone'); select t.be('b2'); select m_loss_decide(:b3,false,true);
select t.eq('taken from mithu', t.wallet('mithu'), 0::bigint); select t.eq('then from solo', t.wallet('solo'), 0::bigint); select t.eq('shop suspended',(select status from businesses where id=:biz),'suspended');
select t.eq('investors lose only the rest', (select lost from investments where id=:pool), (198000+100000-60000-2500)::bigint); select t.whole();

-- leaving
select capital as cap from investments where id=:pool \gset
select t.be('karim'); select m_withdraw_capital(:pool,400000)->>'now' as quick \gset
select t.eq('small withdrawal at once', :'quick'::text, '400000'); select m_withdraw_capital(:pool,:cap-400000);
select t.eq('rest on notice', t.wallet('karim'), 400000::bigint); update investments set out_at = now() where id=:pool; select m_me()->>'wallet';
select t.eq('capital back after 4 days', t.wallet('karim'), :cap::bigint); select m_payout(:cap); select t.be('admin'); select m_payout_done((select max(id) from payouts),false,'wrong number'); select t.eq('failed payout returns', t.wallet('karim'), :cap::bigint);
select t.be('rahima'); select m_invest('pool',100000,:u1) as c \gset
select t.ok(:c);
select m_cancel(:c); select t.eq('cooling off refund', t.wallet('rahima'), 1030000::bigint); select t.whole();

-- safety
select t.fails('ledger cannot be edited','update ledger set amount = 1','ledger_is_append_only');
select t.fails('ledger cannot be deleted','delete from ledger','ledger_is_append_only');
set role authenticated;
do $$ begin begin perform 1 from mati.profiles; raise exception 'FAIL direct read allowed'; exception when insufficient_privilege then raise warning 'ok   tables are closed'; end;
  begin perform mati.s_order_paid('x',1,'x'); raise exception 'FAIL server function open'; exception when insufficient_privilege then raise warning 'ok   server functions are closed'; end; end $$;
set role anon; do $$ begin begin perform mati.m_me(); raise exception 'FAIL anon'; exception when insufficient_privilege then raise warning 'ok   visitors cannot call'; end; end $$; reset role;
-- otp
select s_otp_new('01712345678','signup','1.1.1.1') as code \gset
select t.eq('wrong code', s_otp_check('01712345678','signup','abc'), false); select t.eq('right code', s_otp_check('01712345678','signup',:'code'), true); select t.eq('code works once', s_otp_check('01712345678','signup',:'code'), false);
-- read screens for every role
select t.be('admin'); select length(m_admin()::text), length(m_solo(:u1)::text), length(m_board(:u1)::text), length(m_find('01711')::text); select t.be('karim'); select length(m_investments()::text), length(m_history()::text), length(m_market(:u1)::text), length(m_business(:biz)::text), length(m_unions()::text), length(m_districts(false)::text);
select t.be('solo'); select t.fails('no peeking at another union', format('select m_solo(%s)', :u2),'not_allowed'); select m_daily();
-- tampering shows
alter table ledger disable trigger ledger_frozen; update ledger set amount = amount + 1 where union_id = :u1 and seq = 5; select t.eq('tampering is caught', mati_private.verify_chain(:u1)->>'at','5');
\echo ALL TESTS PASSED
