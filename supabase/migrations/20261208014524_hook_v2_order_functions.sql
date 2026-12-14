create or replace function display_name(p uuid) returns text language sql stable security definer set search_path = public as $$
  select nullif(trim(split_part(trim(full_name),' ',1) ||
         case when split_part(trim(full_name),' ',2) <> '' then ' ' || left(split_part(trim(full_name),' ',2),1) || '.' else '' end),'')
  from profiles where id = p;
$$;

create or replace function _settle_order(p_order uuid) returns void language plpgsql security definer set search_path = public as $$
declare v orders%rowtype; v_del deliveries%rowtype; r record; v_cut numeric(10,2); v_net numeric(10,2);
begin
  select * into v from orders where id = p_order for update;
  if not found or v.settled_at is not null then return; end if;
  for r in select os.subtotal, os.commission, s.owner_id
           from order_stores os join stores s on s.id = os.store_id
           where os.order_id = p_order and os.status <> 'rejected' and os.subtotal > 0 loop
    v_net := r.subtotal - r.commission;
    if r.owner_id is not null and v_net > 0 then
      insert into wallets(profile_id, party, available) values (r.owner_id, 'merchant', v_net)
        on conflict (profile_id, party) do update set available = wallets.available + excluded.available;
      insert into wallet_entries(profile_id, party, order_id, amount, kind) values (r.owner_id, 'merchant', p_order, v_net, 'sale');
    end if;
  end loop;
  select * into v_del from deliveries where order_id = p_order;
  if found and v_del.courier_id is not null and coalesce(v_del.fee,0) > 0 then
    v_cut := round(v_del.fee * (select delivery_cut from platform_settings where id = 1) / 100, 2);
    update deliveries set platform_cut = v_cut where id = v_del.id;
    insert into wallets(profile_id, party, available) values (v_del.courier_id, 'courier', v_del.fee - v_cut)
      on conflict (profile_id, party) do update set available = wallets.available + excluded.available;
    insert into wallet_entries(profile_id, party, order_id, amount, kind) values (v_del.courier_id, 'courier', p_order, v_del.fee - v_cut, 'delivery');
  end if;
  update orders set settled_at = now() where id = p_order;
end $$;

create or replace function _approve_order(p_order uuid, p_by uuid, p_ref text, p_method text) returns void
language plpgsql security definer set search_path = public as $$
declare v orders%rowtype; r record; prog stamp_programs%rowtype; v_dow int;
begin
  select * into v from orders where id = p_order for update;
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
end $$;

create or replace function place_order(p_cart jsonb, p_address_id uuid, p_delivery_mode delivery_mode) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid(); v_order_id uuid; v_addr addresses%rowtype; v_delivery numeric(10,2) := 0;
  v_products_total numeric(10,2) := 0; item jsonb; v_prod products%rowtype; v_store stores%rowtype;
  v_qty int; v_size text; v_unit numeric(10,2); v_offer offers%rowtype; v_has_offer boolean; v_os_id uuid;
  v_free int;
