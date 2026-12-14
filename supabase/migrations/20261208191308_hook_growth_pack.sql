-- Hook growth pack: support settings, payment reviewers, gift cards, quick prices, store-for-merchant
alter table public.platform_settings add column if not exists support_whatsapp text, add column if not exists confirm_hours text;

create or replace function public._notify_admins(p_kind text, p_title text, p_body text, p_route text, p_params jsonb default '{}'::jsonb, p_tag text default null)
returns void language plpgsql security definer set search_path to 'public','pg_temp' as $$
begin
  perform public._notify(id, p_kind, p_title, p_body, p_route, p_params, p_tag) from public.profiles where role = 'admin';
end $$;

create table if not exists public.staff(
  profile_id uuid primary key references public.profiles(id) on delete cascade,
  can_review_payments boolean not null default true,
  added_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now());
alter table public.staff enable row level security;
create policy staff_admin on public.staff for all using (public.is_admin()) with check (public.is_admin());
create policy staff_own on public.staff for select using (profile_id = (select auth.uid()));

create or replace function public.app_can_review() returns boolean language sql stable security definer set search_path to 'public' as $$
  select public.is_admin() or exists(select 1 from public.staff where profile_id = auth.uid() and can_review_payments) $$;

create or replace function public._notify_reviewers(p_kind text, p_title text, p_body text, p_params jsonb default '{}'::jsonb, p_tag text default null)
returns void language plpgsql security definer set search_path to 'public','pg_temp' as $$
begin
  perform public._notify(s.profile_id, p_kind, p_title, p_body, 'rv_pay', p_params, p_tag)
     from public.staff s join public.profiles p on p.id = s.profile_id
    where s.can_review_payments and p.role <> 'admin';
end $$;

create or replace function public.admin_reviewers() returns table(profile_id uuid, full_name text, email text, phone text, created_at timestamptz)
language plpgsql stable security definer set search_path to 'public' as $$
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  return query select s.profile_id, p.full_name, u.email::text, p.phone, s.created_at
    from public.staff s join public.profiles p on p.id = s.profile_id join auth.users u on u.id = s.profile_id
   where s.can_review_payments order by s.created_at;
end $$;

create or replace function public.admin_set_reviewer(p_email text, p_on boolean) returns text
language plpgsql security definer set search_path to 'public' as $$
declare v_uid uuid; v_name text; v_role user_role;
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  select id into v_uid from auth.users where lower(email) = lower(trim(coalesce(p_email,'')));
  if v_uid is null then raise exception 'no such user'; end if;
  select full_name, role into v_name, v_role from public.profiles where id = v_uid;
  if p_on then
    if v_role = 'admin' then raise exception 'already admin'; end if;
    insert into public.staff(profile_id, added_by) values (v_uid, auth.uid())
      on conflict (profile_id) do update set can_review_payments = true;
    perform public._notify(v_uid, 'staff_added', 'أصبحت مراجع دفعات في Hook', 'تصلك الدفعات الجديدة لتتحقق منها وتعتمدها.', 'rv_pay', '{}'::jsonb, 'staff');
  else
    update public.staff set can_review_payments = false where profile_id = v_uid;
  end if;
  return v_name;
end $$;

create or replace function public.confirm_payment(p_order_id uuid, p_reference text default null::text) returns void
language plpgsql security definer set search_path to 'public' as $$
declare v_order orders%rowtype;
begin
  if not public.app_can_review() then raise exception 'admin only'; end if;
  select * into v_order from orders where id = p_order_id;
  if not found then raise exception 'order not found'; end if;
  if v_order.payment_status not in ('awaiting_payment','under_review') then raise exception 'not awaiting payment'; end if;
  if v_order.delivery_mode = 'private' and not exists (select 1 from deliveries where order_id = p_order_id and courier_id is not null)
    then raise exception 'choose a courier first'; end if;
  perform _approve_order(p_order_id, auth.uid(), coalesce(upper(trim(p_reference)), v_order.payment_ref), null);
