create extension if not exists pg_net with schema extensions;

create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles(id) on delete cascade,
  kind text not null,
  title text not null,
  body text,
  route text,
  params jsonb not null default '{}'::jsonb,
  tag text,
  feed boolean not null default true,
  read_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists notifications_profile_idx on public.notifications(profile_id, created_at desc);
alter table public.notifications enable row level security;
drop policy if exists notifications_select_own on public.notifications;
create policy notifications_select_own on public.notifications for select to authenticated using (profile_id = (select auth.uid()) and feed);
drop policy if exists notifications_update_own on public.notifications;
create policy notifications_update_own on public.notifications for update to authenticated using (profile_id = (select auth.uid())) with check (profile_id = (select auth.uid()));
revoke all on public.notifications from anon, authenticated;
grant select on public.notifications to authenticated;
grant update (read_at) on public.notifications to authenticated;
do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='notifications') then
    alter publication supabase_realtime add table public.notifications;
  end if;
end $$;

create table if not exists public.push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null references public.profiles(id) on delete cascade,
  endpoint text not null unique,
  p256dh text not null,
  auth text not null,
  ua text,
  created_at timestamptz not null default now(),
  last_ok_at timestamptz
);
alter table public.push_subscriptions enable row level security;
drop policy if exists push_select_own on public.push_subscriptions;
create policy push_select_own on public.push_subscriptions for select to authenticated using (profile_id = (select auth.uid()));
drop policy if exists push_delete_own on public.push_subscriptions;
create policy push_delete_own on public.push_subscriptions for delete to authenticated using (profile_id = (select auth.uid()));
revoke all on public.push_subscriptions from anon, authenticated;
grant select, delete on public.push_subscriptions to authenticated;

alter table public.delivery_zones add column if not exists notified_at timestamptz;

create or replace function public._money(x numeric) returns text language sql immutable set search_path = public, pg_temp as $$
  select case when x is null then '0' when x = trunc(x) then trunc(x)::text else trim(trailing '0' from round(x,2)::text) end $$;

create or replace function public._notify(p_profile uuid, p_kind text, p_title text, p_body text, p_route text,
  p_params jsonb default '{}'::jsonb, p_tag text default null, p_feed boolean default true) returns void
language sql security definer set search_path = public, pg_temp as $$
  insert into public.notifications(profile_id, kind, title, body, route, params, tag, feed)
  select p_profile, p_kind, p_title, p_body, p_route, coalesce(p_params,'{}'::jsonb), p_tag, p_feed where p_profile is not null $$;

create or replace function public._notify_admins(p_kind text, p_title text, p_body text, p_route text, p_params jsonb default '{}'::jsonb, p_tag text default null) returns void
language sql security definer set search_path = public, pg_temp as $$
  select public._notify(id, p_kind, p_title, p_body, p_route, p_params, p_tag) from public.profiles where role = 'admin' $$;

create or replace function public.save_push_subscription(p_endpoint text, p_p256dh text, p_auth text, p_ua text default null) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'not signed in' using errcode = '42501'; end if;
  if p_endpoint !~ '^https://(fcm\.googleapis\.com|updates\.push\.services\.mozilla\.com|web\.push\.apple\.com|[a-z0-9.-]+\.push\.apple\.com|[a-z0-9.-]+\.notify\.windows\.com|[a-z0-9.-]+\.push\.services\.mozilla\.com)/'
     or length(p_endpoint) > 1000 or length(p_p256dh) > 200 or length(p_auth) > 100 then
    raise exception 'bad subscription' using errcode = '22023';
  end if;
  delete from public.push_subscriptions where endpoint = p_endpoint;
  insert into public.push_subscriptions(profile_id, endpoint, p256dh, auth, ua) values (auth.uid(), p_endpoint, p_p256dh, p_auth, left(p_ua, 200));
end $$;

create or replace function public.remove_push_subscription(p_endpoint text) returns void
language sql security definer set search_path = public, pg_temp as $$
  delete from public.push_subscriptions where endpoint = p_endpoint and profile_id = auth.uid() $$;

