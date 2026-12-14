-- A fresh Google sign-in proves the email too (Google verifies it), like an email code or link.
create or replace function public.confirm_my_email() returns timestamptz language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); v_ok boolean; v_at timestamptz;
begin
  if v_uid is null then raise exception 'not authenticated'; end if;
  select exists (select 1 from jsonb_array_elements(coalesce(auth.jwt()->'amr', '[]'::jsonb)) a
    where a->>'method' in ('otp','magiclink','oauth') and coalesce((a->>'timestamp')::bigint, 0) > extract(epoch from now())::bigint - 900) into v_ok;
  if not v_ok then raise exception 'email code required'; end if;
  update profiles set email_verified_at = coalesce(email_verified_at, now()) where id = v_uid returning email_verified_at into v_at;
  return v_at;
end $$;