end $$;

create or replace function public.reject_payment(p_order_id uuid) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  if not public.app_can_review() then raise exception 'admin only'; end if;
  update orders set payment_status = 'rejected' where id = p_order_id and payment_status in ('awaiting_payment','under_review');
  if not found then raise exception 'not awaiting payment'; end if;
  update payments set status = 'failed' where order_id = p_order_id and status = 'pending';
  update deliveries set status = 'failed' where order_id = p_order_id;
  update order_stores set status = 'cancelled' where order_id = p_order_id;
end $$;

create table if not exists public.gift_cards(
  id uuid primary key default gen_random_uuid(),
  number bigint generated by default as identity (start with 101) unique,
  buyer_id uuid not null references public.profiles(id) on delete cascade,
  amount numeric(10,2) not null check (amount >= 10 and amount <= 500),
  to_name text check (char_length(to_name) <= 40),
  message text check (char_length(message) <= 140),
  status text not null default 'awaiting_payment' check (status in ('awaiting_payment','under_review','active','redeemed','rejected')),
  payment_ref text,
  code text,
  reviewed_by uuid references public.profiles(id) on delete set null,
  reviewed_at timestamptz,
  redeemed_by uuid references public.profiles(id) on delete set null,
  redeemed_at timestamptz,
  created_at timestamptz not null default now());
create unique index if not exists gift_cards_ref_idx on public.gift_cards(payment_ref) where payment_ref is not null;
create unique index if not exists gift_cards_code_idx on public.gift_cards(code) where code is not null;
create index if not exists gift_cards_buyer_idx on public.gift_cards(buyer_id, created_at desc);
alter table public.gift_cards enable row level security;
create policy gift_admin on public.gift_cards for all using (public.is_admin()) with check (public.is_admin());
create policy gift_own on public.gift_cards for select using (buyer_id = (select auth.uid()) or redeemed_by = (select auth.uid()));

create table if not exists public.gift_attempts(
  profile_id uuid not null references public.profiles(id) on delete cascade,
  at timestamptz not null default now());
create index if not exists gift_attempts_idx on public.gift_attempts(profile_id, at desc);
alter table public.gift_attempts enable row level security;
create policy gift_attempts_admin on public.gift_attempts for all using (public.is_admin()) with check (public.is_admin());

create or replace function public.gift_buy(p_amount numeric, p_to_name text default null, p_message text default null) returns uuid
language plpgsql security definer set search_path to 'public' as $$
declare v_uid uuid := auth.uid(); v_id uuid; v_amt numeric(10,2) := round(coalesce(p_amount,0), 2);
begin
  if v_uid is null then raise exception 'not authenticated'; end if;
  if v_amt < 10 or v_amt > 500 then raise exception 'invalid gift amount'; end if;
  if (select count(*) from gift_cards where buyer_id = v_uid and status in ('awaiting_payment','under_review')) >= 3 then
    raise exception 'too many pending gifts'; end if;
  insert into gift_cards(buyer_id, amount, to_name, message)
  values (v_uid, v_amt, nullif(left(trim(coalesce(p_to_name,'')),40),''), nullif(left(trim(coalesce(p_message,'')),140),''))
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.gift_submit_ref(p_card uuid, p_reference text) returns void
language plpgsql security definer set search_path to 'public' as $$
declare v_uid uuid := auth.uid(); g gift_cards%rowtype; v_ref text := upper(trim(coalesce(p_reference,'')));
begin
  if v_ref = '' or length(v_ref) > 40 then raise exception 'reference required'; end if;
  perform pg_advisory_xact_lock(hashtext('payref:' || v_ref));
  select * into g from gift_cards where id = p_card for update;
  if not found or g.buyer_id <> v_uid then raise exception 'not your gift'; end if;
  if g.status not in ('awaiting_payment','under_review') then raise exception 'gift not awaiting payment'; end if;
  if exists (select 1 from orders where payment_ref = v_ref) or exists (select 1 from payments where reference = v_ref)
     or exists (select 1 from gift_cards where payment_ref = v_ref and id <> p_card) then
    raise exception 'reference already used'; end if;
  update gift_cards set payment_ref = v_ref, status = 'under_review' where id = p_card;