create or replace function public.send_test_push() returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'not signed in' using errcode = '42501'; end if;
  perform public._notify(auth.uid(), 'test', 'الإشعارات تعمل', 'ستصلك تنبيهات Hook هنا حتى والتطبيق مغلق.', 'notifs', '{}'::jsonb, 'test', false);
end $$;

create or replace function public.mark_notifications_read() returns void
language sql security definer set search_path = public, pg_temp as $$
  update public.notifications set read_at = now() where profile_id = auth.uid() and read_at is null $$;

create or replace function public._tg_push_dispatch() returns trigger
language plpgsql security definer set search_path = public, extensions, pg_temp as $$
declare subs jsonb; sec text;
begin
  select coalesce(jsonb_agg(jsonb_build_object('endpoint', endpoint, 'p256dh', p256dh, 'auth', auth)), '[]'::jsonb)
    into subs from public.push_subscriptions where profile_id = new.profile_id;
  if jsonb_array_length(subs) = 0 then return new; end if;
  select decrypted_secret into sec from vault.decrypted_secrets where name = 'push_secret' limit 1;
  if sec is null then return new; end if;
  perform net.http_post(
    url := 'https://jbyakgtqqxrlxaqksees.supabase.co/functions/v1/push',
    body := jsonb_build_object('n', jsonb_build_object('id', new.id, 'kind', new.kind, 'title', new.title, 'body', new.body,
              'route', new.route, 'params', new.params, 'tag', coalesce(new.tag, new.kind)), 'subs', subs),
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-push-secret', sec),
    timeout_milliseconds := 10000);
  return new;
exception when others then return new;
end $$;
drop trigger if exists notifications_push on public.notifications;
create trigger notifications_push after insert on public.notifications for each row execute function public._tg_push_dispatch();

create or replace function public._tg_orders_pay_notify() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare r record; num text := '#' || new.number;
begin
  if new.payment_status is distinct from old.payment_status then
    if new.payment_status = 'under_review' then
      perform public._notify_admins('pay_review', 'دفعة بانتظار المراجعة', 'طلب ' || num || ' · ' || public._money(new.total) || ' ₪ · رقم العملية ' || coalesce(new.payment_ref, '—'), 'a_pay', '{}'::jsonb, 'pay-review');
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
drop trigger if exists orders_pay_notify on public.orders;
create trigger orders_pay_notify after update of payment_status on public.orders for each row execute function public._tg_orders_pay_notify();

create or replace function public._tg_orders_new_notify() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare z text; r record;
begin
  if new.delivery_mode = 'private' then
    select name into z from public.delivery_zones where id = new.zone_id;
    for r in select profile_id from public.couriers where is_verified and is_available and (z is null or zones ? z) loop
      perform public._notify(r.profile_id, 'job_new', 'طلب توصيل بانتظار عرضك', coalesce(z, 'منطقتك') || ' · طلب #' || new.number || ' · ضع سعرك الآن', 'k_bid', jsonb_build_object('id', new.id), 'job-' || new.id);
    end loop;
  end if;
  return new;
exception when others then return new;
end $$;
drop trigger if exists orders_new_notify on public.orders;
create trigger orders_new_notify after insert on public.orders for each row execute function public._tg_orders_new_notify();

create or replace function public._tg_bids_notify() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare o record;
begin
  select id, number, customer_id into o from public.orders where id = new.order_id;
  if tg_op = 'INSERT' then
    perform public._notify(o.customer_id, 'bid', 'وصلك عرض توصيل', public._money(new.price) || ' ₪ · خلال ~' || coalesce(new.eta_minutes, 30) || ' دقيقة · طلب #' || o.number, 'bids', jsonb_build_object('id', o.id), 'bids-' || o.id);
  elsif new.status = 'chosen' and old.status is distinct from 'chosen' then
    perform public._notify(new.courier_id, 'bid_chosen', 'اختارك الزبون للتوصيل', 'طلب #' || o.number || ' · ربحك ' || public._money(new.price) || ' ₪. ننبّهك فور اعتماد الدفع.', 'k_home', '{}'::jsonb, 'job-' || o.id);
  end if;
  return new;
