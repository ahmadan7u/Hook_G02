create extension if not exists pg_cron with schema pg_catalog;
grant usage on schema cron to postgres;
select cron.unschedule(jobid) from cron.job where jobname = 'hook-batch-tick';
select cron.schedule('hook-batch-tick', '*/5 * * * *', 'select public._batch_tick()');
