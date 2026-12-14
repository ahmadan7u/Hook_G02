-- Hook has no use for anonymous accounts: refuse them at the database, whatever the Auth dashboard switch says
create or replace function public.block_anonymous_signup()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if coalesce(new.is_anonymous, false) then
    raise exception 'anonymous sign-ins are disabled for Hook';
  end if;
  return new;
end $$;
revoke execute on function public.block_anonymous_signup() from public, anon, authenticated;
create trigger block_anonymous_signup before insert on auth.users
  for each row execute function public.block_anonymous_signup();
