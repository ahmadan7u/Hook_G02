-- Return only what the app needs: document paths and the per-store commission are no longer readable
-- through the public API. Owners and admins read them through the two functions below.
revoke select on public.stores from anon, authenticated;
grant select (id, owner_id, owner_type, name, category, layout, is_verified, is_open, created_at, area, address, lat, lng,
              opens_at, closes_at, showroom_title, verify_status, prep_minutes, sections) on public.stores to anon, authenticated;
revoke select on public.couriers from anon, authenticated;
grant select (profile_id, is_available, vehicle, zones, is_verified, rating, trips, verify_status, ratings_count, submitted_at)
  on public.couriers to anon, authenticated;

create or replace function public.store_private(p_ids uuid[])
returns table(id uuid, reg_doc text, id_doc text, commission_rate numeric)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select s.id, s.reg_doc, s.id_doc, s.commission_rate from public.stores s
   where s.id = any(p_ids) and (s.owner_id = (select auth.uid()) or public.is_admin())
$$;
revoke all on function public.store_private(uuid[]) from public, anon;
grant execute on function public.store_private(uuid[]) to authenticated;

create or replace function public.courier_private(p_ids uuid[])
returns table(profile_id uuid, id_doc text, photo_doc text)
language sql stable security definer set search_path to 'public', 'pg_temp' as $$
  select c.profile_id, c.id_doc, c.photo_doc from public.couriers c
   where c.profile_id = any(p_ids) and (c.profile_id = (select auth.uid()) or public.is_admin())
$$;
revoke all on function public.courier_private(uuid[]) from public, anon;
grant execute on function public.courier_private(uuid[]) to authenticated;
