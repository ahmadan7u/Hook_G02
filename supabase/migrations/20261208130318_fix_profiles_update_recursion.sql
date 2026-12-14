create or replace function public.guard_profile_update() returns trigger
language plpgsql security invoker set search_path = public, pg_temp as $$
begin
  if current_user in ('authenticated','anon') and not public.is_admin() then
    if new.role is distinct from old.role or new.id is distinct from old.id or new.created_at is distinct from old.created_at then
      raise exception 'not allowed' using errcode = '42501';
    end if;
  end if;
  return new;
end $$;
revoke all on function public.guard_profile_update() from public, anon, authenticated;
drop trigger if exists guard_profile_update on public.profiles;
create trigger guard_profile_update before update on public.profiles for each row execute function public.guard_profile_update();
drop policy if exists profiles_update_own on public.profiles;
create policy profiles_update_own on public.profiles for update to authenticated
  using ((select auth.uid()) = id) with check ((select auth.uid()) = id);