exception when others then return new;
end $$;
drop trigger if exists bids_notify on public.delivery_bids;
create trigger bids_notify after insert or update of status on public.delivery_bids for each row execute function public._tg_bids_notify();

create or replace function public._tg_deliveries_notify() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare o record;
begin
  select id, number, customer_id into o from public.orders where id = new.order_id;
  if new.courier_id is not null and old.status = 'awaiting_courier' and new.courier_id is distinct from old.courier_id and new.courier_id is distinct from auth.uid() then
    perform public._notify(new.courier_id, 'job_assigned', 'أُسند إليك توصيل', 'طلب #' || o.number || ' · ربحك ' || public._money(new.fee) || ' ₪', 'k_run', jsonb_build_object('id', o.id), 'job-' || o.id);
  end if;
  if new.status is distinct from old.status then
    if new.status = 'picked_up' then
      perform public._notify(o.customer_id, 'picked', 'طلبك في الطريق إليك', 'استلم السائق طلب #' || o.number || '.', 'track', jsonb_build_object('id', o.id), 'order-' || o.id);
    elsif new.status = 'delivered' then
      perform public._notify(o.customer_id, 'delivered', 'تم تسليم طلبك', 'طلب #' || o.number || ' · قيّم تجربتك ليتحسن مستوى الخدمة.', 'orders', jsonb_build_object('tab', 'past'), 'order-' || o.id);
    end if;
  end if;
  return new;
exception when others then return new;
end $$;
drop trigger if exists deliveries_notify on public.deliveries;
create trigger deliveries_notify after update on public.deliveries for each row execute function public._tg_deliveries_notify();

create or replace function public._tg_os_notify() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare n bigint; c uuid; sname text;
begin
  if new.status = 'ready' and old.status is distinct from 'ready' then
    select number into n from public.orders where id = new.order_id;
    select courier_id into c from public.deliveries where order_id = new.order_id and courier_id is not null limit 1;
    select name into sname from public.stores where id = new.store_id;
    if c is not null then
      perform public._notify(c, 'ready', 'الطلب جاهز للاستلام', coalesce(sname, 'المتجر') || ' · طلب #' || n, 'k_run', jsonb_build_object('id', new.order_id), 'job-' || new.order_id);
    end if;
  end if;
  return new;
exception when others then return new;
end $$;
drop trigger if exists order_stores_notify on public.order_stores;
create trigger order_stores_notify after update of status on public.order_stores for each row execute function public._tg_os_notify();

create or replace function public._tg_refunds_notify() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare n bigint;
begin
  select number into n from public.orders where id = new.order_id;
  if tg_op = 'INSERT' then
    perform public._notify(new.customer_id, 'refund', 'منتج غير متوفر في طلبك', 'طلب #' || n || ' · اختر طريقة استرداد ' || public._money(new.amount) || ' ₪', 'refund', jsonb_build_object('id', new.id), 'refund-' || new.id);
  elsif new.status = 'done' and old.status is distinct from 'done' then
    perform public._notify(new.customer_id, 'refund_done', 'تم الاسترداد', public._money(new.amount) || ' ₪ من طلب #' || n || '.', 'orders', jsonb_build_object('tab', 'past'), 'refund-' || new.id);
  end if;
  return new;
exception when others then return new;
end $$;
drop trigger if exists refunds_notify on public.refunds;
create trigger refunds_notify after insert or update of status on public.refunds for each row execute function public._tg_refunds_notify();

