-- A pretend neighbour app with the same names, in "public" and "private". MATI must not touch any of it.
create schema private; create table private.config (key text, value text); insert into private.config values ('x','theirs');
create table public.profiles (id int, who text); insert into public.profiles values (1,'theirs');
create table public.settings (key text, value text); insert into public.settings values ('money_open','theirs');
create table public.payments (id int); create table public.posts (id int); create table public.messages (id int);
create function public.m_me() returns text language sql as $$ select 'theirs' $$; create function private.me() returns text language sql as $$ select 'theirs' $$;
grant select on public.profiles to authenticated;
create table public.zz_before as select md5(string_agg(x, '|' order by x)) h from (
  select n.nspname||c.relname||c.relkind::text||coalesce(c.relacl::text,'')||c.relrowsecurity::text x from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','private') and c.relname <> 'zz_before'
  union all select n.nspname||p.proname||coalesce(p.proacl::text,'')||md5(p.prosrc) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname in ('public','private')) q;
