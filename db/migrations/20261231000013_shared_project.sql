set search_path = mati, extensions;
-- MATI lives in the same Supabase project as another app. Being signed in there is not enough here: a MATI profile is needed.
create function mati_private.member() returns boolean language sql stable security definer set search_path = mati as $$ select exists (select 1 from profiles where id = auth.uid() and not suspended) $$;
revoke all on function mati_private.member() from public, anon, authenticated; grant execute on function mati_private.member() to authenticated;

-- An account someone made under MATI's own address without passing the code check. It never has a profile, so the sign-up function may remove it.
create function mati.s_stray(p_email text) returns uuid language sql stable security definer set search_path = mati as $$
  select u.id from auth.users u where u.email = lower(p_email) and u.email like '%@mati.mindmaxgroup.com' and not exists (select 1 from profiles p where p.id = u.id) $$;
revoke all on function mati.s_stray(text) from public, anon, authenticated; grant execute on function mati.s_stray(text) to service_role;

do $$ begin
  execute 'alter policy mati_faces_get on storage.objects using (bucket_id = ''mati-faces'' and mati_private.member())';
  execute 'alter policy mati_faces_put on storage.objects with check (bucket_id = ''mati-faces'' and mati_private.member() and (storage.foldername(name))[1] = auth.uid()::text)';
  execute 'alter policy mati_kyc_put on storage.objects with check (bucket_id = ''mati-kyc'' and mati_private.member() and (storage.foldername(name))[1] = auth.uid()::text)';
exception when undefined_table or undefined_object or invalid_schema_name then raise notice 'storage is not available here'; end $$;
do $$ begin
  execute 'alter policy mati_live on realtime.messages using (mati_private.member() and (realtime.topic() = ''mati:user:'' || auth.uid() or realtime.topic() like ''mati:shop:%'' or realtime.topic() like ''mati:union:%''))';
exception when undefined_table or undefined_object or invalid_schema_name then raise notice 'realtime is not available here'; end $$;