end $$;

create or replace function public.gift_review(p_card uuid, p_ok boolean) returns text
language plpgsql security definer set search_path to 'public' as $$
declare g gift_cards%rowtype; v_code text; a text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; b bytea; i int;
begin
  if not public.app_can_review() then raise exception 'admin only'; end if;
  select * into g from gift_cards where id = p_card for update;
  if not found then raise exception 'gift not found'; end if;
  if g.status <> 'under_review' then raise exception 'gift not awaiting review'; end if;
  if not p_ok then
    update gift_cards set status = 'rejected', reviewed_by = auth.uid(), reviewed_at = now() where id = p_card;
    perform _notify(g.buyer_id, 'gift_rejected', 'لم نتمكن من تأكيد دفعة البطاقة', 'بطاقة #' || g.number || ' · تأكد من رقم العملية أو تواصل معنا.', 'gifts', '{}'::jsonb, 'gift-' || g.id);
    return null;
  end if;
  loop
    b := extensions.gen_random_bytes(12); v_code := '';
    for i in 0..11 loop v_code := v_code || substr(a, (get_byte(b, i) % 32) + 1, 1); end loop;
    exit when not exists (select 1 from gift_cards where code = v_code);
  end loop;
  update gift_cards set status = 'active', code = v_code, reviewed_by = auth.uid(), reviewed_at = now() where id = p_card;
  perform _notify(g.buyer_id, 'gift_ready', 'بطاقة الهدية جاهزة', 'بطاقة ' || _money(g.amount) || ' ₪ · أرسلها لمن تحب الآن.', 'gifts', '{}'::jsonb, 'gift-' || g.id);
  return v_code;
end $$;

create or replace function public.gift_redeem(p_code text) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare v_uid uuid := auth.uid(); v_code text := upper(regexp_replace(coalesce(p_code,''), '[^A-Za-z0-9]', '', 'g')); g gift_cards%rowtype; v_found boolean;
begin
  if v_uid is null then raise exception 'not authenticated'; end if;
  if (select count(*) from gift_attempts where profile_id = v_uid and at > now() - interval '1 hour') >= 6 then
    raise exception 'too many attempts'; end if;
  select * into g from gift_cards where code = v_code for update;
  v_found := found;
  if not v_found or g.status <> 'active' then
    insert into gift_attempts(profile_id) values (v_uid);
    return jsonb_build_object('ok', false, 'reason', case when v_found and g.status = 'redeemed' then 'used' else 'invalid' end);
  end if;
  insert into wallets(profile_id, party, available) values (v_uid, 'customer', g.amount)
    on conflict (profile_id, party) do update set available = wallets.available + excluded.available;
  insert into wallet_entries(profile_id, party, order_id, amount, kind) values (v_uid, 'customer', null, g.amount, 'gift_card');
  update gift_cards set status = 'redeemed', redeemed_by = v_uid, redeemed_at = now() where id = g.id;
  if g.buyer_id <> v_uid then
    perform _notify(g.buyer_id, 'gift_used', 'وصلت هديتك', display_name(v_uid) || ' استخدم بطاقة ' || _money(g.amount) || ' ₪.', 'gifts', '{}'::jsonb, 'gift-' || g.id);
  end if;
  return jsonb_build_object('ok', true, 'amount', g.amount);
end $$;

