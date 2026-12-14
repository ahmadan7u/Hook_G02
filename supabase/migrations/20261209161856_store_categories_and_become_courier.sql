-- 1) categories the admin manages from the app; merchants pick from them
create table public.store_categories(
  id uuid primary key default gen_random_uuid(),
  name text not null unique check (char_length(btrim(name)) between 2 and 40),
  layout public.store_layout not null default 'grid' check (layout <> 'supermarket'),
  sort int not null default 100,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
alter table public.store_categories enable row level security;
create policy store_categories_read on public.store_categories for select using (true);
create policy store_categories_admin_insert on public.store_categories for insert to authenticated with check (public.is_admin());
create policy store_categories_admin_update on public.store_categories for update to authenticated using (public.is_admin()) with check (public.is_admin());
grant select on public.store_categories to anon, authenticated;
grant insert, update on public.store_categories to authenticated;

insert into public.store_categories(name, layout, sort) values
 ('ملابس وأزياء','rail',10),
 ('أحذية وحقائب','grid',20),
 ('إلكترونيات وجوالات','grid',30),
 ('عطور ومستحضرات تجميل','grid',40),
 ('مخبوزات وحلويات','bakery',50),
 ('مطاعم ووجبات','grid',60),
 ('بقالة ومواد غذائية','grid',70),
 ('خضار وفواكه','grid',80),
 ('لحوم ودواجن','grid',90),
 ('صيدلية ومستلزمات طبية','grid',100),
 ('أدوات منزلية ومطبخ','grid',110),
 ('أثاث وديكور','grid',120),
 ('ألعاب ومستلزمات أطفال','grid',130),
 ('قرطاسية وكتب','grid',140),
 ('هدايا وورود','grid',150),
 ('إكسسوارات وساعات','grid',160),
 ('رياضة ولياقة','grid',170),
 ('عدد ومواد بناء','grid',180);

-- 2) a buyer becomes a courier with the same account (store owners cannot)
create or replace function public.become_courier()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare v_uid uuid := auth.uid(); v_role user_role;
begin
  if v_uid is null then raise exception 'not authenticated'; end if;
  select role into v_role from profiles where id = v_uid;
  if v_role = 'courier' then return; end if;
  if v_role is distinct from 'customer' or exists (select 1 from stores where owner_id = v_uid) then
    raise exception 'not allowed for this account';
  end if;
  update profiles set role = 'courier' where id = v_uid and role = 'customer';
  insert into couriers (profile_id, is_available, is_verified) values (v_uid, false, false)
  on conflict (profile_id) do nothing;
end $$;
revoke execute on function public.become_courier() from public, anon;
grant execute on function public.become_courier() to authenticated;
