set search_path = mati, extensions;
-- MATI — everyone's own profile, and a daily seal of every ledger on a public blockchain.
set check_function_bodies = off;

create table person_info (user_id uuid primary key references profiles, photo text, data jsonb not null default '{}', lat numeric(9,6), lng numeric(9,6), updated_at timestamptz not null default now());
create function mati_private.info_keys() returns text[] language sql immutable as $$ select array['father','mother','gender','job','edu','village','ward','post','about','blood','sos_name','sos_phone'] $$;
-- the name and picture are for everyone in MATI; the rest only for the person, his solopreneur and the super admin
create function mati.m_info(p_user uuid default null) returns jsonb language plpgsql stable security definer set search_path = mati as $$ declare u uuid := mati_private.me(); t uuid := coalesce(p_user, auth.uid()); p profiles; begin select * into p from profiles where id = t;
  if t <> u and not (mati_private.has(u, 'superadmin') or mati_private.has(u, 'solopreneur', p.union_id)) then raise exception 'not_allowed'; end if;
  return coalesce((select data || jsonb_build_object('photo', photo, 'lat', lat, 'lng', lng) from person_info where user_id = t), '{}') || jsonb_build_object('name', p.name, 'phone', p.phone, 'email', p.email, 'grp', p.grp, 'dob', p.dob); end $$;
create function mati.m_info_set(p_data jsonb, p_photo text default null, p_lat numeric default null, p_lng numeric default null) returns void language plpgsql security definer set search_path = mati as $$ declare u uuid := mati_private.me(); d jsonb; begin
  if p_photo is not null and p_photo not like u || '/%' then raise exception 'bad_request'; end if; if p_lat is not null and not mati_private.in_bd(p_lat, p_lng) and abs(coalesce(p_lat, 999)) > 90 then raise exception 'bad_place'; end if;
  if coalesce(p_data->>'sos_phone', '') <> '' and p_data->>'sos_phone' !~ '^01[3-9][0-9]{8}$' then raise exception 'bad_phone'; end if;
  select coalesce(jsonb_object_agg(key, left(trim(value), 200)), '{}') into d from jsonb_each_text(coalesce(p_data, '{}')) where key = any(mati_private.info_keys());
  insert into person_info (user_id, photo, data, lat, lng) values (u, p_photo, d, p_lat, p_lng) on conflict (user_id) do update set data = person_info.data || excluded.data, photo = coalesce(excluded.photo, person_info.photo), lat = coalesce(excluded.lat, person_info.lat), lng = coalesce(excluded.lng, person_info.lng), updated_at = now(); end $$;
create function mati_private.photo(u uuid) returns text language sql stable set search_path = mati as $$ select photo from person_info where user_id = u $$;
alter function mati.m_me() set schema mati_private; alter function mati_private.m_me() rename to me12;
create function mati.m_me() returns jsonb language plpgsql security definer set search_path = mati as $$ declare j jsonb := mati_private.me12(); begin return j || jsonb_build_object('photo', mati_private.photo(auth.uid()), 'filled', (select (case when photo is null then 0 else 1 end) + (select count(*) from jsonb_each_text(data) where value <> '') from person_info where user_id = auth.uid()), 'fields', cardinality(mati_private.info_keys()) + 1); end $$;
alter function mati_private.biz_json(businesses) rename to biz_json12;
create function mati_private.biz_json(b businesses) returns jsonb language sql stable set search_path = mati as $$ select mati_private.biz_json12(b) || jsonb_build_object('owner_photo', mati_private.photo(b.owner), 'acc', b.acc) $$;
alter function mati.m_chats() set schema mati_private; alter function mati_private.m_chats() rename to chats12;
create function mati.m_chats() returns jsonb language plpgsql stable security definer set search_path = mati as $$ begin return coalesce((select jsonb_agg(x || jsonb_build_object('photo', mati_private.photo((select case when a = auth.uid() then b else a end from chats where id = (x->>'id')::bigint))) order by i) from jsonb_array_elements(mati_private.chats12()) with ordinality e(x, i)), '[]'); end $$;
do $$ begin insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values ('mati-faces', 'mati-faces', false, 1048576, array['image/jpeg']) on conflict (id) do nothing;
  execute $p$ create policy mati_faces_put on storage.objects for insert to authenticated with check (bucket_id = 'mati-faces' and (storage.foldername(name))[1] = auth.uid()::text) $p$; execute $p$ create policy mati_faces_get on storage.objects for select to authenticated using (bucket_id = 'mati-faces') $p$;
exception when others then raise notice 'storage is not available here'; end $$;

-- ───────────── the seal: one small text per day with the last hash of every union's ledger. Its SHA-256 goes to Bitcoin through OpenTimestamps. No coin is bought or held ─────────────
create table seals (day date primary key, body text not null, hash text not null, heads jsonb not null, proof text, status text not null default 'new' check (status in ('new','pending','bitcoin')), height int, at timestamptz not null default now());
create function mati.s_seal_make() returns jsonb language plpgsql security definer set search_path = mati, extensions as $$ declare d date := (now() at time zone 'Asia/Dhaka')::date; b text; h jsonb; begin
  if not exists (select 1 from seals where day = d) then
    select jsonb_object_agg(union_id, jsonb_build_array(seq, hash)), string_agg(union_id || ' ' || seq || ' ' || hash, E'\n' order by union_id) into h, b from mati_private.chain where seq > 0;
    if h is not null then b := 'MATI ledger seal' || E'\nday ' || d || E'\nprevious ' || coalesce((select hash from seals order by day desc limit 1), '-') || E'\nunion lines sha256\n' || b || E'\n';
      insert into seals (day, body, hash, heads) values (d, b, encode(digest(convert_to(b, 'UTF8'), 'sha256'), 'hex'), h) on conflict do nothing; end if; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('day', day, 'hash', hash, 'proof', proof, 'status', status)) from (select * from seals where status = 'new' or (status = 'pending' and at < now() - interval '3 hours' and at > now() - interval '60 days') order by day desc limit 20) q), '[]'); end $$;
