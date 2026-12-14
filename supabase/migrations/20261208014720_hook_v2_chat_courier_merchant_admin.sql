-- ---------- CHAT ----------
create or replace function open_store_chat(p_store uuid, p_product uuid default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v_id uuid;
begin
  if v_uid is null then raise exception 'not authenticated'; end if;
  if not exists (select 1 from stores where id = p_store) then raise exception 'store not found'; end if;
  if app_owns_store(p_store) then raise exception 'this is your own store'; end if;
  if p_product is not null and not exists (select 1 from products where id = p_product and store_id = p_store) then p_product := null; end if;
  select id into v_id from conversations where type = 'store' and customer_id = v_uid and store_id = p_store and closed_at is null
   order by created_at desc limit 1;
  if v_id is null then
    insert into conversations(type, customer_id, store_id, product_id) values ('store', v_uid, p_store, p_product) returning id into v_id;
  elsif p_product is not null then
    update conversations set product_id = p_product where id = v_id;
  end if;
  return v_id;
end $$;

create or replace function open_delivery_chat(p_order uuid) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); o orders%rowtype; d deliveries%rowtype; v_id uuid;
begin
  select * into o from orders where id = p_order;
  if not found then raise exception 'order not found'; end if;
  select * into d from deliveries where order_id = p_order;
  if not found or d.courier_id is null then raise exception 'no courier yet'; end if;
  if v_uid <> o.customer_id and v_uid <> d.courier_id then raise exception 'not your order'; end if;
  select id into v_id from conversations where type = 'delivery' and order_id = p_order limit 1;
  if v_id is null then
    insert into conversations(type, order_id, customer_id, courier_id) values ('delivery', p_order, o.customer_id, d.courier_id)
    returning id into v_id;
  end if;
  return v_id;
end $$;

create or replace function my_conversations()
returns table(id uuid, type conversation_type, order_id uuid, order_number bigint, store_id uuid, store_name text,
              partner_name text, partner_initial text, product_id uuid, product_title text, product_price numeric,
              last_body text, last_at timestamptz, unread int, closed_at timestamptz, i_am text)
language sql stable security definer set search_path = public as $$
  select c.id, c.type, c.order_id, o.number, c.store_id, s.name,
    case when c.customer_id = auth.uid() then (case when c.type = 'store' then s.name else coalesce(display_name(c.courier_id),'السائق') end)
         else coalesce(display_name(c.customer_id),'عميل') end,
    left(case when c.customer_id = auth.uid() then (case when c.type = 'store' then s.name else coalesce(pc.full_name,'س') end)
              else coalesce(pu.full_name,'ع') end, 1),
    c.product_id, p.title, p.price, lm.body, lm.created_at,
    (select count(*)::int from messages m where m.conversation_id = c.id and m.sender_id <> auth.uid() and m.read_at is null),
    c.closed_at,
    case when c.customer_id = auth.uid() then 'customer' when c.courier_id = auth.uid() then 'courier' else 'store' end
  from conversations c
  left join stores s on s.id = c.store_id
  left join orders o on o.id = c.order_id
  left join products p on p.id = c.product_id
  left join profiles pc on pc.id = c.courier_id
  left join profiles pu on pu.id = c.customer_id
  left join lateral (select m.body, m.created_at from messages m where m.conversation_id = c.id order by m.created_at desc limit 1) lm on true
  where c.customer_id = auth.uid() or c.courier_id = auth.uid() or app_owns_store(c.store_id)
  order by coalesce(lm.created_at, c.created_at) desc
  limit 100;
$$;

create or replace function mark_read(p_conv uuid) returns void
language sql security definer set search_path = public as $$
  update messages set read_at = now()
   where conversation_id = p_conv and sender_id <> auth.uid() and read_at is null and app_in_conversation(p_conv);
$$;

-- ---------- COURIER ----------
create or replace function place_bid(p_order_id uuid, p_price numeric, p_eta integer) returns void
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid();
begin
  if not exists (select 1 from couriers where profile_id = v_uid and is_verified) then raise exception 'courier not verified'; end if;
  if p_price is null or p_price <= 0 or p_price > 500 then raise exception 'invalid price'; end if;
  if p_eta is not null and (p_eta < 5 or p_eta > 240) then raise exception 'invalid eta'; end if;
  if not exists (select 1 from orders where id = p_order_id and delivery_mode = 'private' and payment_status = 'awaiting_payment')
    then raise exception 'order not open for bids'; end if;
  if exists (select 1 from delivery_bids where order_id = p_order_id and status = 'chosen') then raise exception 'a courier was already chosen'; end if;
  insert into delivery_bids(order_id, courier_id, price, eta_minutes, status) values (p_order_id, v_uid, p_price, p_eta, 'pending')
  on conflict (order_id, courier_id) do update set price = excluded.price, eta_minutes = excluded.eta_minutes, status = 'pending', created_at = now();
