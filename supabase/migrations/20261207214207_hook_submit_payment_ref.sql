-- Customer submits their Jawwal Pay transaction number; order moves to under_review
-- for the admin to verify. The unique index on payments.reference stops a number
-- from being used for two orders.
create function submit_payment_ref(p_order_id uuid, p_reference text)
returns void language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v_order orders%rowtype;
begin
  if coalesce(trim(p_reference),'') = '' then raise exception 'reference required'; end if;
  select * into v_order from orders where id = p_order_id;
  if not found or v_order.customer_id <> v_uid then raise exception 'not your order'; end if;
  if v_order.payment_status not in ('awaiting_payment','under_review') then raise exception 'order not awaiting payment'; end if;
  update payments set reference = p_reference where order_id = p_order_id and status = 'pending';
  update orders set payment_status = 'under_review', payment_ref = p_reference where id = p_order_id;
end; $$;
revoke execute on function submit_payment_ref(uuid, text) from public, anon;
grant execute on function submit_payment_ref(uuid, text) to authenticated;

-- Admin confirm now accepts an order that is awaiting_payment OR under_review,
-- and keeps the reference the customer already submitted when none is passed.
create or replace function confirm_payment(p_order_id uuid, p_reference text default null)
returns void language plpgsql security definer set search_path = public as $$
declare v_order orders%rowtype; v_ref text;
begin
  if not is_admin() then raise exception 'admin only'; end if;
  select * into v_order from orders where id = p_order_id;
  if not found then raise exception 'order not found'; end if;
  if v_order.payment_status not in ('awaiting_payment','under_review') then raise exception 'not awaiting payment'; end if;
  v_ref := coalesce(p_reference, v_order.payment_ref);
  update payments set status = 'confirmed', reference = coalesce(v_ref, reference),
    confirmed_by = auth.uid(), confirmed_at = now()
    where order_id = p_order_id and status = 'pending';
  update orders set payment_status = 'approved', payment_ref = v_ref where id = p_order_id;
  update order_stores set status = 'accepted' where order_id = p_order_id and status = 'new';
end; $$;
revoke execute on function confirm_payment(uuid, text) from public, anon;
grant execute on function confirm_payment(uuid, text) to authenticated;