create function mati.s_seal_save(p_day date, p_proof text, p_status text, p_height int) returns void language sql security definer set search_path = mati as $$ update seals set proof = p_proof, status = p_status, height = p_height where day = p_day and status <> 'bitcoin' $$;
create function mati_private.no_reseal() returns trigger language plpgsql as $$ begin if tg_op = 'DELETE' or new.body <> old.body or new.hash <> old.hash or new.heads <> old.heads then raise exception 'seal_is_permanent'; end if; return new; end $$;
create trigger permanent before update or delete on seals for each row execute function mati_private.no_reseal();
create function mati.m_seals() returns jsonb language sql stable security definer set search_path = mati as $$ select coalesce(jsonb_agg(jsonb_build_object('day', day, 'hash', hash, 'status', status, 'height', height, 'unions', (select count(*) from jsonb_object_keys(heads))) order by day desc), '[]') from (select * from seals order by day desc limit 60) q $$;
create function mati.m_seal(p_day date) returns jsonb language sql stable security definer set search_path = mati as $$ select jsonb_build_object('day', day, 'body', body, 'hash', hash, 'proof', proof, 'status', status, 'height', height) from seals where day = p_day $$;
-- is this very line under a seal, and does today's ledger still match what was sealed?
create function mati.m_sealed(p_no text) returns jsonb language plpgsql stable security definer set search_path = mati as $$ declare un int; sq bigint; r seals; e bigint; begin perform mati_private.me(); if p_no !~ '^L[0-9]+-[0-9]+$' then return null; end if; un := split_part(substr(p_no, 2), '-', 1)::int; sq := split_part(p_no, '-', 2)::bigint;
  select * into r from seals where (heads->un::text->>0)::bigint >= sq order by day limit 1; if r.day is null then return null; end if; e := (r.heads->un::text->>0)::bigint;
  return jsonb_build_object('day', r.day, 'status', r.status, 'height', r.height, 'ok', (select hash from ledger where union_id = un and seq = e) = r.heads->un::text->>1); end $$;
create function mati_private.seal_kick() returns void language plpgsql security definer set search_path = mati as $$ begin execute 'select net.http_post(url := $1, body := ''{"action":"run"}''::jsonb, headers := jsonb_build_object(''Content-Type'', ''application/json'', ''x-push-secret'', $2))' using (select regexp_replace(value, '/mati-push$', '/mati-seal') from mati_private.config where key = 'push_url'), (select value from mati_private.config where key = 'push_secret'); end $$;
create or replace function mati.s_push_setup(p_user uuid, p_public text, p_private text, p_secret text, p_url text) returns text language plpgsql security definer set search_path = mati as $$ begin
  if not mati_private.has(p_user, 'superadmin') then raise exception 'not_allowed'; end if;
  insert into mati_private.config values ('vapid_public', p_public), ('vapid_private', p_private), ('push_secret', p_secret) on conflict (key) do nothing;
  insert into mati_private.config values ('push_url', p_url) on conflict (key) do update set value = excluded.value;
  begin execute 'create extension if not exists pg_net'; perform cron.schedule('mati-push', '* * * * *', 'select mati_private.push_kick()'); perform cron.schedule('mati-seal', '20 * * * *', 'select mati_private.seal_kick()'); exception when others then return 'no_cron'; end; return 'ok'; end $$;

do $$ declare t text; begin foreach t in array array['person_info','seals'] loop execute format('alter table %I enable row level security', t); execute format('revoke all on %I from anon, authenticated', t); end loop; end $$;
do $$ declare f record; begin
  for f in select p.oid::regprocedure sig, s.nspname s, p.proname n from pg_proc p join pg_namespace s on s.oid = p.pronamespace where s.nspname = 'mati_private' or (s.nspname = 'mati' and (p.proname like 'm\_%' or p.proname like 's\_%')) loop
    execute format('revoke all on function %s from public, anon, authenticated', f.sig); continue when f.s = 'mati_private';
    if f.n like 's\_%' or f.n = 'm_daily' then execute format('grant execute on function %s to service_role', f.sig); else execute format('grant execute on function %s to authenticated', f.sig); end if;
    if f.n in ('m_public','m_bill_view','m_bill_trx','m_feed','m_unions','m_districts','m_counter','m_counter_pay','m_stats','m_questions','m_seals','m_seal') then execute format('grant execute on function %s to anon', f.sig); end if;
  end loop; end $$;
grant execute on function mati.m_feed(int, text, text, bigint) to service_role;
grant execute on function mati_private.in_chat(bigint, uuid), mati_private.sees_kyc(text), mati_private.shopfile(text, boolean) to authenticated;