end $$;

create or replace function courier_feed()
returns table(kind text, order_id uuid, number bigint, area text, stores text, items int, products_total numeric,
              fee numeric, my_bid numeric, bids int, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  with me as (select 1 from couriers where profile_id = auth.uid() and is_verified),
  base as (
    select 'bid'::text as kind, o.id as order_id, o.number, coalesce(z.name,'غير محدد') as area, o.products_total,
           null::numeric as fee,
           (select b.price from delivery_bids b where b.order_id = o.id and b.courier_id = auth.uid() and b.status = 'pending') as my_bid,
           (select count(*)::int from delivery_bids b where b.order_id = o.id and b.status = 'pending') as bids,
           o.created_at
      from orders o left join delivery_zones z on z.id = o.zone_id
     where exists (select 1 from me) and o.delivery_mode = 'private' and o.payment_status = 'awaiting_payment'
       and o.created_at > now() - interval '1 day'
       and not exists (select 1 from delivery_bids b where b.order_id = o.id and b.status = 'chosen')
    union all
    select 'batch', o.id, o.number, coalesce(z.name,'غير محدد'), o.products_total, d.fee, null, 0, o.created_at
      from deliveries d join orders o on o.id = d.order_id left join delivery_zones z on z.id = o.zone_id
     where exists (select 1 from me) and d.courier_id is null and d.status = 'awaiting_courier' and o.payment_status = 'approved'
       and (z.id is null or (now() at time zone 'Asia/Gaza')::time >= z.batch_time
            or z.released_on = (now() at time zone 'Asia/Gaza')::date))
  select b.kind, b.order_id, b.number, b.area,
         (select string_agg(s.name, ' + ' order by s.name) from order_stores os join stores s on s.id = os.store_id
           where os.order_id = b.order_id and os.status not in ('rejected','cancelled')),
         (select coalesce(sum(oi.qty),0)::int from order_items oi join order_stores os on os.id = oi.order_store_id
           where os.order_id = b.order_id and not oi.unavailable),
         b.products_total, b.fee, b.my_bid, b.bids, b.created_at
    from base b order by b.created_at desc limit 60;
$$;

create or replace function courier_job(p_order uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); o orders%rowtype; d deliveries%rowtype; z delivery_zones%rowtype; v_mine boolean;
begin
  if not exists (select 1 from couriers where profile_id = v_uid) then raise exception 'not a courier'; end if;
  select * into o from orders where id = p_order;
  if not found then raise exception 'order not found'; end if;
  select * into d from deliveries where order_id = p_order;
  select * into z from delivery_zones where id = o.zone_id;
  v_mine := coalesce(d.courier_id = v_uid, false);
  if not (v_mine or (o.delivery_mode = 'private' and o.payment_status = 'awaiting_payment')
          or (d.status = 'awaiting_courier' and d.courier_id is null and o.payment_status = 'approved'))
    then raise exception 'job not available'; end if;
  return jsonb_build_object(
    'order_id', o.id, 'number', o.number, 'mode', o.delivery_mode, 'payment_status', o.payment_status,
    'area', coalesce(z.name, 'غير محدد'), 'fee', d.fee, 'status', d.status, 'mine', v_mine,
    'products_total', o.products_total, 'eta', d.eta_minutes,
    'my_bid', (select price from delivery_bids where order_id = p_order and courier_id = v_uid and status = 'pending'),
    'stores', (select coalesce(jsonb_agg(jsonb_build_object(
                 'os_id', os.id, 'name', s.name, 'category', s.category, 'area', s.area, 'address', s.address,
                 'lat', s.lat, 'lng', s.lng, 'status', os.status,
                 'count', (select coalesce(sum(qty),0) from order_items oi where oi.order_store_id = os.id and not oi.unavailable),
                 'items', case when v_mine then (select jsonb_agg(jsonb_build_object('id', oi.id, 'title', oi.title_snapshot, 'qty', oi.qty, 'size', oi.size))
                                                  from order_items oi where oi.order_store_id = os.id and not oi.unavailable) end
               ) order by s.name), '[]'::jsonb)
               from order_stores os join stores s on s.id = os.store_id
               where os.order_id = o.id and os.status not in ('rejected','cancelled')),
    'customer', case when v_mine then jsonb_build_object(
                  'name', coalesce(display_name(o.customer_id), 'العميل'),
                  'address', o.address_snapshot->>'description',
                  'lat', o.address_snapshot->'lat', 'lng', o.address_snapshot->'lng') end);
end $$;

create or replace function accept_delivery(p_order uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid();
begin
  if not exists (select 1 from couriers where profile_id = v_uid and is_verified) then raise exception 'courier not verified'; end if;
  update deliveries d set courier_id = v_uid, status = 'courier_assigned'
    from orders o left join delivery_zones z on z.id = o.zone_id
   where d.order_id = p_order and o.id = d.order_id and d.courier_id is null and d.status = 'awaiting_courier'
     and o.payment_status = 'approved'
     and (z.id is null or (now() at time zone 'Asia/Gaza')::time >= z.batch_time
          or z.released_on = (now() at time zone 'Asia/Gaza')::date);
  if not found then raise exception 'job no longer available'; end if;
end $$;

create or replace function courier_pickup(p_os uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); os order_stores%rowtype; o orders%rowtype;
begin
  select * into os from order_stores where id = p_os for update;
  if not found then raise exception 'not found'; end if;
  select * into o from orders where id = os.order_id;
  if not exists (select 1 from deliveries where order_id = o.id and courier_id = v_uid) then raise exception 'not your delivery'; end if;
  if o.payment_status <> 'approved' then raise exception 'order not approved'; end if;
  if os.status <> 'ready' then raise exception 'store not ready yet'; end if;
  update order_stores set status = 'picked_up' where id = p_os;
  update deliveries set status = case when exists (select 1 from order_stores where order_id = o.id and status not in ('picked_up','rejected','cancelled'))
                                      then 'picked_up'::delivery_status else 'delivering'::delivery_status end
   where order_id = o.id;
end $$;

create or replace function advance_delivery(p_order uuid, p_status delivery_status) returns void
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); d deliveries%rowtype; o orders%rowtype;
begin
  select * into d from deliveries where order_id = p_order for update;
  if not found or d.courier_id is distinct from v_uid then raise exception 'not your delivery'; end if;
  select * into o from orders where id = p_order;
  if o.payment_status <> 'approved' then raise exception 'order not approved'; end if;
  if p_status = 'at_store' and d.status = 'courier_assigned' then
    update deliveries set status = 'at_store' where id = d.id;
  elsif p_status = 'delivered' and d.status in ('picked_up','delivering') then
    if exists (select 1 from order_stores where order_id = p_order and status not in ('picked_up','rejected','cancelled'))
      then raise exception 'collect from every store first'; end if;
    update deliveries set status = 'delivered' where id = d.id;
    update couriers set trips = trips + 1 where profile_id = v_uid;
    update conversations set closed_at = now() where order_id = p_order and closed_at is null;
    perform _settle_order(p_order);
  else
    raise exception 'invalid step';
  end if;
end $$;

-- ---------- MERCHANT ----------
create or replace function merchant_set_status(p_os uuid, p_status order_store_status) returns void
language plpgsql security definer set search_path = public as $$
declare os order_stores%rowtype;
begin
  select * into os from order_stores where id = p_os for update;
  if not found or not app_owns_store(os.store_id) then raise exception 'not your store'; end if;
  if not exists (select 1 from orders where id = os.order_id and payment_status = 'approved') then raise exception 'order not approved'; end if;
  if not ((os.status = 'accepted' and p_status in ('preparing','ready')) or (os.status = 'preparing' and p_status = 'ready'))
    then raise exception 'invalid step'; end if;
  update order_stores set status = p_status where id = p_os;
end $$;

create or replace function mark_items_unavailable(p_os uuid, p_items uuid[], p_reason text default null) returns uuid
language plpgsql security definer set search_path = public as $$
declare os order_stores%rowtype; o orders%rowtype; v_amount numeric(10,2); v_titles text; v_id uuid;
begin
  select * into os from order_stores where id = p_os for update;
  if not found or not app_owns_store(os.store_id) then raise exception 'not your store'; end if;
  select * into o from orders where id = os.order_id for update;
  if o.payment_status <> 'approved' then raise exception 'order not approved'; end if;
  if os.status not in ('accepted','preparing','ready') then raise exception 'too late to change this order'; end if;
  select sum(price_snapshot * qty), string_agg(title_snapshot, '، ') into v_amount, v_titles
    from order_items where order_store_id = p_os and id = any(p_items) and not unavailable;
  if coalesce(v_amount,0) <= 0 then raise exception 'no items selected'; end if;
  update order_items set unavailable = true where order_store_id = p_os and id = any(p_items);
  update order_stores x set subtotal = x.subtotal - v_amount,
         commission = case when x.commission = 0 then 0 else round((x.subtotal - v_amount) * s.commission_rate / 100, 2) end
    from stores s where s.id = x.store_id and x.id = p_os;
  if not exists (select 1 from order_items where order_store_id = p_os and not unavailable) then
    update order_stores set status = 'rejected' where id = p_os;
  end if;
  if not exists (select 1 from order_stores where order_id = o.id and status not in ('rejected','cancelled')) then
    v_amount := v_amount + o.delivery_total;
    update deliveries set status = 'failed' where order_id = o.id;
    update orders set payment_status = 'refunded' where id = o.id;
  end if;
  insert into refunds(order_id, order_store_id, customer_id, amount, reason, items)
  values (o.id, p_os, o.customer_id, v_amount, left(coalesce(nullif(trim(p_reason),''),'نفد المنتج'),200), v_titles)
  returning id into v_id;
  return v_id;
end $$;

create or replace function redeem_reward(p_customer uuid, p_store uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not app_owns_store(p_store) then raise exception 'not your store'; end if;
  update stamp_balances set rewards = rewards - 1 where customer_id = p_customer and store_id = p_store and rewards > 0;
  if not found then raise exception 'no reward to redeem'; end if;
end $$;

create or replace function merchant_orders(p_store uuid)
returns table(os_id uuid, order_id uuid, number bigint, status order_store_status, subtotal numeric, commission numeric,
              created_at timestamptz, payment_status order_payment_status, delivery_mode delivery_mode,
              customer_id uuid, customer_name text, items jsonb, rewards int, delivery_status delivery_status, courier_name text)
language sql stable security definer set search_path = public as $$
  select os.id, o.id, o.number, os.status, os.subtotal, os.commission, o.created_at, o.payment_status, o.delivery_mode,
         o.customer_id, coalesce(display_name(o.customer_id),'عميل'),
         (select coalesce(jsonb_agg(jsonb_build_object('id', oi.id, 'title', oi.title_snapshot, 'qty', oi.qty, 'size', oi.size,
                  'price', oi.price_snapshot, 'unavailable', oi.unavailable, 'product_id', oi.product_id) order by oi.title_snapshot), '[]'::jsonb)
            from order_items oi where oi.order_store_id = os.id),
         coalesce((select sb.rewards from stamp_balances sb where sb.customer_id = o.customer_id and sb.store_id = os.store_id), 0),
         d.status, display_name(d.courier_id)
    from order_stores os join orders o on o.id = os.order_id left join deliveries d on d.order_id = o.id
   where os.store_id = p_store and app_owns_store(p_store) and o.payment_status in ('approved','refunded')
   order by o.created_at desc limit 200;
$$;

-- ---------- ADMIN ----------
create or replace function admin_verify_store(p_store uuid, p_ok boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'admin only'; end if;
  update stores set is_verified = p_ok, verify_status = case when p_ok then 'verified' else 'rejected' end where id = p_store;
end $$;

create or replace function admin_verify_courier(p_courier uuid, p_ok boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'admin only'; end if;
  update couriers set is_verified = p_ok, verify_status = case when p_ok then 'verified' else 'rejected' end,
         is_available = case when p_ok then is_available else false end
   where profile_id = p_courier;
end $$;

create or replace function admin_assign_courier(p_order uuid, p_courier uuid, p_fee numeric default null) returns void
language plpgsql security definer set search_path = public as $$
declare o orders%rowtype;
begin
  if not is_admin() then raise exception 'admin only'; end if;
  if not exists (select 1 from couriers where profile_id = p_courier and is_verified) then raise exception 'courier not verified'; end if;
  select * into o from orders where id = p_order;
  if o.delivery_mode = 'private' and o.payment_status = 'awaiting_payment' then
    if p_fee is null or p_fee <= 0 then raise exception 'fee required'; end if;
    insert into delivery_bids(order_id, courier_id, price, status) values (p_order, p_courier, p_fee, 'pending')
    on conflict (order_id, courier_id) do update set price = excluded.price, status = 'pending', created_at = now();
  else
    update deliveries set courier_id = p_courier, status = 'courier_assigned', fee = coalesce(p_fee, fee)
     where order_id = p_order and courier_id is null and status = 'awaiting_courier';
    if not found then raise exception 'nothing to assign'; end if;
  end if;
end $$;

create or replace function release_batch(p_zone uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'admin only'; end if;
  update delivery_zones set released_on = (now() at time zone 'Asia/Gaza')::date where id = p_zone;
end $$;

create or replace function admin_payout(p_id uuid, p_paid boolean) returns void
language plpgsql security definer set search_path = public as $$
declare r payout_requests%rowtype;
begin
  if not is_admin() then raise exception 'admin only'; end if;
  select * into r from payout_requests where id = p_id and status = 'requested' for update;
  if not found then raise exception 'request not open'; end if;
  if p_paid then
    update payout_requests set status = 'paid' where id = p_id;
  else
    update payout_requests set status = 'rejected' where id = p_id;
    update wallets set available = available + r.amount where profile_id = r.profile_id and party = r.party;
    insert into wallet_entries(profile_id, party, amount, kind) values (r.profile_id, r.party, r.amount, 'payout_return');
  end if;
end $$;

create or replace function admin_complete_refund(p_refund uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'admin only'; end if;
  update refunds set status = 'done', done_at = now() where id = p_refund and status = 'pending';
  if not found then raise exception 'refund not pending'; end if;
end $$;

create or replace function admin_set_commission(p_rate numeric, p_free_days int default null, p_delivery_cut numeric default null) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'admin only'; end if;
  update platform_settings set commission_rate = p_rate, free_days = coalesce(p_free_days, free_days),
         delivery_cut = coalesce(p_delivery_cut, delivery_cut), updated_at = now() where id = 1;
  update stores set commission_rate = p_rate where owner_type = 'merchant';
end $$;

create or replace function ensure_platform_store() returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if not is_admin() then raise exception 'admin only'; end if;
  select id into v_id from stores where owner_type = 'platform' order by created_at limit 1;
  if v_id is null then
    insert into stores(owner_id, owner_type, name, category, layout, is_verified, verify_status, commission_rate)
    values (auth.uid(), 'platform', 'سوبرماركت Hook', 'سوبرماركت', 'supermarket', true, 'verified', 0) returning id into v_id;
  end if;
  return v_id;
end $$;

create or replace function admin_summary() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'admin only'; end if;
  return jsonb_build_object(
    'merchants_balance', (select coalesce(sum(available),0) from wallets where party = 'merchant'),
    'couriers_balance', (select coalesce(sum(available),0) from wallets where party = 'courier'),
    'commission_month', (select coalesce(sum(os.commission),0) from order_stores os join orders o on o.id = os.order_id
                          where o.payment_status = 'approved' and o.created_at >= date_trunc('month', now())),
    'payments_review', (select count(*) from orders where payment_status = 'under_review'),
    'payouts_open', (select count(*) from payout_requests where status = 'requested'),
    'refunds_pending', (select count(*) from refunds where status = 'pending'),
    'stores_pending', (select count(*) from stores where verify_status = 'pending' and owner_type = 'merchant'),
    'couriers_pending', (select count(*) from couriers where verify_status = 'pending' and submitted_at is not null));
end $$;

create or replace function settle_order(p_order_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'admin only'; end if;
  if not exists (select 1 from deliveries where order_id = p_order_id and status = 'delivered') then raise exception 'not delivered yet'; end if;
  perform _settle_order(p_order_id);
end $$;

-- ---------- permissions ----------
do $$ declare f text; begin
  foreach f in array array[
    'open_store_chat(uuid, uuid)','open_delivery_chat(uuid)','my_conversations()','mark_read(uuid)',
    'place_bid(uuid, numeric, integer)','courier_feed()','courier_job(uuid)','accept_delivery(uuid)','courier_pickup(uuid)',
    'advance_delivery(uuid, delivery_status)','merchant_set_status(uuid, order_store_status)',
    'mark_items_unavailable(uuid, uuid[], text)','redeem_reward(uuid, uuid)','merchant_orders(uuid)',
    'admin_verify_store(uuid, boolean)','admin_verify_courier(uuid, boolean)','admin_assign_courier(uuid, uuid, numeric)',
    'release_batch(uuid)','admin_payout(uuid, boolean)','admin_complete_refund(uuid)',
    'admin_set_commission(numeric, integer, numeric)','ensure_platform_store()','admin_summary()','settle_order(uuid)',
    'open_delivery_jobs()','get_or_create_conversation(conversation_type, uuid, uuid, uuid)']
  loop
    execute format('revoke execute on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
end $$;