create or replace function public._tg_payouts_notify() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if tg_op = 'INSERT' then
    perform public._notify_admins('payout_new', 'طلب سحب جديد', public._money(new.amount) || ' ₪ · ' || case when new.party = 'courier' then 'سائق' else 'تاجر' end || ' · ' || coalesce(public.display_name(new.profile_id), ''), 'a_money', '{}'::jsonb, 'payouts');
  elsif new.status is distinct from old.status and new.status in ('paid', 'rejected') then
    perform public._notify(new.profile_id, 'payout_' || new.status, case when new.status = 'paid' then 'تم تحويل سحبك' else 'لم يُعتمد طلب السحب' end,
      public._money(new.amount) || ' ₪' || case when new.status = 'paid' then ' وصلت إلى محفظتك.' else ' · تواصل مع إدارة Hook.' end,
      case when new.party = 'courier' then 'k_earn' else 'm_wallet' end, '{}'::jsonb, 'payout-' || new.id);
  end if;
  return new;
exception when others then return new;
end $$;
drop trigger if exists payouts_notify on public.payout_requests;
create trigger payouts_notify after insert or update of status on public.payout_requests for each row execute function public._tg_payouts_notify();

create or replace function public._tg_stores_notify() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.owner_type = 'merchant' then
    if new.verify_status is distinct from old.verify_status and new.verify_status = 'verified' then
      perform public._notify(new.owner_id, 'store_ok', 'تم توثيق متجرك', 'أصبح الشراء من ' || new.name || ' متاحاً للزبائن.', 'm_home', '{}'::jsonb, 'verify');
    elsif new.verify_status is distinct from old.verify_status and new.verify_status = 'rejected' then
      perform public._notify(new.owner_id, 'store_rejected', 'لم يُقبل توثيق متجرك', 'أعد رفع صور واضحة للسجل والهوية.', 'm_setup', '{}'::jsonb, 'verify');
    elsif new.verify_status = 'pending' and new.reg_doc is not null and new.id_doc is not null
          and (old.reg_doc is distinct from new.reg_doc or old.id_doc is distinct from new.id_doc) then
      perform public._notify_admins('verify_store', 'متجر بانتظار التوثيق', new.name || coalesce(' · ' || new.area, ''), 'a_verify', jsonb_build_object('tab', 'stores'), 'verify-stores');
    end if;
  end if;
  return new;
exception when others then return new;
end $$;
drop trigger if exists stores_notify on public.stores;
create trigger stores_notify after update on public.stores for each row execute function public._tg_stores_notify();

create or replace function public._tg_couriers_notify() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.verify_status is distinct from old.verify_status and new.verify_status = 'verified' then
    perform public._notify(new.profile_id, 'courier_ok', 'تم توثيقك كسائق', 'فعّل «متاح» لتصلك طلبات منطقتك.', 'k_home', '{}'::jsonb, 'verify');
  elsif new.verify_status is distinct from old.verify_status and new.verify_status = 'rejected' then
    perform public._notify(new.profile_id, 'courier_rejected', 'لم يُقبل توثيقك', 'أعد رفع صورة واضحة للهوية وصورة شخصية.', 'k_reg', '{}'::jsonb, 'verify');
  elsif new.submitted_at is not null and new.submitted_at is distinct from old.submitted_at and new.verify_status = 'pending' then
    perform public._notify_admins('verify_courier', 'سائق بانتظار التوثيق', coalesce(public.display_name(new.profile_id), 'سائق جديد') || coalesce(' · ' || new.vehicle, ''), 'a_verify', jsonb_build_object('tab', 'couriers'), 'verify-couriers');
  end if;
  return new;
exception when others then return new;
end $$;
drop trigger if exists couriers_notify on public.couriers;
create trigger couriers_notify after update on public.couriers for each row execute function public._tg_couriers_notify();

create or replace function public._tg_messages_notify() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare c record; to_id uuid; who text; sname text; sowner uuid;
begin
  if new.kind = 'system' then return new; end if;
  select * into c from public.conversations where id = new.conversation_id;
  if c.type = 'store' then
    select owner_id, name into sowner, sname from public.stores where id = c.store_id;
    if new.sender_id = c.customer_id then to_id := sowner; who := public.display_name(c.customer_id);
    else to_id := c.customer_id; who := sname; end if;
  else
    if new.sender_id = c.customer_id then to_id := c.courier_id; who := public.display_name(c.customer_id);
    else to_id := c.customer_id; who := coalesce(public.display_name(c.courier_id), 'السائق'); end if;
  end if;
  if to_id is not null and to_id <> new.sender_id then
    perform public._notify(to_id, 'msg', coalesce(who, 'رسالة جديدة'), left(new.body, 140), 'chat', jsonb_build_object('id', c.id), 'chat-' || c.id, false);
  end if;
  return new;
