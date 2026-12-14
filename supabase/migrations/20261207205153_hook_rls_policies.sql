-- PROFILES
create policy profiles_select_own on profiles for select using ((select auth.uid()) = id or is_admin());
create policy profiles_update_own on profiles for update using ((select auth.uid()) = id) with check ((select auth.uid()) = id and role = (select role from profiles where id = (select auth.uid())));
create policy profiles_admin_all on profiles for all using (is_admin()) with check (is_admin());

-- DELIVERY ZONES: everyone reads active, admin manages
create policy zones_read on delivery_zones for select using (is_active or is_admin());
create policy zones_admin on delivery_zones for all using (is_admin()) with check (is_admin());

-- STORES: public read, owner manages own, admin all
create policy stores_read on stores for select using (true);
create policy stores_owner_ins on stores for insert with check ((select auth.uid()) = owner_id);
create policy stores_owner_upd on stores for update using ((select auth.uid()) = owner_id) with check ((select auth.uid()) = owner_id);
create policy stores_admin on stores for all using (is_admin()) with check (is_admin());

-- PRODUCTS: public read, store owner manages, admin all
create policy products_read on products for select using (true);
create policy products_owner on products for all
  using (exists (select 1 from stores s where s.id = products.store_id and s.owner_id = (select auth.uid())))
  with check (exists (select 1 from stores s where s.id = products.store_id and s.owner_id = (select auth.uid())));
create policy products_admin on products for all using (is_admin()) with check (is_admin());

-- OFFERS: public read, store owner manages, admin all
create policy offers_read on offers for select using (true);
create policy offers_owner on offers for all
  using (exists (select 1 from stores s where s.id = offers.store_id and s.owner_id = (select auth.uid())))
  with check (exists (select 1 from stores s where s.id = offers.store_id and s.owner_id = (select auth.uid())));
create policy offers_admin on offers for all using (is_admin()) with check (is_admin());

-- ADDRESSES: owner only
create policy addr_own on addresses for all using ((select auth.uid()) = customer_id) with check ((select auth.uid()) = customer_id);
create policy addr_admin on addresses for select using (is_admin());

-- COURIERS: authenticated read (rating/name), own manage, admin all
create policy couriers_read on couriers for select using (auth.role() = 'authenticated');
create policy couriers_own on couriers for all using ((select auth.uid()) = profile_id) with check ((select auth.uid()) = profile_id);
create policy couriers_admin on couriers for all using (is_admin()) with check (is_admin());

-- ORDERS: customer own, merchant sees orders containing their store, admin
create policy orders_customer on orders for select using ((select auth.uid()) = customer_id);
create policy orders_customer_ins on orders for insert with check ((select auth.uid()) = customer_id);
create policy orders_merchant on orders for select using (exists (
  select 1 from order_stores os join stores s on s.id = os.store_id
  where os.order_id = orders.id and s.owner_id = (select auth.uid())));
create policy orders_courier on orders for select using (exists (
  select 1 from deliveries d where d.order_id = orders.id and d.courier_id = (select auth.uid())));
create policy orders_admin on orders for all using (is_admin()) with check (is_admin());

-- ORDER_STORES: customer via order, merchant own store, admin
create policy os_customer on order_stores for select using (exists (
  select 1 from orders o where o.id = order_stores.order_id and o.customer_id = (select auth.uid())));
create policy os_merchant on order_stores for select using (exists (
  select 1 from stores s where s.id = order_stores.store_id and s.owner_id = (select auth.uid())));
create policy os_merchant_upd on order_stores for update using (exists (
  select 1 from stores s where s.id = order_stores.store_id and s.owner_id = (select auth.uid())))
  with check (exists (select 1 from stores s where s.id = order_stores.store_id and s.owner_id = (select auth.uid())));
create policy os_admin on order_stores for all using (is_admin()) with check (is_admin());

-- ORDER_ITEMS: via order_store visibility
create policy oi_select on order_items for select using (exists (
  select 1 from order_stores os join orders o on o.id = os.order_id
  where os.id = order_items.order_store_id
  and (o.customer_id = (select auth.uid())
       or exists (select 1 from stores s where s.id = os.store_id and s.owner_id = (select auth.uid())))));
create policy oi_admin on order_items for all using (is_admin()) with check (is_admin());

-- DELIVERIES: customer of order, assigned courier, admin
create policy del_customer on deliveries for select using (exists (
  select 1 from orders o where o.id = deliveries.order_id and o.customer_id = (select auth.uid())));
create policy del_courier on deliveries for select using ((select auth.uid()) = courier_id);
create policy del_courier_upd on deliveries for update using ((select auth.uid()) = courier_id) with check ((select auth.uid()) = courier_id);
create policy del_admin on deliveries for all using (is_admin()) with check (is_admin());

-- DELIVERY_BIDS: courier manages own, customer reads bids on their order, admin
create policy bids_courier on delivery_bids for all using ((select auth.uid()) = courier_id) with check ((select auth.uid()) = courier_id);
create policy bids_customer on delivery_bids for select using (exists (
  select 1 from orders o where o.id = delivery_bids.order_id and o.customer_id = (select auth.uid())));
create policy bids_admin on delivery_bids for all using (is_admin()) with check (is_admin());

-- CONVERSATIONS: participants (customer, store owner, courier), admin
create policy conv_parties on conversations for select using (
  (select auth.uid()) = customer_id or (select auth.uid()) = courier_id
  or exists (select 1 from stores s where s.id = conversations.store_id and s.owner_id = (select auth.uid())));
create policy conv_customer_ins on conversations for insert with check ((select auth.uid()) = customer_id);
create policy conv_admin on conversations for all using (is_admin()) with check (is_admin());

-- MESSAGES: visible to conversation participants; sender must be self
create policy msg_select on messages for select using (exists (
  select 1 from conversations c where c.id = messages.conversation_id and (
    c.customer_id = (select auth.uid()) or c.courier_id = (select auth.uid())
    or exists (select 1 from stores s where s.id = c.store_id and s.owner_id = (select auth.uid())) or is_admin())));
create policy msg_insert on messages for insert with check ((select auth.uid()) = sender_id and exists (
  select 1 from conversations c where c.id = messages.conversation_id and c.closed_at is null and (
    c.customer_id = (select auth.uid()) or c.courier_id = (select auth.uid())
    or exists (select 1 from stores s where s.id = c.store_id and s.owner_id = (select auth.uid())))));

-- PAYMENTS: customer reads own, admin confirms
create policy pay_customer on payments for select using (exists (
  select 1 from orders o where o.id = payments.order_id and o.customer_id = (select auth.uid())));
create policy pay_admin on payments for all using (is_admin()) with check (is_admin());

-- WALLETS / ENTRIES / PAYOUTS: owner reads, admin manages
create policy wallet_own on wallets for select using ((select auth.uid()) = profile_id);
create policy wallet_admin on wallets for all using (is_admin()) with check (is_admin());
create policy wentry_own on wallet_entries for select using ((select auth.uid()) = profile_id);
create policy wentry_admin on wallet_entries for all using (is_admin()) with check (is_admin());
create policy payout_own_sel on payout_requests for select using ((select auth.uid()) = profile_id);
create policy payout_own_ins on payout_requests for insert with check ((select auth.uid()) = profile_id);
create policy payout_admin on payout_requests for all using (is_admin()) with check (is_admin());

-- REVIEWS: public read, customer writes own
create policy reviews_read on reviews for select using (true);
create policy reviews_customer on reviews for insert with check ((select auth.uid()) = customer_id);
create policy reviews_admin on reviews for all using (is_admin()) with check (is_admin());
