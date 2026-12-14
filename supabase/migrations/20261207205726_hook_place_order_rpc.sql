-- place_order: builds an order server-side from a cart of {product_id, qty, size}.
-- Prices, offer discounts, commission and delivery fee are ALL computed here from
-- stored data; nothing about price is trusted from the client.
create function place_order(
  p_cart jsonb,          -- [{"product_id":uuid,"qty":int,"size":text}]
  p_address_id uuid,
  p_delivery_mode delivery_mode
) returns uuid
language plpgsql security definer set search_path = public as $$
declare
  v_uid uuid := auth.uid();
  v_order_id uuid;
  v_addr addresses%rowtype;
  v_zone_fee numeric(10,2) := 0;
  v_delivery numeric(10,2) := 0;
  v_products_total numeric(10,2) := 0;
  item jsonb;
  v_prod products%rowtype;
  v_qty int;
  v_size text;
  v_unit numeric(10,2);
  v_offer offers%rowtype;
  v_os_id uuid;
  v_store uuid;
begin
  if v_uid is null then raise exception 'not authenticated'; end if;
  if p_cart is null or jsonb_array_length(p_cart) = 0 then raise exception 'empty cart'; end if;

  select * into v_addr from addresses where id = p_address_id and customer_id = v_uid;
  if not found then raise exception 'address not found'; end if;

  -- delivery fee from the zone (consolidated); private fee is set later by courier bids
  if p_delivery_mode = 'consolidated' and v_addr.zone_id is not null then
    select consolidated_fee into v_zone_fee from delivery_zones where id = v_addr.zone_id;
    v_delivery := coalesce(v_zone_fee,0);
  end if;

  insert into orders (customer_id, address_snapshot, zone_id, delivery_mode, payment_status, products_total, delivery_total, total)
  values (v_uid, to_jsonb(v_addr), v_addr.zone_id, p_delivery_mode, 'awaiting_payment', 0, v_delivery, 0)
  returning id into v_order_id;

  -- group items by store into order_stores
  for item in select * from jsonb_array_elements(p_cart) loop
    select * into v_prod from products where id = (item->>'product_id')::uuid and is_active = true;
    if not found then raise exception 'product unavailable'; end if;
    v_qty := greatest(1, coalesce((item->>'qty')::int, 1));
    v_size := item->>'size';
    if v_prod.stock is not null and v_prod.stock < v_qty then raise exception 'out of stock'; end if;

    -- unit price = active offer price if any, else product price (server-decided)
    v_unit := v_prod.price;
    select * into v_offer from offers
      where product_id = v_prod.id and now() between starts_at and ends_at
      order by created_at desc limit 1;
    if found then
      if v_offer.kind = 'price' and v_offer.offer_price is not null then v_unit := v_offer.offer_price;
      elsif v_offer.kind = 'percent' and v_offer.percent is not null then v_unit := round(v_prod.price * (1 - v_offer.percent/100), 2);
      end if;
    end if;

    -- find or create the order_store row for this product's store
    select id into v_os_id from order_stores where order_id = v_order_id and store_id = v_prod.store_id;
    if v_os_id is null then
      insert into order_stores (order_id, store_id, status, subtotal, commission)
      values (v_order_id, v_prod.store_id, 'new', 0, 0) returning id into v_os_id;
    end if;

    insert into order_items (order_store_id, product_id, offer_id, title_snapshot, price_snapshot, qty, size)
    values (v_os_id, v_prod.id, case when found then v_offer.id else null end, v_prod.title, v_unit, v_qty, v_size);

    update order_stores set subtotal = subtotal + (v_unit * v_qty) where id = v_os_id;
    v_products_total := v_products_total + (v_unit * v_qty);
  end loop;

  -- commission per store from each store's rate
  update order_stores os set commission = round(os.subtotal * s.commission_rate/100, 2)
    from stores s where s.id = os.store_id and os.order_id = v_order_id;

  update orders set products_total = v_products_total, total = v_products_total + v_delivery
    where id = v_order_id;

  -- payment row the customer must fulfil
  insert into payments (order_id, method, status, amount)
  values (v_order_id, 'jawwal_pay', 'pending', v_products_total + v_delivery);

  return v_order_id;
end; $$;

revoke execute on function place_order(jsonb, uuid, delivery_mode) from public, anon;
grant execute on function place_order(jsonb, uuid, delivery_mode) to authenticated;
