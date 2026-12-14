create or replace function public._expire_orders()
 returns integer
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare r record; n int := 0;
begin
  for r in
    with u as (
      update orders set payment_status = 'expired'
       where payment_status = 'awaiting_payment' and pay_by is not null and pay_by < now()
      returning id
    ) select id from u
  loop
    update payments set status = 'failed' where order_id = r.id and status = 'pending';
    update deliveries set status = 'failed' where order_id = r.id and status <> 'failed';
    update order_stores set status = 'cancelled' where order_id = r.id and status = 'new';
    n := n + 1;
  end loop;
  return n;
end $function$;

revoke all on function public._expire_orders() from public, anon, authenticated;
grant execute on function public._expire_orders() to service_role;

select cron.schedule('hook-expire-orders', '*/2 * * * *', 'select public._expire_orders()');
