-- Owner email becomes admin automatically; couriers may self-register (pending
-- verification); role whitelist now includes courier.
create or replace function handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare r user_role;
begin
  if lower(new.email) = 'ahmad3nono@gmail.com' then r := 'admin';
  elsif new.raw_user_meta_data->>'role' in ('customer','merchant','courier')
    then r := (new.raw_user_meta_data->>'role')::user_role;
  else r := 'customer'; end if;
  insert into public.profiles (id, role, full_name, phone)
  values (new.id, r, coalesce(new.raw_user_meta_data->>'full_name',''), new.raw_user_meta_data->>'phone');
  if r = 'courier' then
    insert into public.couriers (profile_id, is_available, is_verified) values (new.id, false, false)
    on conflict (profile_id) do nothing;
  end if;
  return new;
end; $$;

-- if the owner already registered, promote now
update profiles set role='admin'
 where id in (select id from auth.users where lower(email)='ahmad3nono@gmail.com');

-- Courier browses open private-delivery jobs (orders awaiting a courier, no chosen bid yet)
create function open_delivery_jobs()
returns table(order_id uuid, area text, items integer, products_total numeric, created_at timestamptz)
language sql security definer stable set search_path = public as $$
  select o.id,
         coalesce(z.name, o.address_snapshot->>'description', 'غير محدد'),
         (select count(*)::int from order_items oi join order_stores os on os.id=oi.order_store_id where os.order_id=o.id),
         o.products_total, o.created_at
  from orders o left join delivery_zones z on z.id = o.zone_id
  where o.delivery_mode='private' and o.payment_status='awaiting_payment'
    and exists (select 1 from couriers c where c.profile_id = auth.uid())
    and not exists (select 1 from delivery_bids b where b.order_id=o.id and b.status='chosen')
  order by o.created_at desc limit 50;
$$;
revoke execute on function open_delivery_jobs() from public, anon;
grant execute on function open_delivery_jobs() to authenticated;

-- Courier submits/updates a bid on an open job
create function place_bid(p_order_id uuid, p_price numeric, p_eta integer)
returns void language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid();
begin
  if not exists (select 1 from couriers where profile_id=v_uid) then raise exception 'not a courier'; end if;
  if p_price is null or p_price <= 0 then raise exception 'invalid price'; end if;
  if not exists (select 1 from orders where id=p_order_id and delivery_mode='private' and payment_status='awaiting_payment')
    then raise exception 'order not open for bids'; end if;
  if exists (select 1 from delivery_bids where order_id=p_order_id and status='chosen')
    then raise exception 'a courier was already chosen'; end if;
  insert into delivery_bids (order_id, courier_id, price, eta_minutes, status)
  values (p_order_id, v_uid, p_price, p_eta, 'pending')
  on conflict (order_id, courier_id) do update set price=excluded.price, eta_minutes=excluded.eta_minutes, status='pending';
end; $$;
revoke execute on function place_bid(uuid, numeric, integer) from public, anon;
grant execute on function place_bid(uuid, numeric, integer) to authenticated;
