-- Auto-confirm every new signup from the DB side, so sign-in works immediately
-- without the dashboard "Confirm email" toggle and without sending any email.
create or replace function auto_confirm_email() returns trigger
language plpgsql security definer set search_path = public, auth as $$
begin
  if new.email_confirmed_at is null then
    new.email_confirmed_at := now();
  end if;
  return new;
end; $$;

drop trigger if exists auto_confirm_before_insert on auth.users;
create trigger auto_confirm_before_insert
  before insert on auth.users
  for each row execute function auto_confirm_email();