create or replace function public._tg_gift_notify() returns trigger
language plpgsql security definer set search_path to 'public','pg_temp' as $$
declare b text;
begin
  if new.status is distinct from old.status and new.status = 'under_review' then
    b := 'بطاقة #' || new.number || ' · ' || public._money(new.amount) || ' ₪ · رقم العملية ' || coalesce(new.payment_ref, '—');
    perform public._notify_admins('gift_review', 'دفعة بطاقة هدية', b, 'a_pay', '{}'::jsonb, 'pay-review');
    perform public._notify_reviewers('gift_review', 'دفعة بطاقة هدية', b, '{}'::jsonb, 'pay-review');
  end if;
  return new;
exception when others then return new;
end $$;
create trigger gift_cards_notify after update on public.gift_cards for each row execute function public._tg_gift_notify();

create or replace function public.submit_payment_ref(p_order_id uuid, p_reference text) returns void
language plpgsql security definer set search_path to 'public' as $$
declare v_uid uuid := auth.uid(); v_order orders%rowtype; v_ref text := upper(trim(coalesce(p_reference,'')));
begin
  if v_ref = '' or length(v_ref) > 40 then raise exception 'reference required'; end if;
  perform pg_advisory_xact_lock(hashtext('payref:' || v_ref));
  select * into v_order from orders where id = p_order_id for update;
  if not found or v_order.customer_id <> v_uid then raise exception 'not your order'; end if;
  if v_order.payment_status not in ('awaiting_payment','under_review') then raise exception 'order not awaiting payment'; end if;
  if v_order.delivery_mode = 'private' and not exists (select 1 from deliveries where order_id = p_order_id and courier_id is not null)
    then raise exception 'choose a courier first'; end if;
  if v_order.payment_status = 'awaiting_payment' and v_order.pay_by is not null and v_order.pay_by < now() then
    update orders set payment_status = 'expired' where id = p_order_id;
    update deliveries set status = 'failed' where order_id = p_order_id;
    raise exception 'payment window expired';
  end if;
  if exists (select 1 from gift_cards where payment_ref = v_ref)
     or exists (select 1 from orders where payment_ref = v_ref and id <> p_order_id)
     or exists (select 1 from payments where reference = v_ref and order_id <> p_order_id) then
    raise exception 'reference already used'; end if;
  update payments set reference = v_ref where order_id = p_order_id and status = 'pending';
  update orders set payment_status = 'under_review', payment_ref = v_ref where id = p_order_id;
end $$;

create or replace function public._tg_orders_pay_notify() returns trigger
language plpgsql security definer set search_path to 'public','pg_temp' as $$
declare r record; num text := '#' || new.number; b text;
begin
  if new.payment_status is distinct from old.payment_status then
    if new.payment_status = 'under_review' then
      b := 'طلب ' || num || ' · ' || public._money(new.total) || ' ₪ · رقم العملية ' || coalesce(new.payment_ref, '—');
      perform public._notify_admins('pay_review', 'دفعة بانتظار المراجعة', b, 'a_pay', '{}'::jsonb, 'pay-review');
      perform public._notify_reviewers('pay_review', 'دفعة بانتظار المراجعة', b, '{}'::jsonb, 'pay-review');
    elsif new.payment_status = 'approved' then
      perform public._notify(new.customer_id, 'pay_ok', 'اعتمدنا دفعتك', 'طلبك ' || num || ' قيد التجهيز الآن.', 'track', jsonb_build_object('id', new.id), 'order-' || new.id);
      for r in select os.id os_id, s.owner_id, os.subtotal from public.order_stores os join public.stores s on s.id = os.store_id where os.order_id = new.id loop
        perform public._notify(r.owner_id, 'new_order', 'طلب جديد ' || num, public._money(r.subtotal) || ' ₪ · ابدأ التجهيز الآن', 'm_order', jsonb_build_object('id', r.os_id), 'os-' || r.os_id);
      end loop;
      for r in select courier_id from public.deliveries where order_id = new.id and courier_id is not null loop
        perform public._notify(r.courier_id, 'job_paid', 'الطلب ' || num || ' مدفوع', 'ننبّهك حين يجهز المتجر لتتوجه للاستلام.', 'k_run', jsonb_build_object('id', new.id), 'job-' || new.id);
      end loop;
    elsif new.payment_status = 'rejected' then
      perform public._notify(new.customer_id, 'pay_rejected', 'لم نتمكن من تأكيد دفعتك', 'طلب ' || num || ' · تأكد من رقم العملية أو تواصل معنا.', 'track', jsonb_build_object('id', new.id), 'order-' || new.id);
    elsif new.payment_status = 'expired' then
      perform public._notify(new.customer_id, 'pay_expired', 'انتهت مهلة الدفع', 'أُلغي طلب ' || num || ' لعدم إتمام الدفع.', 'orders', '{}'::jsonb, 'order-' || new.id);
    end if;
  end if;
  return new;
