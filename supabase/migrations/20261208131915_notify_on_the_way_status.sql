create or replace function public._tg_deliveries_notify() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare o record;
begin
  select id, number, customer_id into o from public.orders where id = new.order_id;
  if new.courier_id is not null and old.status = 'awaiting_courier' and new.courier_id is distinct from old.courier_id and new.courier_id is distinct from auth.uid() then
    perform public._notify(new.courier_id, 'job_assigned', 'أُسند إليك توصيل', 'طلب #' || o.number || ' · ربحك ' || public._money(new.fee) || ' ₪', 'k_run', jsonb_build_object('id', o.id), 'job-' || o.id);
  end if;
  if new.status is distinct from old.status then
    if new.status in ('picked_up', 'delivering') and old.status not in ('picked_up', 'delivering') then
      perform public._notify(o.customer_id, 'picked', 'طلبك في الطريق إليك', 'استلم السائق طلب #' || o.number || '.', 'track', jsonb_build_object('id', o.id), 'order-' || o.id);
    elsif new.status = 'delivered' then
      perform public._notify(o.customer_id, 'delivered', 'تم تسليم طلبك', 'طلب #' || o.number || ' · قيّم تجربتك ليتحسن مستوى الخدمة.', 'orders', jsonb_build_object('tab', 'past'), 'order-' || o.id);
    end if;
  end if;
  return new;
exception when others then return new;
end $$;
revoke all on function public._tg_deliveries_notify() from public, anon, authenticated;
