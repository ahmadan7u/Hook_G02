-- Set role at signup from metadata, whitelisted to customer/merchant only.
-- Courier is granted via courier signup + admin verification; admin is set manually.
create or replace function handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare r user_role;
begin
  r := case when new.raw_user_meta_data->>'role' in ('customer','merchant')
            then (new.raw_user_meta_data->>'role')::user_role
            else 'customer' end;
  insert into public.profiles (id, role, full_name, phone)
  values (new.id, r, coalesce(new.raw_user_meta_data->>'full_name',''), new.raw_user_meta_data->>'phone');
  return new;
end; $$;