exception when others then return new;
end $$;

create or replace function public.review_queue() returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare v_o jsonb; v_g jsonb;
begin
  if not public.app_can_review() then raise exception 'admin only'; end if;
  select coalesce(jsonb_agg(x.r order by x.c desc), '[]'::jsonb) into v_o from (
    select o.created_at c, jsonb_build_object('id', o.id, 'number', o.number, 'name', split_part(trim(coalesce(p.full_name,'')), ' ', 1),
      'total', o.total, 'ref', o.payment_ref, 'status', o.payment_status, 'created_at', o.created_at, 'mode', o.delivery_mode,
      'items', (select coalesce(sum(oi.qty),0) from order_stores os join order_items oi on oi.order_store_id = os.id where os.order_id = o.id),
      'method', (select pm.method from payments pm where pm.order_id = o.id order by pm.created_at limit 1),
      'dup', (o.payment_ref is not null and exists (select 1 from gift_cards g where g.payment_ref = o.payment_ref))) r
      from orders o left join profiles p on p.id = o.customer_id
     where o.payment_status = 'under_review' or (o.payment_status = 'approved' and o.created_at > now() - interval '3 days')
     order by o.created_at desc limit 80) x;
  select coalesce(jsonb_agg(x.r order by x.c desc), '[]'::jsonb) into v_g from (
    select g.created_at c, jsonb_build_object('id', g.id, 'number', g.number, 'name', split_part(trim(coalesce(p.full_name,'')), ' ', 1),
      'total', g.amount, 'ref', g.payment_ref, 'status', g.status, 'created_at', g.created_at, 'reviewed_at', g.reviewed_at,
      'dup', (g.payment_ref is not null and (exists (select 1 from orders o where o.payment_ref = g.payment_ref) or exists (select 1 from payments pm where pm.reference = g.payment_ref)))) r
      from gift_cards g left join profiles p on p.id = g.buyer_id
     where g.status = 'under_review' or (g.status in ('active','redeemed') and g.reviewed_at > now() - interval '3 days')
     order by g.created_at desc limit 80) x;
  return jsonb_build_object('orders', v_o, 'gifts', v_g);
end $$;

create or replace function public._tg_products_offer_sync() returns trigger
language plpgsql security definer set search_path to 'public' as $$
begin
  if new.price is distinct from old.price then
    if exists (select 1 from offers where product_id = new.id and ends_at > now() and kind = 'price' and offer_price >= new.price) then
      raise exception 'price below active offer'; end if;
    update offers set offer_price = round(new.price * (1 - percent / 100), 2) where product_id = new.id and ends_at > now() and kind = 'percent';
    update offers set percent = round((1 - offer_price / new.price) * 100) where product_id = new.id and ends_at > now() and kind = 'price';
  end if;
  return new;
end $$;
create trigger products_offer_sync after update of price on public.products for each row execute function public._tg_products_offer_sync();

