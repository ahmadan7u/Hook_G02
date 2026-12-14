-- In-app technical support: one conversation per user with the Hook team (admins), screenshots, topics with instant answers.
alter table public.platform_settings add column if not exists support_email text;

create table if not exists public.support_threads(
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references public.profiles(id) on delete cascade,
  topic text not null default 'other',
  order_id uuid references public.orders(id) on delete set null,
  status text not null default 'open' check (status in ('open','closed')),
  user_unread int not null default 0,
  admin_unread int not null default 0,
  last_at timestamptz not null default now(),
  created_at timestamptz not null default now());
create index if not exists support_threads_last_idx on public.support_threads(status, last_at desc);
alter table public.support_threads enable row level security;
create policy sup_threads_admin on public.support_threads for all using (public.is_admin()) with check (public.is_admin());
create policy sup_threads_own on public.support_threads for select using (user_id = (select auth.uid()));

create table if not exists public.support_messages(
  id uuid primary key default gen_random_uuid(),
  thread_id uuid not null references public.support_threads(id) on delete cascade,
  sender_id uuid references public.profiles(id) on delete set null,
  from_admin boolean not null default false,
  kind text not null default 'text' check (kind in ('text','quick','auto','system')),
  body text check (char_length(body) <= 2000),
  image_path text,
  created_at timestamptz not null default now(),
  check (body is not null or image_path is not null));
create index if not exists support_messages_thread_idx on public.support_messages(thread_id, created_at);
alter table public.support_messages enable row level security;
create policy sup_msgs_admin on public.support_messages for all using (public.is_admin()) with check (public.is_admin());
create policy sup_msgs_own on public.support_messages for select using (exists (select 1 from public.support_threads t where t.id = support_messages.thread_id and t.user_id = (select auth.uid())));

insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('support', 'support', false, 3145728, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set public = false, file_size_limit = 3145728, allowed_mime_types = array['image/jpeg','image/png','image/webp'];
create policy support_files_insert on storage.objects for insert with check (bucket_id = 'support' and ((storage.foldername(name))[1] = (select auth.uid())::text or public.is_admin()));
create policy support_files_read on storage.objects for select using (bucket_id = 'support' and ((storage.foldername(name))[1] = (select auth.uid())::text or public.is_admin()));

create or replace function public._support_thread_for(p_user uuid) returns uuid
language plpgsql security definer set search_path to 'public' as $$
declare v uuid;
begin
  select id into v from support_threads where user_id = p_user;
  if v is null then
    insert into support_threads(user_id) values (p_user) on conflict (user_id) do nothing;
    select id into v from support_threads where user_id = p_user;
  end if;
  return v;
end $$;

create or replace function public._order_status_text(p_order uuid) returns text
language plpgsql stable security definer set search_path to 'public' as $$
declare o orders%rowtype; d deliveries%rowtype; h text; v_ready int; v_total int; n text;
begin
  select * into o from orders where id = p_order; if not found then return null; end if;
  n := '#' || o.number;
  select * into d from deliveries where order_id = p_order;
  select nullif(trim(confirm_hours), '') into h from platform_settings where id = 1;
  if o.payment_status = 'awaiting_payment' then
    return 'طلبك ' || n || ' بانتظار الدفع. حوّل المبلغ ثم أدخل رقم العملية من صفحة الطلب' || case when o.pay_by is not null then ' قبل انتهاء المهلة' else '' end || '.';
  elsif o.payment_status = 'under_review' then
    return 'طلبك ' || n || ': وصلنا رقم العملية ونراجع الدفعة الآن' || coalesce(' · نؤكد الدفعات ' || h, '') || '. نخبرك فور اعتمادها.';
  elsif o.payment_status = 'rejected' then
    return 'لم نجد الدفعة لطلب ' || n || '. إن كنت حوّلت المبلغ فأرسل هنا رقم العملية وصورة الإيصال، ونراجعها فوراً.';
  elsif o.payment_status = 'expired' then
    return 'انتهت مهلة الدفع لطلب ' || n || ' فلم يُرسل للمتاجر. يمكنك الطلب من جديد.';
  elsif o.payment_status = 'refunded' then
    return 'أعدنا قيمة طلب ' || n || ' كاملة حسب الطريقة التي اخترتها.';
  end if;
  if d.id is null or d.status = 'awaiting_courier' then
    select count(*) filter (where status in ('ready','picked_up')), count(*) into v_ready, v_total
      from order_stores where order_id = p_order and status not in ('rejected','cancelled');
    return 'طلبك ' || n || ': اعتمدنا الدفع' || case when v_total > 0 and v_ready = v_total then '، والطلب جاهز في المتجر' else '، والمتجر يجهّزه الآن' end
      || case when o.delivery_mode = 'consolidated' then '، ويخرج مع أقرب دفعة توصيل لمنطقتك.' else '.' end;
  elsif d.status in ('courier_assigned','at_store') then
    return 'طلبك ' || n || ': اعتمدنا الدفع، والسائق ' || coalesce(display_name(d.courier_id), '') || ' يستلمه من المتجر.';
  elsif d.status in ('picked_up','delivering') then
    return 'طلبك ' || n || ' مع السائق ' || coalesce(display_name(d.courier_id), '') || ' في الطريق إليك. تابعه وحادثه من صفحة الطلب.';
  elsif d.status = 'delivered' then
    return 'وصل طلبك ' || n || '. إن كان فيه نقص أو مشكلة فاكتبها هنا مع صورة.';
  elsif d.status = 'failed' then
    return 'تعذّر توصيل طلبك ' || n || '. نتابع الأمر ونرد عليك هنا.';
  end if;
  return 'طلبك ' || n || ' قيد المتابعة.';
end $$;

create or replace function public._tg_support_msg() returns trigger
language plpgsql security definer set search_path to 'public','pg_temp' as $$
declare t support_threads%rowtype; prev text;
begin
  select * into t from support_threads where id = new.thread_id;
  prev := coalesce(left(new.body, 90), 'صورة');
  if not new.from_admin then
    update support_threads set admin_unread = admin_unread + 1, last_at = new.created_at, status = 'open' where id = t.id;
    perform public._notify_admins('support_msg', 'الدعم الفني · ' || coalesce(public.display_name(t.user_id), 'مستخدم'), prev, 'a_support_chat', jsonb_build_object('id', t.id), 'sup-' || t.id);
  elsif new.kind in ('text','quick') then
    update support_threads set user_unread = user_unread + 1, last_at = new.created_at where id = t.id;
    perform public._notify(t.user_id, 'support_reply', 'ردّ الدعم الفني', prev, 'support', '{}'::jsonb, 'sup-' || t.id);
  else
    update support_threads set last_at = new.created_at where id = t.id;
  end if;
  return new;
exception when others then return new;
end $$;
create trigger support_messages_notify after insert on public.support_messages for each row execute function public._tg_support_msg();

create or replace function public._support_img_ok(p_user uuid, p_path text) returns boolean
language sql stable security definer set search_path to 'public' as $$
  select p_path is null or (p_path ~ ('^' || p_user::text || '/[A-Za-z0-9-]{8,64}\.jpg$')
    and exists (select 1 from storage.objects where bucket_id = 'support' and name = p_path)) $$;

create or replace function public.support_send(p_body text, p_image text default null) returns uuid
language plpgsql security definer set search_path to 'public' as $$
declare v_uid uuid := auth.uid(); v_t uuid; v_id uuid; v_b text := nullif(trim(coalesce(p_body,'')), '');
begin
  if v_uid is null then raise exception 'not authenticated'; end if;
  if v_b is null and p_image is null then raise exception 'empty message'; end if;
  if length(v_b) > 2000 then raise exception 'message too long'; end if;
  if not public._support_img_ok(v_uid, p_image) then raise exception 'invalid image'; end if;
  v_t := public._support_thread_for(v_uid);
  if (select count(*) from support_messages where thread_id = v_t and not from_admin and created_at > now() - interval '10 minutes') >= 30 then
    raise exception 'too many messages'; end if;
  insert into support_messages(thread_id, sender_id, from_admin, kind, body, image_path) values (v_t, v_uid, false, 'text', v_b, p_image) returning id into v_id;
  return v_id;
end $$;

create or replace function public.support_topic(p_topic text, p_order uuid default null) returns void
language plpgsql security definer set search_path to 'public' as $$
declare v_uid uuid := auth.uid(); v_t uuid; v_role user_role; h text; v_label text; v_auto text; v_bal numeric; v_num bigint; v_vs text; v_cv boolean;
begin
  if v_uid is null then raise exception 'not authenticated'; end if;
  if p_topic not in ('order','payment','bug','gift','account','wallet','verify','other') then raise exception 'invalid topic'; end if;
  select role into v_role from profiles where id = v_uid;
  select nullif(trim(confirm_hours), '') into h from platform_settings where id = 1;
  if p_topic = 'order' then
    select number into v_num from orders where id = p_order and customer_id = v_uid;
    if v_num is null then raise exception 'order not found'; end if;
    v_label := 'استفسار عن حالة الطلب #' || v_num; v_auto := public._order_status_text(p_order);
  elsif p_topic = 'payment' then
    v_label := 'مشكلة في الدفع';
    v_auto := 'نراجع كل دفعة يدوياً' || coalesce(' · نؤكد الدفعات ' || h, '') || '. إن حوّلت المبلغ ولم يُعتمد طلبك، أرسل هنا رقم العملية وصورة الإيصال.';
  elsif p_topic = 'bug' then
    v_label := 'خطأ في التطبيق'; v_auto := 'شكراً لك. اكتب ما حدث وفي أي شاشة، وأرفق لقطة شاشة إن أمكن، ونصلحه بأسرع وقت.';
  elsif p_topic = 'gift' then
    v_label := 'بطاقة هدية'; v_auto := 'إن دفعت ثمن بطاقة ولم يصلك الكود، أرسل هنا رقم العملية. بطاقاتك المعتمدة تجدها في «حسابي ← بطاقات الهدايا».';
  elsif p_topic = 'account' then
    v_label := 'حسابي'; v_auto := 'لتعديل اسمك أو جوالك: «حسابي ← بياناتي». ولتغيير كلمة المرور: «حسابي ← تغيير كلمة المرور». إن بقيت المشكلة فاكتبها هنا.';
  elsif p_topic = 'wallet' then
    v_label := 'رصيدي والسحب';
    select coalesce(sum(available), 0) into v_bal from wallets where profile_id = v_uid and party in ('merchant','courier');
    v_auto := 'رصيدك المتاح للسحب الآن ' || public._money(v_bal) || ' ₪. يُضاف نصيبك بعد تسليم كل طلب، وتطلب السحب من شاشة الرصيد.';
  elsif p_topic = 'verify' then
    v_label := 'التوثيق';
    if v_role = 'merchant' then
      select verify_status into v_vs from stores where owner_id = v_uid limit 1;
      v_auto := case v_vs when 'verified' then 'متجرك موثّق، والشراء منه متاح للزبائن.'
                          when 'rejected' then 'لم يُقبل التوثيق. أعد رفع صور واضحة للسجل التجاري والهوية من «تعديل المتجر».'
                          else 'متجرك بانتظار التوثيق. تأكد من رفع صورة السجل التجاري والهوية من «تعديل المتجر»، ونخبرك فور توثيقه.' end;
    elsif v_role = 'courier' then
      select is_verified into v_cv from couriers where profile_id = v_uid;
      v_auto := case when v_cv then 'حسابك كسائق موثّق، وتظهر لك طلبات منطقتك.' else 'حسابك كسائق بانتظار التوثيق. أكمل بياناتك وصورك من «انضم كسائق»، ونخبرك فور التوثيق.' end;
    else v_auto := 'التوثيق للتجار والسائقين. اكتب سؤالك هنا.'; end if;
  else
    v_label := 'سؤال آخر'; v_auto := null;
  end if;
  v_t := public._support_thread_for(v_uid);
  update support_threads set topic = p_topic, order_id = case when p_topic = 'order' then p_order else order_id end where id = v_t;
  insert into support_messages(thread_id, sender_id, from_admin, kind, body) values (v_t, v_uid, false, 'quick', v_label);
  if v_auto is not null then
    insert into support_messages(thread_id, sender_id, from_admin, kind, body) values (v_t, null, true, 'auto', v_auto);
  end if;
end $$;

create or replace function public.support_reply(p_thread uuid, p_body text, p_image text default null) returns uuid
language plpgsql security definer set search_path to 'public' as $$
declare v_user uuid; v_id uuid; v_b text := nullif(trim(coalesce(p_body,'')), '');
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  select user_id into v_user from support_threads where id = p_thread;
  if v_user is null then raise exception 'thread not found'; end if;
  if v_b is null and p_image is null then raise exception 'empty message'; end if;
  if length(v_b) > 2000 then raise exception 'message too long'; end if;
  if not public._support_img_ok(v_user, p_image) then raise exception 'invalid image'; end if;
  insert into support_messages(thread_id, sender_id, from_admin, kind, body, image_path) values (p_thread, auth.uid(), true, 'text', v_b, p_image) returning id into v_id;
  update support_threads set admin_unread = 0 where id = p_thread;
  return v_id;
end $$;

create or replace function public.support_set_status(p_thread uuid, p_status text) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  if p_status not in ('open','closed') then raise exception 'invalid status'; end if;
  update support_threads set status = p_status, admin_unread = case when p_status = 'closed' then 0 else admin_unread end where id = p_thread;
  if not found then raise exception 'thread not found'; end if;
  if p_status = 'closed' then
    insert into support_messages(thread_id, sender_id, from_admin, kind, body) values (p_thread, auth.uid(), true, 'system', 'حُلّت المشكلة وأُغلقت المحادثة. اكتب لنا هنا متى احتجت.');
  end if;
end $$;

create or replace function public.support_read(p_thread uuid default null) returns void
language plpgsql security definer set search_path to 'public' as $$
begin
  if p_thread is null then
    update support_threads set user_unread = 0 where user_id = auth.uid();
  elsif public.is_admin() then
    update support_threads set admin_unread = 0 where id = p_thread;
  end if;
end $$;

create or replace function public.support_inbox() returns table(id uuid, user_id uuid, name text, role user_role, topic text, status text, last_at timestamptz, last_body text, last_from_admin boolean, unread int, order_number bigint)
language plpgsql stable security definer set search_path to 'public' as $$
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  return query
    select t.id, t.user_id, p.full_name, p.role, t.topic, t.status, t.last_at,
           (select coalesce(m.body, 'صورة') from support_messages m where m.thread_id = t.id order by m.created_at desc limit 1),
           (select m.from_admin from support_messages m where m.thread_id = t.id order by m.created_at desc limit 1),
           t.admin_unread, o.number
      from support_threads t join profiles p on p.id = t.user_id left join orders o on o.id = t.order_id
     where exists (select 1 from support_messages m where m.thread_id = t.id)
     order by (t.status = 'open') desc, t.last_at desc limit 300;
end $$;

create or replace function public.support_context(p_thread uuid) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare t support_threads%rowtype; r jsonb;
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  select * into t from support_threads where id = p_thread; if not found then raise exception 'thread not found'; end if;
  select jsonb_build_object('name', p.full_name, 'role', p.role, 'email', u.email, 'joined', p.created_at, 'status', t.status, 'topic', t.topic,
    'order_id', t.order_id,
    'orders', coalesce((select jsonb_agg(x order by x->>'created_at' desc) from (
        select jsonb_build_object('id', o.id, 'number', o.number, 'total', o.total, 'pay', o.payment_status, 'delivery', d.status, 'created_at', o.created_at) x
          from orders o left join deliveries d on d.order_id = o.id where o.customer_id = t.user_id order by o.created_at desc limit 5) q), '[]'::jsonb),
    'store', (select jsonb_build_object('name', s.name, 'verify', s.verify_status) from stores s where s.owner_id = t.user_id limit 1),
    'credit', (select available from wallets w where w.profile_id = t.user_id and w.party = 'customer'))
    into r from profiles p join auth.users u on u.id = p.id where p.id = t.user_id;
  return r;
end $$;

create or replace function public.support_status_text(p_order uuid) returns text
language plpgsql stable security definer set search_path to 'public' as $$
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  return public._order_status_text(p_order);
end $$;

do $$ begin
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'support_messages') then
    alter publication supabase_realtime add table public.support_messages;
  end if;
  if not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'support_threads') then
    alter publication supabase_realtime add table public.support_threads;
  end if;
end $$;

revoke all on function public._support_thread_for(uuid) from public, anon, authenticated;
revoke all on function public._order_status_text(uuid) from public, anon, authenticated;
revoke all on function public._tg_support_msg() from public, anon, authenticated;
revoke all on function public._support_img_ok(uuid, text) from public, anon, authenticated;
do $$ declare f text; begin
  foreach f in array array['public.support_send(text,text)','public.support_topic(text,uuid)','public.support_reply(uuid,text,text)','public.support_set_status(uuid,text)',
    'public.support_read(uuid)','public.support_inbox()','public.support_context(uuid)','public.support_status_text(uuid)'] loop
    execute format('revoke all on function %s from public, anon', f);
    execute format('grant execute on function %s to authenticated', f);
  end loop;
end $$;