begin
  if v_uid is null then raise exception 'not authenticated'; end if;
  if p_cart is null or jsonb_typeof(p_cart) <> 'array' or jsonb_array_length(p_cart) = 0 then raise exception 'empty cart'; end if;
  if jsonb_array_length(p_cart) > 60 then raise exception 'cart too large'; end if;
  select * into v_addr from addresses where id = p_address_id and customer_id = v_uid;
  if not found then raise exception 'address not found'; end if;
  if p_delivery_mode = 'consolidated' then
    if v_addr.zone_id is null then raise exception 'zone required for consolidated delivery'; end if;
    select consolidated_fee into v_delivery from delivery_zones where id = v_addr.zone_id and is_active;
    if not found then raise exception 'zone unavailable'; end if;
  end if;
  insert into orders(customer_id, address_snapshot, zone_id, delivery_mode, payment_status, products_total, delivery_total, total, pay_by)
  values (v_uid, to_jsonb(v_addr), v_addr.zone_id, p_delivery_mode, 'awaiting_payment', 0, v_delivery, 0,
          case when p_delivery_mode = 'consolidated' then now() + interval '30 minutes' end)
  returning id into v_order_id;
  for item in select * from jsonb_array_elements(p_cart) loop
    select * into v_prod from products where id = (item->>'product_id')::uuid and is_active;
    if not found then raise exception 'product unavailable'; end if;
    select * into v_store from stores where id = v_prod.store_id;
    if not v_store.is_verified then raise exception 'store not verified'; end if;
    v_qty := least(greatest(1, coalesce((item->>'qty')::int, 1)), 99);
    v_size := nullif(left(item->>'size', 20), '');
    if v_prod.stock is not null and v_prod.stock < v_qty then raise exception 'out of stock'; end if;
    v_unit := v_prod.price;
    select * into v_offer from offers where product_id = v_prod.id and now() between starts_at and ends_at
      order by created_at desc limit 1;
    v_has_offer := found;
    if v_has_offer then v_unit := coalesce(v_offer.offer_price, v_unit); end if;
    select id into v_os_id from order_stores where order_id = v_order_id and store_id = v_prod.store_id;
    if v_os_id is null then
      insert into order_stores(order_id, store_id, status, subtotal, commission)
      values (v_order_id, v_prod.store_id, 'new', 0, 0) returning id into v_os_id;
    end if;
    insert into order_items(order_store_id, product_id, offer_id, title_snapshot, price_snapshot, qty, size)
    values (v_os_id, v_prod.id, case when v_has_offer then v_offer.id end, v_prod.title, v_unit, v_qty, v_size);
    update order_stores set subtotal = subtotal + v_unit * v_qty where id = v_os_id;
    v_products_total := v_products_total + v_unit * v_qty;
  end loop;
  select free_days into v_free from platform_settings where id = 1;
  update order_stores os set commission =
         case when s.owner_type = 'platform' or s.created_at > now() - make_interval(days => coalesce(v_free,0)) then 0
              else round(os.subtotal * s.commission_rate / 100, 2) end
    from stores s where s.id = os.store_id and os.order_id = v_order_id;
  update orders set products_total = v_products_total, total = v_products_total + v_delivery where id = v_order_id;
  insert into payments(order_id, method, status, amount) values (v_order_id, 'jawwal_pay', 'pending', v_products_total + v_delivery);
  return v_order_id;
end $$;

