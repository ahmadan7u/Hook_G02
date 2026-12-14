create or replace function public.ensure_platform_store() returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_id uuid;
begin
  if not is_admin() then raise exception 'admin only'; end if;
  select id into v_id from stores where owner_type = 'platform' order by created_at limit 1;
  if v_id is null then
    insert into stores(owner_id, owner_type, name, category, layout, is_verified, verify_status, commission_rate, is_open)
    values (auth.uid(), 'platform', 'سوبرماركت Hook', 'سوبرماركت', 'supermarket', true, 'verified', 0, true) returning id into v_id;
  else
    update stores set owner_id = auth.uid()
     where id = v_id and (owner_id is null or not exists (select 1 from profiles p where p.id = stores.owner_id and p.role = 'admin'));
  end if;
  return v_id;
end $$;

create or replace function public.app_owns_store(p_store uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select exists(select 1 from stores where id = p_store and (owner_id = auth.uid() or (owner_type = 'platform' and public.is_admin())));
$$;
