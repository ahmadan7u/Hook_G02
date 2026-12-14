-- 1) remove direct writes that bypass server logic
drop policy if exists orders_customer_ins on orders;          -- orders only via place_order()
drop policy if exists conv_customer_ins on conversations;     -- conversations only via open_*_chat()
drop policy if exists reviews_customer on reviews;            -- reviews only via rate_order()
drop policy if exists payout_own_ins on payout_requests;      -- payouts only via request_payout()
drop policy if exists del_courier_upd on deliveries;          -- delivery status only via courier RPCs
drop policy if exists os_merchant_upd on order_stores;        -- store order status only via merchant RPCs
drop policy if exists bids_courier on delivery_bids;          -- bids only via place_bid()
create policy bids_courier_sel on delivery_bids for select using ((select auth.uid()) = courier_id);
create policy bids_courier_del on delivery_bids for delete using ((select auth.uid()) = courier_id and status = 'pending');

-- 2) messages: users may only send text / quick replies (system messages are server-side)
drop policy if exists msg_insert on messages;
create policy msg_insert on messages for insert with check (
  sender_id = (select auth.uid()) and kind in ('text','quick')
  and app_in_conversation(conversation_id)
  and exists (select 1 from conversations c where c.id = messages.conversation_id and c.closed_at is null));

-- 3) stores: owners cannot verify themselves, change commission, ownership or claim the platform layout
create or replace function guard_stores() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if is_admin() then return new; end if;
  if tg_op = 'INSERT' then
    new.owner_id := auth.uid();
    new.owner_type := 'merchant';
    new.is_verified := false;
    new.verify_status := 'pending';
    new.commission_rate := (select commission_rate from platform_settings where id = 1);
    if new.layout = 'supermarket' then new.layout := 'grid'; end if;
  else
    new.owner_id := old.owner_id;
    new.owner_type := old.owner_type;
    new.is_verified := old.is_verified;
    new.commission_rate := old.commission_rate;
    new.created_at := old.created_at;
    if new.layout = 'supermarket' and old.layout <> 'supermarket' then new.layout := old.layout; end if;
    -- re-submitting documents after a rejection puts the store back in the review queue
    if old.verify_status = 'rejected' and (new.reg_doc is distinct from old.reg_doc or new.id_doc is distinct from old.id_doc)
      then new.verify_status := 'pending'; else new.verify_status := old.verify_status; end if;
  end if;
  return new;
end $$;
drop trigger if exists stores_guard on stores;
create trigger stores_guard before insert or update on stores for each row execute function guard_stores();

-- 4) couriers: cannot verify themselves or edit rating / trips
create or replace function guard_couriers() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if is_admin() then return new; end if;
  if tg_op = 'INSERT' then
    new.is_verified := false; new.verify_status := 'pending'; new.rating := 0; new.trips := 0; new.ratings_count := 0;
  else
    new.profile_id := old.profile_id;
    new.is_verified := old.is_verified;
    new.rating := old.rating; new.trips := old.trips; new.ratings_count := old.ratings_count;
    if old.verify_status = 'rejected' and (new.id_doc is distinct from old.id_doc or new.photo_doc is distinct from old.photo_doc)
      then new.verify_status := 'pending'; else new.verify_status := old.verify_status; end if;
    if not old.is_verified then new.is_available := false; end if;   -- unverified couriers stay offline
  end if;
  return new;
end $$;
drop trigger if exists couriers_guard on couriers;
create trigger couriers_guard before insert or update on couriers for each row execute function guard_couriers();

-- 5) offers: the product must belong to the offer's store; price_before is the real price; sane values
create or replace function guard_offers() returns trigger language plpgsql security definer set search_path = public as $$
declare v_prod products%rowtype;
begin
  select * into v_prod from products where id = new.product_id;
  if not found or v_prod.store_id <> new.store_id then raise exception 'product does not belong to this store'; end if;
  new.price_before := v_prod.price;
  if new.kind = 'percent' then
    if new.percent is null or new.percent < 1 or new.percent > 90 then raise exception 'invalid percent'; end if;
    new.offer_price := round(v_prod.price * (1 - new.percent/100), 2);
  else
    if new.offer_price is null or new.offer_price <= 0 or new.offer_price >= v_prod.price then raise exception 'invalid offer price'; end if;
    new.percent := round((1 - new.offer_price / v_prod.price) * 100);
  end if;
  if new.ends_at <= new.starts_at then raise exception 'offer must end after it starts'; end if;
  if tg_op = 'UPDATE' and not is_admin() then new.views := old.views; end if;
  return new;
end $$;
drop trigger if exists offers_guard on offers;
create trigger offers_guard before insert or update on offers for each row execute function guard_offers();

-- 6) products: positive price, non-negative stock
create or replace function guard_products() returns trigger language plpgsql set search_path = public as $$
begin
  if new.price is null or new.price <= 0 then raise exception 'invalid price'; end if;
  if new.stock is not null and new.stock < 0 then raise exception 'invalid stock'; end if;
  return new;
end $$;
drop trigger if exists products_guard on products;
create trigger products_guard before insert or update on products for each row execute function guard_products();

-- 7) trigger functions are never callable as RPC
revoke execute on function guard_stores() from public, anon, authenticated;
revoke execute on function guard_couriers() from public, anon, authenticated;
revoke execute on function guard_offers() from public, anon, authenticated;
revoke execute on function guard_products() from public, anon, authenticated;
