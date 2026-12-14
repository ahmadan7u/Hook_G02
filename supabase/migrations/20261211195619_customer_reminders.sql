create or replace function public._reminders() returns integer
language plpgsql security definer set search_path to 'public','pg_temp' as $$
declare r record; n int := 0;
begin
  -- 1) payment window closing (last 10 minutes of the 30-minute window)
  for r in
    select o.id, o.number, o.customer_id from orders o
     where o.payment_status = 'awaiting_payment' and o.pay_by is not null
       and o.pay_by > now() and o.pay_by <= now() + interval '10 minutes'
       and exists (select 1 from deliveries d where d.order_id = o.id and d.courier_id is not null)
       and not exists (select 1 from notifications x where x.tag = 'rem-pay-' || o.id)
  loop
    perform _notify(r.customer_id, 'remind_pay', 'أكمل الدفع لتأكيد طلبك',
      'طلب #' || r.number || ' · باقي أقل من 10 دقائق قبل إلغائه تلقائياً.',
      'track', jsonb_build_object('id', r.id), 'rem-pay-' || r.id);
    n := n + 1;
  end loop;

  -- 2) delivery offers waiting for the customer's choice for 10+ minutes
  for r in
    select o.id, o.number, o.customer_id, count(b.id) c from orders o
      join delivery_bids b on b.order_id = o.id and b.status = 'pending'
     where o.payment_status = 'awaiting_payment'
       and not exists (select 1 from delivery_bids c2 where c2.order_id = o.id and c2.status = 'chosen')
       and not exists (select 1 from notifications x where x.tag = 'rem-bids-' || o.id)
     group by o.id, o.number, o.customer_id
    having min(b.created_at) < now() - interval '10 minutes' and min(b.created_at) > now() - interval '6 hours'
  loop
    perform _notify(r.customer_id, 'remind_bids', 'عروض التوصيل بانتظارك',
      'طلب #' || r.number || ' · وصلك ' || r.c || ' عرض، اختر واحداً ليبدأ التجهيز.',
      'bids', jsonb_build_object('id', r.id), 'rem-bids-' || r.id);
    n := n + 1;
  end loop;

  -- 3) rate the order 1 hour after delivery (within 48 hours), once
  for r in
    select o.id, o.number, o.customer_id from notifications d
      join orders o on o.id::text = substring(d.tag from 7) and o.customer_id = d.profile_id
     where d.kind = 'delivered' and d.tag like 'order-%'
       and d.created_at < now() - interval '1 hour' and d.created_at > now() - interval '48 hours'
       and exists (select 1 from order_stores os where os.order_id = o.id
                    and not exists (select 1 from reviews rv where rv.order_store_id = os.id))
       and not exists (select 1 from notifications x where x.tag = 'rem-rate-' || o.id)
  loop
    perform _notify(r.customer_id, 'remind_rate', 'كيف كانت تجربتك؟',
      'طلب #' || r.number || ' · قيّم المتجر بلمسة واحدة، رأيك يساعد غيرك.',
      'orders', jsonb_build_object('tab', 'past'), 'rem-rate-' || r.id);
    n := n + 1;
  end loop;
  return n;
end $$;

revoke all on function public._reminders() from public, anon, authenticated;

select cron.schedule('hook-reminders', '*/5 * * * *', 'select public._reminders()');