create or replace function choose_bid(p_order_id uuid, p_bid_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v_bid delivery_bids%rowtype; v_order orders%rowtype;
begin
  select * into v_order from orders where id = p_order_id for update;
  if not found or v_order.customer_id <> v_uid then raise exception 'not your order'; end if;
  if v_order.payment_status <> 'awaiting_payment' then raise exception 'order not open for courier choice'; end if;
  select * into v_bid from delivery_bids where id = p_bid_id and order_id = p_order_id and status = 'pending';
  if not found then raise exception 'bid unavailable'; end if;
  update delivery_bids set status = 'declined' where order_id = p_order_id and id <> p_bid_id;
  update delivery_bids set status = 'chosen' where id = p_bid_id;
  insert into deliveries(order_id, courier_id, status, fee, eta_minutes)
  values (p_order_id, v_bid.courier_id, 'courier_assigned', v_bid.price, v_bid.eta_minutes)
  on conflict (order_id) do update set courier_id = excluded.courier_id, fee = excluded.fee,
     eta_minutes = excluded.eta_minutes, status = 'courier_assigned';
  update orders set delivery_total = v_bid.price, total = products_total + v_bid.price, pay_by = now() + interval '30 minutes'
   where id = p_order_id;
  update payments set amount = v_order.products_total + v_bid.price where order_id = p_order_id and status = 'pending';
end $$;

create or replace function submit_payment_ref(p_order_id uuid, p_reference text) returns void
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v_order orders%rowtype; v_ref text := upper(trim(coalesce(p_reference,'')));
begin
  if v_ref = '' or length(v_ref) > 40 then raise exception 'reference required'; end if;
  select * into v_order from orders where id = p_order_id for update;
  if not found or v_order.customer_id <> v_uid then raise exception 'not your order'; end if;
  if v_order.payment_status not in ('awaiting_payment','under_review') then raise exception 'order not awaiting payment'; end if;
  if v_order.delivery_mode = 'private' and not exists (select 1 from deliveries where order_id = p_order_id and courier_id is not null)
    then raise exception 'choose a courier first'; end if;
  if v_order.payment_status = 'awaiting_payment' and v_order.pay_by is not null and v_order.pay_by < now() then
    update orders set payment_status = 'expired' where id = p_order_id;
    update deliveries set status = 'failed' where order_id = p_order_id;
    raise exception 'payment window expired';
  end if;
  update payments set reference = v_ref where order_id = p_order_id and status = 'pending';
  update orders set payment_status = 'under_review', payment_ref = v_ref where id = p_order_id;
end $$;

create or replace function confirm_payment(p_order_id uuid, p_reference text default null) returns void
language plpgsql security definer set search_path = public as $$
declare v_order orders%rowtype;
begin
  if not is_admin() then raise exception 'admin only'; end if;
  select * into v_order from orders where id = p_order_id;
  if not found then raise exception 'order not found'; end if;
  if v_order.payment_status not in ('awaiting_payment','under_review') then raise exception 'not awaiting payment'; end if;
  if v_order.delivery_mode = 'private' and not exists (select 1 from deliveries where order_id = p_order_id and courier_id is not null)
    then raise exception 'choose a courier first'; end if;
  perform _approve_order(p_order_id, auth.uid(), coalesce(upper(trim(p_reference)), v_order.payment_ref), null);
end $$;

create or replace function reject_payment(p_order_id uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not is_admin() then raise exception 'admin only'; end if;
  update orders set payment_status = 'rejected' where id = p_order_id and payment_status in ('awaiting_payment','under_review');
  if not found then raise exception 'not awaiting payment'; end if;
  update payments set status = 'failed' where order_id = p_order_id and status = 'pending';
  update deliveries set status = 'failed' where order_id = p_order_id;
  update order_stores set status = 'cancelled' where order_id = p_order_id;
end $$;

create or replace function pay_with_credit(p_order_id uuid) returns void
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v orders%rowtype; v_bal numeric(10,2);
begin
  select * into v from orders where id = p_order_id for update;
  if not found or v.customer_id <> v_uid then raise exception 'not your order'; end if;
  if v.payment_status <> 'awaiting_payment' then raise exception 'order not awaiting payment'; end if;
  if v.delivery_mode = 'private' and not exists (select 1 from deliveries where order_id = p_order_id and courier_id is not null)
    then raise exception 'choose a courier first'; end if;
  if v.pay_by is not null and v.pay_by < now() then raise exception 'payment window expired'; end if;
  select available into v_bal from wallets where profile_id = v_uid and party = 'customer' for update;
  if coalesce(v_bal,0) < v.total then raise exception 'insufficient credit'; end if;
  update wallets set available = available - v.total where profile_id = v_uid and party = 'customer';
  insert into wallet_entries(profile_id, party, order_id, amount, kind) values (v_uid, 'customer', p_order_id, -v.total, 'order_payment');
  perform _approve_order(p_order_id, v_uid, 'HOOK-' || v.number, 'hook_credit');
end $$;

create or replace function order_bids(p_order_id uuid)
returns table(bid_id uuid, courier_name text, initial text, rating numeric, trips int, price numeric, eta_minutes int, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select b.id, coalesce(display_name(b.courier_id),'سائق'), left(coalesce(p.full_name,'س'),1),
         coalesce(c.rating,0), coalesce(c.trips,0), b.price, b.eta_minutes, b.created_at
  from delivery_bids b join profiles p on p.id = b.courier_id left join couriers c on c.profile_id = b.courier_id
  where b.order_id = p_order_id and b.status = 'pending' and (app_is_order_customer(p_order_id) or is_admin())
  order by b.price, b.created_at;
$$;

create or replace function rate_order(p_order_id uuid, p_rating int, p_text text default null) returns void
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v orders%rowtype; v_del deliveries%rowtype; n int;
begin
  if p_rating is null or p_rating < 1 or p_rating > 5 then raise exception 'invalid rating'; end if;
  select * into v from orders where id = p_order_id;
  if not found or v.customer_id <> v_uid then raise exception 'not your order'; end if;
  select * into v_del from deliveries where order_id = p_order_id;
  if not found or v_del.status <> 'delivered' then raise exception 'not delivered yet'; end if;
  insert into reviews(order_store_id, customer_id, rating, text, store_id)
  select os.id, v_uid, p_rating, left(p_text, 500), os.store_id from order_stores os
   where os.order_id = p_order_id and os.status <> 'rejected'
  on conflict (order_store_id, customer_id) do nothing;
  get diagnostics n = row_count;
  if n > 0 and v_del.courier_id is not null then
    update couriers set rating = round(((rating * ratings_count) + p_rating)::numeric / (ratings_count + 1), 1),
                        ratings_count = ratings_count + 1
     where profile_id = v_del.courier_id;
  end if;
end $$;

create or replace function choose_refund_method(p_refund_id uuid, p_method refund_method) returns void
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); r refunds%rowtype;
begin
  select * into r from refunds where id = p_refund_id for update;
  if not found or r.customer_id <> v_uid then raise exception 'not your refund'; end if;
  if r.status <> 'awaiting_choice' then raise exception 'refund already handled'; end if;
  if p_method = 'credit' then
    insert into wallets(profile_id, party, available) values (v_uid, 'customer', r.amount)
      on conflict (profile_id, party) do update set available = wallets.available + excluded.available;
    insert into wallet_entries(profile_id, party, order_id, amount, kind) values (v_uid, 'customer', r.order_id, r.amount, 'refund');
    update refunds set method = 'credit', status = 'done', done_at = now() where id = p_refund_id;
  else
    update refunds set method = 'jawwal_pay', status = 'pending' where id = p_refund_id;
  end if;
end $$;

create or replace function request_payout(p_party wallet_party, p_amount numeric) returns void
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v_bal numeric(10,2);
begin
  if p_party not in ('merchant','courier') then raise exception 'invalid wallet'; end if;
  if p_amount is null or p_amount <= 0 then raise exception 'invalid amount'; end if;
  select available into v_bal from wallets where profile_id = v_uid and party = p_party for update;
  if coalesce(v_bal,0) < p_amount then raise exception 'insufficient balance'; end if;
  update wallets set available = available - p_amount where profile_id = v_uid and party = p_party;
  insert into payout_requests(profile_id, party, amount, status) values (v_uid, p_party, p_amount, 'requested');
  insert into wallet_entries(profile_id, party, amount, kind) values (v_uid, p_party, -p_amount, 'payout');
end $$;

create or replace function bump_offer_view(p_offer_id uuid) returns void
language sql security definer set search_path = public as $$
  update offers set views = views + 1 where id = p_offer_id and now() between starts_at and ends_at;
$$;

create or replace function open_my_store(p_name text, p_category text, p_layout store_layout default 'grid') returns uuid
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v_role user_role; v_id uuid;
begin
  if v_uid is null then raise exception 'not authenticated'; end if;
  if coalesce(trim(p_name),'') = '' then raise exception 'store name required'; end if;
  select role into v_role from profiles where id = v_uid;
  if v_role not in ('customer','merchant') then raise exception 'not allowed for this account'; end if;
  if exists (select 1 from stores where owner_id = v_uid) then raise exception 'you already have a store'; end if;
  insert into stores(owner_id, owner_type, name, category, layout, is_verified, verify_status, commission_rate)
  values (v_uid, 'merchant', left(trim(p_name),60), nullif(left(trim(p_category),40),''),
          case when p_layout = 'supermarket' then 'grid'::store_layout else p_layout end, false, 'pending',
          (select commission_rate from platform_settings where id = 1))
  returning id into v_id;
  update profiles set role = 'merchant' where id = v_uid and role = 'customer';
  return v_id;
end $$;

revoke execute on function _settle_order(uuid) from public, anon, authenticated;
revoke execute on function _approve_order(uuid, uuid, text, text) from public, anon, authenticated;
revoke execute on function display_name(uuid) from public, anon;
revoke execute on function place_order(jsonb, uuid, delivery_mode) from public, anon;
revoke execute on function choose_bid(uuid, uuid) from public, anon;
revoke execute on function submit_payment_ref(uuid, text) from public, anon;
revoke execute on function confirm_payment(uuid, text) from public, anon;
revoke execute on function reject_payment(uuid) from public, anon;
revoke execute on function pay_with_credit(uuid) from public, anon;
revoke execute on function order_bids(uuid) from public, anon;
revoke execute on function rate_order(uuid, int, text) from public, anon;
revoke execute on function choose_refund_method(uuid, refund_method) from public, anon;
revoke execute on function request_payout(wallet_party, numeric) from public, anon;
revoke execute on function open_my_store(text, text, store_layout) from public, anon;
grant execute on function display_name(uuid), place_order(jsonb, uuid, delivery_mode), choose_bid(uuid, uuid),
  submit_payment_ref(uuid, text), confirm_payment(uuid, text), reject_payment(uuid), pay_with_credit(uuid),
  order_bids(uuid), rate_order(uuid, int, text), choose_refund_method(uuid, refund_method),
  request_payout(wallet_party, numeric), open_my_store(text, text, store_layout) to authenticated;
grant execute on function bump_offer_view(uuid) to anon, authenticated;
