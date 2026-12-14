-- Admin powers need a two-step-verified session (aal2) once the admin has turned on two-step verification.
-- Without a verified factor nothing changes, so nobody gets locked out by this migration.
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path to 'public' as $function$
  select exists(select 1 from public.profiles where id = auth.uid() and role = 'admin')
     and (coalesce(auth.jwt()->>'aal', 'aal1') = 'aal2'
          or not exists(select 1 from auth.mfa_factors f where f.user_id = auth.uid() and f.status = 'verified'));
$function$;
