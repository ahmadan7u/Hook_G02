create or replace function public.admin_store_for(p_email text, p_name text, p_category text, p_layout store_layout default 'grid'::store_layout, p_verify boolean default false) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare v_uid uuid; v_role user_role; v_id uuid; v_ok boolean := coalesce(p_verify, false);
begin
  if not public.is_admin() then raise exception 'admin only'; end if;
  if coalesce(trim(p_name),'') = '' then raise exception 'store name required'; end if;
  select id into v_uid from auth.users where lower(email) = lower(trim(coalesce(p_email,'')));
  if v_uid is null then return jsonb_build_object('need_account', true); end if;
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

create or replace function hook_tests._e2e3_patch() returns void language plpgsql as $$ begin null; end $$;
