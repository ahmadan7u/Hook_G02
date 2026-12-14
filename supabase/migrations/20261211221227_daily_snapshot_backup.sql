create schema if not exists backup;
revoke all on schema backup from public, anon, authenticated;

-- Daily copy of every public table into backup.<table>_<YYYYMMDD>; keeps the last 7 days.
-- Not exposed by the API (schema not in PostgREST, no grants). Restore = copy rows back from a snapshot table.
create or replace function public._daily_backup() returns integer
language plpgsql security definer set search_path to 'public','pg_temp' as $$
declare t record; n int := 0; d text := to_char(now() at time zone 'Asia/Jerusalem', 'YYYYMMDD');
begin
  for t in select tablename from pg_tables where schemaname = 'public' order by tablename loop
    if to_regclass(format('backup.%I', t.tablename || '_' || d)) is null then
      execute format('create table backup.%I as table public.%I', t.tablename || '_' || d, t.tablename);
      execute format('revoke all on backup.%I from public, anon, authenticated', t.tablename || '_' || d);
      n := n + 1;
    end if;
  end loop;
  for t in select tablename from pg_tables
            where schemaname = 'backup' and tablename ~ '_\d{8}$'
              and to_date(right(tablename, 8), 'YYYYMMDD') < (now() at time zone 'Asia/Jerusalem')::date - 7 loop
    execute format('drop table backup.%I', t.tablename);
  end loop;
  return n;
end $$;
revoke all on function public._daily_backup() from public, anon, authenticated;

select cron.schedule('hook-daily-backup', '17 1 * * *', 'select public._daily_backup()');
