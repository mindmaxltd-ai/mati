set search_path = mati, extensions;
select t.be('admin'); select t.eq('open an upazila', m_open_area('Narail', 'Kalia') > 0, true); select t.eq('nothing left to open', m_open_area('Narail', 'Kalia'), 0);
select id as kal from unions where district_en = 'Narail' and upazila_en = 'Kalia' limit 1 \gset
select m_union_open(:kal, false); select t.eq('closed again', (select active from unions where id = :kal), false);
select union_id as busy from profiles where union_id is not null limit 1 \gset
select t.fails('a union with people stays open', 'select m_union_open(' || :busy || ', false)', 'union_in_use');
select t.be('karim'); select t.fails('only the super admin', 'select m_open_area(''Narail'',''Kalia'')', 'not_allowed');
