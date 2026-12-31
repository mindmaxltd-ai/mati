set search_path = mati, extensions;
\set ON_ERROR_STOP on
set client_min_messages = warning;
select t.be('mina'); select m_info_set('{"father":"Karim","blood":"O+","evil":"x","sos_phone":"01712345678"}', t.id('mina')||'/a.jpg', 23.19, 89.66);
select t.eq('unknown fields dropped', m_info() ? 'evil', false); select t.eq('kept', m_info()->>'father', 'Karim'); select m_info_set('{"mother":"Rina"}'); select t.eq('later edits add up', m_info()->>'father', 'Karim'); select t.eq('photo on me', m_me()->>'photo' is not null, true);
select t.fails('photo of someone else', format('select m_info_set(''{}'',%L)', t.id('babu')||'/a.jpg'), 'bad_request'); select t.be('babu'); select t.fails('others cannot read', format('select m_info(%L)', t.id('mina')), 'not_allowed'); select t.be('solo'); select t.eq('own solopreneur can', m_info(t.id('mina'))->>'blood', 'O+');
select jsonb_array_length(s_seal_make()) as n \gset
select t.eq('one seal waits', :n, 1); select s_seal_make(); select t.eq('one a day', (select count(*)::int from seals), 1); select t.eq('hash is of the body', (select encode(sha256(convert_to(body,'UTF8')),'hex') = hash from seals), true);
select s_seal_save((select day from seals), 'AAAA', 'bitcoin', 900000); select t.fails('seal cannot be rewritten', 'update seals set body = ''x''', 'seal_is_permanent'); select t.fails('nor deleted', 'delete from seals', 'seal_is_permanent');
select t.be('mina'); select 'L' || union_id || '-' || seq as no from ledger where owner = t.id('mina') limit 1 \gset
select t.eq('my line is sealed and matches', m_sealed(:'no')->>'ok', 'true');
\echo SEAL TESTS PASSED
