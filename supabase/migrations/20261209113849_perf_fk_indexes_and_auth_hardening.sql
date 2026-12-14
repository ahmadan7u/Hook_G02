create index if not exists addresses_zone_id_idx on public.addresses(zone_id);
create index if not exists conversations_order_id_idx on public.conversations(order_id);
create index if not exists conversations_product_id_idx on public.conversations(product_id);
create index if not exists gift_cards_redeemed_by_idx on public.gift_cards(redeemed_by);
create index if not exists gift_cards_reviewed_by_idx on public.gift_cards(reviewed_by);
create index if not exists messages_sender_id_idx on public.messages(sender_id);
create index if not exists offers_store_id_idx on public.offers(store_id);
create index if not exists order_items_offer_id_idx on public.order_items(offer_id);
create index if not exists order_items_product_id_idx on public.order_items(product_id);
create index if not exists orders_zone_id_idx on public.orders(zone_id);
create index if not exists payments_confirmed_by_idx on public.payments(confirmed_by);
create index if not exists push_subscriptions_profile_id_idx on public.push_subscriptions(profile_id);
create index if not exists refunds_order_store_id_idx on public.refunds(order_store_id);
create index if not exists reviews_customer_id_idx on public.reviews(customer_id);
create index if not exists staff_added_by_idx on public.staff(added_by);
create index if not exists support_messages_sender_id_idx on public.support_messages(sender_id);
create index if not exists support_threads_order_id_idx on public.support_threads(order_id);
create index if not exists wallet_entries_order_id_idx on public.wallet_entries(order_id);

alter policy couriers_read on public.couriers using ((select auth.role()) = 'authenticated');

alter table public.gift_attempts add column if not exists id bigint generated always as identity primary key;

-- anonymous auth users (if anonymous sign-in is ever enabled) never get a Hook profile or role
CREATE OR REPLACE FUNCTION public.handle_new_user()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r user_role;
begin
  if coalesce(new.is_anonymous, false) then return new; end if;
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
end; $function$;
