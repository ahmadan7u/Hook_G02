-- must run as the caller: current_user is what tells an API user from the server
create or replace function public.guard_profile_update() returns trigger
language plpgsql security invoker set search_path = public as $$
begin
  if current_user in ('authenticated','anon') and not public.is_admin() then
    if new.role is distinct from old.role or new.id is distinct from old.id or new.created_at is distinct from old.created_at
       or new.email_verified_at is distinct from old.email_verified_at then
      raise exception 'not allowed' using errcode = '42501';
    end if;
  end if;
  return new;
end $$;
