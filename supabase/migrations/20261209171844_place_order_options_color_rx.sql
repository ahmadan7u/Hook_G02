CREATE OR REPLACE FUNCTION public.place_order(p_cart jsonb, p_address_id uuid, p_delivery_mode delivery_mode)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare
  v_uid uuid := auth.uid(); v_order_id uuid; v_addr addresses%rowtype; v_delivery numeric(10,2) := 0;
  v_products_total numeric(10,2) := 0; item jsonb; v_prod products%rowtype; v_store stores%rowtype;
  v_qty int; v_size text; v_color text; v_rx text; v_unit numeric(10,2); v_offer offers%rowtype; v_has_offer boolean; v_os_id uuid;
  v_free int; grp jsonb; sel jsonb; v_choice jsonb; v_n int; lbl text; v_p numeric; v_delta numeric(10,2); v_opts jsonb;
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
    -- size: must be one the product offers
    v_size := nullif(left(item->>'size', 20), '');
    if jsonb_typeof(v_prod.sizes) = 'array' and jsonb_array_length(v_prod.sizes) > 0 then
      if v_size is null then raise exception 'choose options'; end if;
      if not (v_prod.sizes ? v_size) then raise exception 'option unavailable'; end if;
    else v_size := null; end if;
    -- color: kept only if the product offers it
    v_color := nullif(left(item->>'color', 20), '');
    if v_color is not null and not (jsonb_typeof(v_prod.colors) = 'array' and v_prod.colors ? v_color) then v_color := null; end if;
    if v_prod.stock is not null and v_prod.stock < v_qty then raise exception 'out of stock'; end if;
    -- options with prices, matched by group name and choice label
    v_delta := 0; v_opts := '[]'::jsonb;
    if jsonb_typeof(item->'opts') = 'array' then
      for sel in select * from jsonb_array_elements(item->'opts') loop
        if not exists (select 1 from jsonb_array_elements(v_prod.options) g where g->>'name' = sel->>'g') then
          raise exception 'option unavailable'; end if;
      end loop;
    end if;
    for grp in select * from jsonb_array_elements(v_prod.options) loop
      v_choice := null;
      if jsonb_typeof(item->'opts') = 'array' then
        select s->'c' into v_choice from jsonb_array_elements(item->'opts') s where s->>'g' = grp->>'name' limit 1;
      end if;
      if jsonb_typeof(v_choice) = 'array' then
        select coalesce(jsonb_agg(distinct x), '[]'::jsonb) into v_choice from jsonb_array_elements_text(v_choice) x;
      else v_choice := '[]'::jsonb; end if;
      v_n := jsonb_array_length(v_choice);
      if v_n = 0 and coalesce((grp->>'required')::boolean, false) then raise exception 'choose options'; end if;
      if v_n > 1 and not coalesce((grp->>'multi')::boolean, false) then raise exception 'option unavailable'; end if;
      if v_n > 0 then
        for lbl in select * from jsonb_array_elements_text(v_choice) loop
          v_p := null;
          select (c->>'price')::numeric into v_p from jsonb_array_elements(grp->'choices') c where btrim(c->>'label') = lbl limit 1;
          if v_p is null then raise exception 'option unavailable'; end if;
          v_delta := v_delta + v_p;
        end loop;
        v_opts := v_opts || jsonb_build_array(jsonb_build_object('g', grp->>'name', 'c', v_choice));
      end if;
    end loop;
    -- prescription: medicines that need one must carry a photo the customer uploaded
    v_rx := null;
    if v_prod.rx then
      v_rx := nullif(left(item->>'rx', 200), '');
      if v_rx is null or split_part(v_rx, '/', 1) <> v_uid::text
         or not exists (select 1 from storage.objects where bucket_id = 'rx' and name = v_rx) then
        raise exception 'prescription required'; end if;
    end if;
    v_unit := v_prod.price;
    select * into v_offer from offers where product_id = v_prod.id and now() between starts_at and ends_at
      order by created_at desc limit 1;
    v_has_offer := found;
    if v_has_offer then v_unit := coalesce(v_offer.offer_price, v_unit); end if;
    v_unit := v_unit + v_delta;
    select id into v_os_id from order_stores where order_id = v_order_id and store_id = v_prod.store_id;
    if v_os_id is null then
      insert into order_stores(order_id, store_id, status, subtotal, commission)
      values (v_order_id, v_prod.store_id, 'new', 0, 0) returning id into v_os_id;
    end if;
    insert into order_items(order_store_id, product_id, offer_id, title_snapshot, price_snapshot, qty, size, color, options, rx_path)
    values (v_os_id, v_prod.id, case when v_has_offer then v_offer.id end, v_prod.title, v_unit, v_qty, v_size, v_color, v_opts, v_rx);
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
end $function$;

-- merchant and courier views carry the chosen options, color and prescription
CREATE OR REPLACE FUNCTION public.merchant_orders(p_store uuid)
 RETURNS TABLE(os_id uuid, order_id uuid, number bigint, status order_store_status, subtotal numeric, commission numeric, created_at timestamp with time zone, payment_status order_payment_status, delivery_mode delivery_mode, customer_id uuid, customer_name text, items jsonb, rewards integer, delivery_status delivery_status, courier_name text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select os.id, o.id, o.number, os.status, os.subtotal, os.commission, o.created_at, o.payment_status, o.delivery_mode,
         o.customer_id, coalesce(display_name(o.customer_id),'عميل'),
         (select coalesce(jsonb_agg(jsonb_build_object('id', oi.id, 'title', oi.title_snapshot, 'qty', oi.qty, 'size', oi.size,
                  'color', oi.color, 'options', oi.options, 'rx', oi.rx_path,
                  'price', oi.price_snapshot, 'unavailable', oi.unavailable, 'product_id', oi.product_id) order by oi.title_snapshot), '[]'::jsonb)
            from order_items oi where oi.order_store_id = os.id),
         coalesce((select sb.rewards from stamp_balances sb where sb.customer_id = o.customer_id and sb.store_id = os.store_id), 0),
         d.status, display_name(d.courier_id)
    from order_stores os join orders o on o.id = os.order_id left join deliveries d on d.order_id = o.id
   where os.store_id = p_store and app_owns_store(p_store) and o.payment_status in ('approved','refunded')
   order by o.created_at desc limit 200;
$function$;

CREATE OR REPLACE FUNCTION public.courier_job(p_order uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
                 'items', case when v_mine then (select jsonb_agg(jsonb_build_object('id', oi.id, 'title', oi.title_snapshot, 'qty', oi.qty, 'size', oi.size, 'color', oi.color, 'options', oi.options))
                                                  from order_items oi where oi.order_store_id = os.id and not oi.unavailable) end
               ) order by s.name), '[]'::jsonb)
               from order_stores os join stores s on s.id = os.store_id
               where os.order_id = o.id and os.status not in ('rejected','cancelled')),
    'customer', case when v_mine then jsonb_build_object(
                  'name', coalesce(display_name(o.customer_id), 'العميل'),
                  'address', o.address_snapshot->>'description',
                  'lat', o.address_snapshot->'lat', 'lng', o.address_snapshot->'lng') end);
end $function$;
