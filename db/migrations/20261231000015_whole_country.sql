set search_path = mati, extensions;
-- Every union of the country is open to choose. Lists and public numbers count only unions where someone is actually there.
update unions set active = true where not active;
create function mati_private.live_union(un int) returns boolean language sql stable set search_path = mati as $$ select exists (select 1 from roles where union_id = un) or exists (select 1 from profiles where union_id = un) $$;
alter function mati.m_admin() set schema mati_private; alter function mati_private.m_admin() rename to admin_before_country;
create function mati.m_admin() returns jsonb language plpgsql stable security definer set search_path = mati as $$ declare j jsonb := mati_private.admin_before_country(); begin
  return j || jsonb_build_object('live', (select count(*) from unions un where mati_private.live_union(un.id)), 'active', coalesce((select jsonb_agg(jsonb_build_object('id', un.id, 'bn', un.name_bn, 'en', un.name_en, 'ubn', un.upazila_bn, 'uen', un.upazila_en, 'solo', p.name, 'solo_phone', coalesce(p.phone, p.email),
    'capital', un.cap, 'members', un.mem, 'board', (select count(*) from roles where union_id = un.id and role = 'board')) order by un.cap desc, un.mem desc, un.id)
    from (select u.*, coalesce((select sum(amount) from balances where union_id = u.id and account = 'capital'), 0) cap, (select count(*) from profiles where union_id = u.id) mem from unions u where u.active and mati_private.live_union(u.id) order by cap desc, mem desc, u.id limit 200) un left join profiles p on p.id = mati_private.solo_of(un.id)), '[]')); end $$;
alter function mati.m_stats(int) set schema mati_private; alter function mati_private.m_stats(int) rename to stats_before_country;
create function mati.m_stats(p_union int default null) returns jsonb language sql stable security definer set search_path = mati as $$
  select mati_private.stats_before_country(p_union) || case when p_union is null then jsonb_build_object('unions', (select count(distinct union_id) from roles where role = 'solopreneur')) else '{}' end $$;
revoke all on function mati_private.live_union(int), mati_private.admin_before_country(), mati_private.stats_before_country(int), mati.m_admin(), mati.m_stats(int) from public, anon, authenticated;
grant execute on function mati.m_admin() to authenticated; grant execute on function mati.m_stats(int) to anon, authenticated;
