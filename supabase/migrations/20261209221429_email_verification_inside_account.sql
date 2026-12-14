-- verification happens later, from inside the account (signup stays instant)
alter table public.profiles add column if not exists email_verified_at timestamptz;
alter table public.platform_settings add column if not exists email_enabled boolean not null default false;

-- users can never mark their own email verified through the API
create or replace function public.guard_profile_update() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if current_user in ('authenticated','anon') and not public.is_admin() then
    if new.role is distinct from old.role or new.id is distinct from old.id or new.created_at is distinct from old.created_at
       or new.email_verified_at is distinct from old.email_verified_at then
      raise exception 'not allowed' using errcode = '42501';
    end if;
  end if;
  return new;
end $$;

-- called right after the user typed the emailed code (or opened the emailed link):
-- the signed session itself proves it, through its "otp"/"magiclink" sign-in method from the last 15 minutes
create or replace function public.confirm_my_email() returns timestamptz
language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v_ok boolean; v_at timestamptz;
begin
  if v_uid is null then raise exception 'not authenticated'; end if;
  select exists (
    select 1 from jsonb_array_elements(coalesce(auth.jwt()->'amr', '[]'::jsonb)) a
    where a->>'method' in ('otp','magiclink')
      and coalesce((a->>'timestamp')::bigint, 0) > extract(epoch from now())::bigint - 900
  ) into v_ok;
  if not v_ok then raise exception 'email code required'; end if;
  update profiles set email_verified_at = coalesce(email_verified_at, now()) where id = v_uid returning email_verified_at into v_at;
  return v_at;
end $$;
revoke execute on function public.confirm_my_email() from public, anon;
grant execute on function public.confirm_my_email() to authenticated;
