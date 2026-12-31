do $$ declare a text; b text; begin select h into a from public.zz_before;
  select md5(string_agg(x, '|' order by x)) into b from (
  select n.nspname||c.relname||c.relkind::text||coalesce(c.relacl::text,'')||c.relrowsecurity::text x from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','private') and c.relname <> 'zz_before'
  union all select n.nspname||p.proname||coalesce(p.proacl::text,'')||md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private')) q;
  if a is distinct from b then raise exception 'the other app was changed'; end if;
  if (select who from public.profiles) <> 'theirs' or (select value from public.settings) <> 'theirs' or (select value from private.config) <> 'theirs' then raise exception 'the other app''s data was changed'; end if;
  raise warning 'OTHER APP UNTOUCHED'; end $$;
