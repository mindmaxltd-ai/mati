set search_path = mati, extensions;
-- The super admin opens unions himself, one by one or a whole upazila at once. The first area is Lohagara, Narail.
create function mati.m_open_area(p_district text, p_upazila text) returns int language plpgsql security definer set search_path = mati as $$ declare k int; begin
  perform mati_private.need('superadmin'); update unions set active = true where district_en = p_district and upazila_en = p_upazila and not active; get diagnostics k = row_count; return k; end $$;
create or replace function mati.m_union_open(p_union int, p_open boolean) returns void language plpgsql security definer set search_path = mati as $$ begin perform mati_private.need('superadmin');
  if not p_open and (exists (select 1 from profiles where union_id = p_union) or exists (select 1 from roles where union_id = p_union)) then raise exception 'union_in_use'; end if;
  update unions set active = p_open where id = p_union; if not found then raise exception 'not_found'; end if; end $$;
revoke all on function mati.m_open_area(text, text), mati.m_union_open(int, boolean) from public, anon, authenticated; grant execute on function mati.m_open_area(text, text), mati.m_union_open(int, boolean) to authenticated;
update unions set active = true where district_en = 'Narail' and upazila_en = 'Lohagara' and not exists (select 1 from unions where active);
