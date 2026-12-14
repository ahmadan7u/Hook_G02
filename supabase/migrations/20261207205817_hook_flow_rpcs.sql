-- Customer picks a courier bid (private delivery). Finalizes the delivery fee and
-- the order total BEFORE payment, so the customer prepays the full known amount.
create function choose_bid(p_order_id uuid, p_bid_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v_bid delivery_bids%rowtype; v_order orders%rowtype;
begin
  select * into v_order from orders where id = p_order_id;
  if not found or v_order.customer_id <> v_uid then raise exception 'not your order'; end if;
  if v_order.payment_status not in ('awaiting_payment') then raise exception 'order not open for courier choice'; end if;
  select * into v_bid from delivery_bids where id = p_bid_id and order_id = p_order_id and status = 'pending';
  if not found then raise exception 'bid unavailable'; end if;

  update delivery_bids set status = 'declined' where order_id = p_order_id and id <> p_bid_id;
  update delivery_bids set status = 'chosen' where id = p_bid_id;

  insert into deliveries (order_id, courier_id, status, fee, eta_minutes)
  values (p_order_id, v_bid.courier_id, 'courier_assigned', v_bid.price, v_bid.eta_minutes)
  on conflict (order_id) do update set courier_id = excluded.courier_id, fee = excluded.fee,
    eta_minutes = excluded.eta_minutes, status = 'courier_assigned';

  update orders set delivery_total = v_bid.price, total = products_total + v_bid.price where id = p_order_id;
  update payments set amount = v_order.products_total + v_bid.price where order_id = p_order_id and status = 'pending';
end; $$;
-- one delivery per order
create unique index deliveries_order_uniq on deliveries(order_id);

-- Admin confirms a Jawwal Pay payment after verifying it. Reference is unique, so a
-- transaction number can never be reused for two orders.
create function confirm_payment(p_order_id uuid, p_reference text)
returns void language plpgsql security definer set search_path = public as $$
declare v_order orders%rowtype;
begin
  if not is_admin() then raise exception 'admin only'; end if;
  select * into v_order from orders where id = p_order_id;
  if not found then raise exception 'order not found'; end if;
  if v_order.payment_status <> 'awaiting_payment' then raise exception 'not awaiting payment'; end if;

  update payments set status = 'confirmed', reference = p_reference,
    confirmed_by = auth.uid(), confirmed_at = now()
    where order_id = p_order_id and status = 'pending';
  update orders set payment_status = 'approved', payment_ref = p_reference where id = p_order_id;
  update order_stores set status = 'accepted' where order_id = p_order_id and status = 'new';
end; $$;

-- Admin settles an order after delivery: credits each merchant (subtotal - commission)
-- and the courier (delivery fee - platform cut) to their available wallet balance.
create function settle_order(p_order_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_del deliveries%rowtype; r record;
begin
  if not is_admin() then raise exception 'admin only'; end if;
  select * into v_del from deliveries where order_id = p_order_id;
  if not found or v_del.status <> 'delivered' then raise exception 'not delivered yet'; end if;

  for r in select os.id, os.store_id, os.subtotal, os.commission, s.owner_id
           from order_stores os join stores s on s.id = os.store_id
           where os.order_id = p_order_id loop
    if r.owner_id is not null then
      insert into wallets (profile_id, party, available) values (r.owner_id, 'merchant', r.subtotal - r.commission)
        on conflict (profile_id, party) do update set available = wallets.available + (r.subtotal - r.commission);
      insert into wallet_entries (profile_id, party, order_id, amount, kind)
        values (r.owner_id, 'merchant', p_order_id, r.subtotal - r.commission, 'sale');
    end if;
  end loop;

  if v_del.courier_id is not null and v_del.fee is not null then
    insert into wallets (profile_id, party, available) values (v_del.courier_id, 'courier', v_del.fee - v_del.platform_cut)
      on conflict (profile_id, party) do update set available = wallets.available + (v_del.fee - v_del.platform_cut);
    insert into wallet_entries (profile_id, party, order_id, amount, kind)
      values (v_del.courier_id, 'courier', p_order_id, v_del.fee - v_del.platform_cut, 'delivery');
  end if;
end; $$;

revoke execute on function choose_bid(uuid, uuid) from public, anon;
grant execute on function choose_bid(uuid, uuid) to authenticated;
revoke execute on function confirm_payment(uuid, text) from public, anon;
grant execute on function confirm_payment(uuid, text) to authenticated;
revoke execute on function settle_order(uuid) from public, anon;
grant execute on function settle_order(uuid) to authenticated;