create or replace function public.bulk_update_products(p_items jsonb) returns integer
language plpgsql security definer set search_path to 'public' as $$
declare it jsonb; v_id uuid; v_store uuid; v_price numeric; v_act boolean; n int := 0;
begin
  if auth.uid() is null then raise exception 'not authenticated'; end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then raise exception 'nothing to save'; end if;
  if jsonb_array_length(p_items) > 300 then raise exception 'too many items'; end if;
  for it in select * from jsonb_array_elements(p_items) loop
    v_id := (it->>'id')::uuid;
    select store_id into v_store from products where id = v_id;
    if not found then raise exception 'product not found'; end if;
    if not (public.app_owns_store(v_store) or public.is_admin()) then raise exception 'not your product'; end if;
    v_price := nullif(it->>'price', '')::numeric;
    if v_price is not null and (v_price <= 0 or v_price >= 100000) then raise exception 'invalid price'; end if;
    v_act := (it->>'is_active')::boolean;
    update products set price = coalesce(round(v_price, 2), price), is_active = coalesce(v_act, is_active) where id = v_id;
    n := n + 1;
  end loop;
  return n;
end $$;

create or replace function public.admin_store_for(p_email text, p_name text, p_category text, p_layout store_layout default 'grid'::store_layout, p_verify boolean default false) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare v_uid uuid; v_role user_role; v_id uuid; v_ok boolean := coalesce(p_verify, false);
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  if coalesce(trim(p_name),'') = '' then raise exception 'store name required'; end if;
  select id into v_uid from auth.users where lower(email) = lower(trim(coalesce(p_email,'')));
  if v_uid is null then raise exception 'no such user'; end if;
  select role into v_role from profiles where id = v_uid;
  if v_role is null or v_role not in ('customer','merchant') then raise exception 'not allowed for this account'; end if;
  if exists (select 1 from stores where owner_id = v_uid) then raise exception 'you already have a store'; end if;
  insert into stores(owner_id, owner_type, name, category, layout, is_verified, verify_status, commission_rate)
  values (v_uid, 'merchant', left(trim(p_name),60), nullif(left(trim(coalesce(p_category,'')),40),''),
          case when p_layout is null or p_layout = 'supermarket' then 'grid'::store_layout else p_layout end,
          v_ok, case when v_ok then 'verified' else 'pending' end, (select commission_rate from platform_settings where id = 1))
  returning id into v_id;
  update profiles set role = 'merchant' where id = v_uid and role = 'customer';
  return jsonb_build_object('store_id', v_id, 'owner_id', v_uid);
end $$;

alter policy products_owner_insert on storage.objects with check (bucket_id = 'products' and (public.app_owns_store(((storage.foldername(name))[1])::uuid) or public.is_admin()));
alter policy products_owner_update on storage.objects using (bucket_id = 'products' and (public.app_owns_store(((storage.foldername(name))[1])::uuid) or public.is_admin()));
alter policy products_owner_delete on storage.objects using (bucket_id = 'products' and (public.app_owns_store(((storage.foldername(name))[1])::uuid) or public.is_admin()));

do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'gift_cards') then
    alter publication supabase_realtime add table public.gift_cards;
  end if;
end $$;

revoke all on function public._notify_reviewers(text,text,text,jsonb,text) from public, anon, authenticated;
revoke all on function public._tg_gift_notify() from public, anon, authenticated;
revoke all on function public._tg_products_offer_sync() from public, anon, authenticated;
revoke all on function public._notify_admins(text,text,text,text,jsonb,text) from public, anon, authenticated;
do $$ declare f text; begin
  foreach f in array array['public.app_can_review()','public.admin_reviewers()','public.admin_set_reviewer(text,boolean)','public.review_queue()',
    'public.gift_buy(numeric,text,text)','public.gift_submit_ref(uuid,text)','public.gift_review(uuid,boolean)','public.gift_redeem(text)',
    'public.bulk_update_products(jsonb)','public.admin_store_for(text,text,text,store_layout,boolean)'] loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;