exception when others then return new;
end $$;
drop trigger if exists messages_notify on public.messages;
create trigger messages_notify after insert on public.messages for each row execute function public._tg_messages_notify();

create or replace function public._batch_tick() returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare z record; c record; n int; f numeric; today date := (now() at time zone 'Asia/Gaza')::date; t time := (now() at time zone 'Asia/Gaza')::time;
begin
  for z in select * from public.delivery_zones where is_active and (t >= batch_time or released_on = today) loop
    select count(*), max(d.fee) into n, f from public.deliveries d join public.orders o on o.id = d.order_id
      where o.zone_id = z.id and d.status = 'awaiting_courier' and d.courier_id is null and o.payment_status = 'approved'
        and d.created_at > coalesce(z.notified_at, '-infinity'::timestamptz);
    if n > 0 then
      for c in select profile_id from public.couriers where is_verified and is_available and zones ? z.name loop
        perform public._notify(c.profile_id, 'batch', 'دفعة تجميعة جاهزة', z.name || ' · ' || case when n = 1 then 'طلب واحد' when n = 2 then 'طلبان' else n || ' طلبات' end || ' · ربحك ' || public._money(f) || ' ₪ للطلب', 'k_home', '{}'::jsonb, 'batch-' || z.id);
      end loop;
      update public.delivery_zones set notified_at = now() where id = z.id;
    end if;
  end loop;
end $$;

create or replace function public._tg_zone_release() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.released_on is distinct from old.released_on then perform public._batch_tick(); end if;
  return new;
exception when others then return new;
end $$;
drop trigger if exists zones_release_notify on public.delivery_zones;
create trigger zones_release_notify after update of released_on on public.delivery_zones for each row execute function public._tg_zone_release();

revoke all on function public._money(numeric) from public, anon, authenticated;
revoke all on function public._notify(uuid, text, text, text, text, jsonb, text, boolean) from public, anon, authenticated;
revoke all on function public._notify_admins(text, text, text, text, jsonb, text) from public, anon, authenticated;
revoke all on function public._batch_tick() from public, anon, authenticated;
revoke all on function public._tg_push_dispatch() from public, anon, authenticated;
revoke all on function public._tg_orders_pay_notify() from public, anon, authenticated;
revoke all on function public._tg_orders_new_notify() from public, anon, authenticated;
revoke all on function public._tg_bids_notify() from public, anon, authenticated;
revoke all on function public._tg_deliveries_notify() from public, anon, authenticated;
revoke all on function public._tg_os_notify() from public, anon, authenticated;
revoke all on function public._tg_refunds_notify() from public, anon, authenticated;
revoke all on function public._tg_payouts_notify() from public, anon, authenticated;
revoke all on function public._tg_stores_notify() from public, anon, authenticated;
revoke all on function public._tg_couriers_notify() from public, anon, authenticated;
revoke all on function public._tg_messages_notify() from public, anon, authenticated;
revoke all on function public._tg_zone_release() from public, anon, authenticated;
revoke all on function public.save_push_subscription(text, text, text, text) from public, anon;
revoke all on function public.remove_push_subscription(text) from public, anon;
revoke all on function public.send_test_push() from public, anon;
revoke all on function public.mark_notifications_read() from public, anon;
grant execute on function public.save_push_subscription(text, text, text, text) to authenticated;
grant execute on function public.remove_push_subscription(text) to authenticated;
grant execute on function public.send_test_push() to authenticated;
grant execute on function public.mark_notifications_read() to authenticated;
