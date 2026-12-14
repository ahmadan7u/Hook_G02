-- product options with prices: [{name, multi, required, choices:[{label, price}]}]
create or replace function public._valid_options(o jsonb) returns boolean
language sql immutable set search_path = '' as $$
  select o is not null and jsonb_typeof(o) = 'array' and jsonb_array_length(o) <= 6
    and not exists (
      select 1 from jsonb_array_elements(o) g
      where jsonb_typeof(g) <> 'object'
         or coalesce(char_length(btrim(g->>'name')), 0) not between 1 and 30
         or (g ? 'multi' and jsonb_typeof(g->'multi') <> 'boolean')
         or (g ? 'required' and jsonb_typeof(g->'required') <> 'boolean')
         or jsonb_typeof(g->'choices') is distinct from 'array'
         or jsonb_array_length(g->'choices') not between 1 and 20
         or exists (select 1 from jsonb_array_elements(g->'choices') c
                    where jsonb_typeof(c) <> 'object'
                       or coalesce(char_length(btrim(c->>'label')), 0) not between 1 and 30
                       or jsonb_typeof(c->'price') is distinct from 'number'
                       or (c->>'price')::numeric < 0 or (c->>'price')::numeric > 10000)
         or (select count(distinct btrim(c->>'label')) from jsonb_array_elements(g->'choices') c) <> jsonb_array_length(g->'choices'))
    and (select count(distinct btrim(g->>'name')) from jsonb_array_elements(o) g) = jsonb_array_length(o)
$$;

alter table public.products add column if not exists options jsonb not null default '[]'::jsonb;
alter table public.products add constraint products_options_valid check (public._valid_options(options));
alter table public.products add column if not exists rx boolean not null default false;
alter table public.stores add column if not exists prep_minutes int check (prep_minutes between 1 and 240);
alter table public.order_items add column if not exists options jsonb not null default '[]'::jsonb;
alter table public.order_items add column if not exists color text;
alter table public.order_items add column if not exists rx_path text;

-- prescriptions: private bucket, customer uploads to own folder; the pharmacy of that order and admins can read
insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('rx', 'rx', false, 5242880, array['image/jpeg','image/png','image/webp'])
on conflict (id) do nothing;

create or replace function public.app_can_see_rx(p_path text) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from order_items oi join order_stores os on os.id = oi.order_store_id
                 where oi.rx_path = p_path and app_owns_store(os.store_id))
$$;
revoke execute on function public.app_can_see_rx(text) from public, anon;
grant execute on function public.app_can_see_rx(text) to authenticated;

create policy rx_owner_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'rx' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy rx_read on storage.objects for select to authenticated
  using (bucket_id = 'rx' and ((storage.foldername(name))[1] = (select auth.uid())::text or public.is_admin() or public.app_can_see_rx(name)));
create policy rx_admin_delete on storage.objects for delete to authenticated
  using (bucket_id = 'rx' and public.is_admin());
