CREATE OR REPLACE FUNCTION public.confirm_my_email() RETURNS timestamp with time zone LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
declare v_uid uuid := auth.uid(); v_ok boolean; v_at timestamptz;
begin
  if v_uid is null then raise exception 'not authenticated'; end if;
  select exists (select 1 from jsonb_array_elements(coalesce(auth.jwt()->'amr', '[]'::jsonb)) a
                  where a->>'method' in ('otp','magiclink','oauth','id_token')
                    and coalesce((a->>'timestamp')::bigint, 0) > extract(epoch from now())::bigint - 900) into v_ok;
  if not v_ok then raise exception 'email code required'; end if;
  update profiles set email_verified_at = coalesce(email_verified_at, now()) where id = v_uid returning email_verified_at into v_at;
  return v_at;
end $function$;
