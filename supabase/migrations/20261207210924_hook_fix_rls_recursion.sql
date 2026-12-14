-- is_admin must be callable by the roles that evaluate policies
grant execute on function public.is_admin() to anon, authenticated;

-- SECURITY DEFINER membership helpers: they run as owner and so DO NOT re-trigger
-- RLS on the tables they read, which breaks the cross-table policy recursion.
create or replace function app_owns_store(p_store uuid) returns boolean
language sql security definer stable set search_path=public as $$
  select exists(select 1 from stores where id=p_store and owner_id=auth.uid());$$;
create or replace function app_is_order_customer(p_order uuid) returns boolean
language sql security definer stable set search_path=public as $$
  select exists(select 1 from orders where id=p_order and customer_id=auth.uid());$$;
create or replace function app_order_has_my_store(p_order uuid) returns boolean
language sql security definer stable set search_path=public as $$
  select exists(select 1 from order_stores os join stores s on s.id=os.store_id
                where os.order_id=p_order and s.owner_id=auth.uid());$$;
create or replace function app_is_order_courier(p_order uuid) returns boolean
language sql security definer stable set search_path=public as $$
  select exists(select 1 from deliveries where order_id=p_order and courier_id=auth.uid());$$;
create or replace function app_can_see_order_store(p_os uuid) returns boolean
language sql security definer stable set search_path=public as $$
  select exists(select 1 from order_stores os left join orders o on o.id=os.order_id
                left join stores s on s.id=os.store_id
                where os.id=p_os and (o.customer_id=auth.uid() or s.owner_id=auth.uid()));$$;
create or replace function app_in_conversation(p_conv uuid) returns boolean
language sql security definer stable set search_path=public as $$
  select exists(select 1 from conversations c left join stores s on s.id=c.store_id
                where c.id=p_conv and (c.customer_id=auth.uid() or c.courier_id=auth.uid() or s.owner_id=auth.uid()));$$;
grant execute on function app_owns_store(uuid), app_is_order_customer(uuid), app_order_has_my_store(uuid),
  app_is_order_courier(uuid), app_can_see_order_store(uuid), app_in_conversation(uuid) to anon, authenticated;

-- ORDERS
drop policy orders_customer on orders;
drop policy orders_merchant on orders;
drop policy orders_courier on orders;
create policy orders_customer on orders for select using (customer_id = (select auth.uid()));
create policy orders_merchant on orders for select using (app_order_has_my_store(id));
create policy orders_courier on orders for select using (app_is_order_courier(id));

-- ORDER_STORES
drop policy os_customer on order_stores;
drop policy os_merchant on order_stores;
drop policy os_merchant_upd on order_stores;
create policy os_customer on order_stores for select using (app_is_order_customer(order_id));
create policy os_merchant on order_stores for select using (app_owns_store(store_id));
create policy os_merchant_upd on order_stores for update using (app_owns_store(store_id)) with check (app_owns_store(store_id));

-- ORDER_ITEMS
drop policy oi_select on order_items;
create policy oi_select on order_items for select using (app_can_see_order_store(order_store_id));

-- DELIVERIES
drop policy del_customer on deliveries;
create policy del_customer on deliveries for select using (app_is_order_customer(order_id));

-- DELIVERY_BIDS
drop policy bids_customer on delivery_bids;
create policy bids_customer on delivery_bids for select using (app_is_order_customer(order_id));

-- CONVERSATIONS
drop policy conv_parties on conversations;
create policy conv_parties on conversations for select using (
  customer_id = (select auth.uid()) or courier_id = (select auth.uid()) or app_owns_store(store_id));

-- MESSAGES
drop policy msg_select on messages;
drop policy msg_insert on messages;
create policy msg_select on messages for select using (app_in_conversation(conversation_id) or is_admin());
create policy msg_insert on messages for insert with check (
  sender_id = (select auth.uid()) and app_in_conversation(conversation_id)
  and exists (select 1 from conversations c where c.id = conversation_id and c.closed_at is null));
