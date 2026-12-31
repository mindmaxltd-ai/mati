set search_path = mati, extensions;
-- Every day at 00:10 in Dhaka: finish notice periods, raise slow-sale questions, clean old codes.
do $$ begin
  create extension if not exists pg_cron;
  perform cron.schedule('mati-daily', '10 18 * * *', 'select mati.m_daily()');
exception when others then raise notice 'pg_cron is not available here: %', sqlerrm;
end $$;
