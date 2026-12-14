-- Display name: skip the Arabic article "ال" for the initial, keep compound first names (عبد الله، أبو ...)
create or replace function display_name(p uuid) returns text language sql stable security definer set search_path = public as $$
  with n as (select regexp_split_to_array(trim(regexp_replace(coalesce(full_name,''), '\s+', ' ', 'g')), ' ') a from profiles where id = p),
  m as (select a, case when array_length(a,1) >= 2 and a[1] in ('عبد','أبو','ابو','أم','ام') then 2 else 1 end k from n)
  select nullif(trim(array_to_string(a[1:k], ' ') ||
         case when array_length(a,1) > k and a[k+1] <> '' then ' ' || left(regexp_replace(a[k+1], '^ال', ''), 1) || '.' else '' end), '')
  from m;
$$;

-- Guards: apply only to direct client writes (role authenticated/anon). Server functions run as their owner and are trusted.
create or replace function guard_stores() returns trigger language plpgsql set search_path = public as $$
begin
  if current_user not in ('authenticated','anon') or is_admin() then return new; end if;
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
    if old.verify_status = 'rejected' and (new.reg_doc is distinct from old.reg_doc or new.id_doc is distinct from old.id_doc)
      then new.verify_status := 'pending'; else new.verify_status := old.verify_status; end if;
  end if;
  return new;
end $$;

create or replace function guard_couriers() returns trigger language plpgsql set search_path = public as $$
begin
  if current_user not in ('authenticated','anon') or is_admin() then return new; end if;
  if tg_op = 'INSERT' then
    new.is_verified := false; new.verify_status := 'pending'; new.rating := 0; new.trips := 0; new.ratings_count := 0;
  else
    new.profile_id := old.profile_id;
    new.is_verified := old.is_verified;
    new.rating := old.rating; new.trips := old.trips; new.ratings_count := old.ratings_count;
    if old.verify_status = 'rejected' and (new.id_doc is distinct from old.id_doc or new.photo_doc is distinct from old.photo_doc)
      then new.verify_status := 'pending'; else new.verify_status := old.verify_status; end if;
    if not old.is_verified then new.is_available := false; end if;
  end if;
  return new;
end $$;

create or replace function guard_offers() returns trigger language plpgsql set search_path = public as $$
declare v_prod products%rowtype;
begin
  select * into v_prod from products where id = new.product_id;
  if not found or v_prod.store_id <> new.store_id then raise exception 'product does not belong to this store'; end if;
  if tg_op = 'UPDATE' and current_user in ('authenticated','anon') and not is_admin() then new.views := old.views; end if;
  if tg_op = 'UPDATE' and new.kind = old.kind and new.percent is not distinct from old.percent
     and new.offer_price is not distinct from old.offer_price and new.ends_at = old.ends_at and new.starts_at = old.starts_at
     and new.product_id = old.product_id then
    return new;   -- counters / details only: keep the price snapshot taken when the offer was created
  end if;
  new.price_before := v_prod.price;
  if new.kind = 'percent' then
    if new.percent is null or new.percent < 1 or new.percent > 90 then raise exception 'invalid percent'; end if;
    new.offer_price := round(v_prod.price * (1 - new.percent/100), 2);
  else
    if new.offer_price is null or new.offer_price <= 0 or new.offer_price >= v_prod.price then raise exception 'invalid offer price'; end if;
    new.percent := round((1 - new.offer_price / v_prod.price) * 100);
  end if;
  if new.ends_at <= new.starts_at then raise exception 'offer must end after it starts'; end if;
  return new;
end $$;

revoke execute on function guard_stores() from public, anon, authenticated;
revoke execute on function guard_couriers() from public, anon, authenticated;
revoke execute on function guard_offers() from public, anon, authenticated;
