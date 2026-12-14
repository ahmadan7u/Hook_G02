create or replace function public._approve_order(p_order uuid, p_by uuid, p_ref text, p_method text)
 returns void
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare v orders%rowtype; r record; prog stamp_programs%rowtype; v_dow int;
begin
  select * into v from orders where id = p_order for update;
  if not found or v.payment_status not in ('awaiting_payment','under_review') then
    raise exception 'not awaiting payment';
  end if;
  update payments set status = 'confirmed', method = coalesce(p_method, method), reference = coalesce(p_ref, reference),
         confirmed_by = p_by, confirmed_at = now()
   where order_id = p_order and status = 'pending';
  update orders set payment_status = 'approved', payment_ref = coalesce(p_ref, payment_ref) where id = p_order;
  update order_stores set status = 'accepted' where order_id = p_order and status = 'new';
  if v.delivery_mode = 'consolidated' then
    insert into deliveries(order_id, status, fee) values (p_order, 'awaiting_courier', v.delivery_total)
      on conflict (order_id) do nothing;
  end if;
  v_dow := extract(dow from (now() at time zone 'Asia/Gaza'))::int;
  for r in select os.store_id, os.subtotal from order_stores os where os.order_id = p_order loop
    select * into prog from stamp_programs where store_id = r.store_id and enabled;
    if found and v_dow = any(prog.days) and r.subtotal >= prog.min_order then
      insert into stamp_balances(customer_id, store_id, stamps) values (v.customer_id, r.store_id, 1)
        on conflict (customer_id, store_id) do update set stamps = stamp_balances.stamps + 1;
      update stamp_balances set rewards = rewards + 1, stamps = stamps - prog.target
       where customer_id = v.customer_id and store_id = r.store_id and stamps >= prog.target;
    end if;
  end loop;
end $function$;

create or replace function public.confirm_payment(p_order_id uuid, p_reference text default null::text)
 returns void
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare v_order orders%rowtype;
begin
  if not public.app_can_review() then raise exception 'admin only'; end if;
  select * into v_order from orders where id = p_order_id for update;
  if not found then raise exception 'order not found'; end if;
  if v_order.payment_status not in ('awaiting_payment','under_review') then raise exception 'not awaiting payment'; end if;
  if v_order.delivery_mode = 'private' and not exists (select 1 from deliveries where order_id = p_order_id and courier_id is not null)
    then raise exception 'choose a courier first'; end if;
  perform _approve_order(p_order_id, auth.uid(), coalesce(upper(trim(p_reference)), v_order.payment_ref), null);
end $function$;
