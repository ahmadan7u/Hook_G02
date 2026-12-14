create or replace function hook_tests.e2e7() returns void
language plpgsql
set search_path = public
as $$
declare
  U uuid := 'abababab-0000-4000-8000-000000000001';
  lg text := ''; t text; v timestamptz; now_s bigint := extract(epoch from now())::bigint;
begin
  insert into auth.users(id, instance_id, aud, role, email, encrypted_password, raw_user_meta_data, created_at, updated_at) values
   (U,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t7_u@hook.test','','{"full_name":"موثّق لاحقاً","role":"customer"}',now(),now());

  -- 80 the user cannot fake verification or change role; normal self-edit still works
  perform set_config('request.jwt.claims', json_build_object('sub',U,'role','authenticated','amr',json_build_array(json_build_object('method','password','timestamp',now_s)))::text, true);
  execute 'set local role authenticated';
  begin update profiles set email_verified_at = now() where id = U; t := 'self-verify allowed'; exception when others then t := 'self-verify blocked'; end;
  begin update profiles set role = 'admin' where id = U; t := t || ', role allowed'; exception when others then t := t || ', role blocked'; end;
  update profiles set full_name = 'اسم جديد' where id = U;
  -- 81 a password session is not enough
  begin perform confirm_my_email(); t := t || ', password session verified'; exception when others then t := t || ', password session refused'; end;
  execute 'reset role';
  lg := lg || format(E'%s 80-81 guard: %s, name edit %s\n', case when t = 'self-verify blocked, role blocked, password session refused' and (select full_name from profiles where id = U) = 'اسم جديد' then 'PASS' else 'FAIL' end, t, (select full_name from profiles where id = U));

  -- 82 an old code session is refused, a fresh one verifies
  perform set_config('request.jwt.claims', json_build_object('sub',U,'role','authenticated','amr',json_build_array(json_build_object('method','otp','timestamp',now_s - 3600)))::text, true);
  execute 'set local role authenticated';
  begin perform confirm_my_email(); t := 'old code verified'; exception when others then t := 'old code refused'; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub',U,'role','authenticated','amr',json_build_array(json_build_object('method','otp','timestamp',now_s - 30)))::text, true);
  execute 'set local role authenticated';
  v := confirm_my_email();
  execute 'reset role';
  lg := lg || format(E'%s 82 email code: %s, fresh code verified at %s\n', case when t = 'old code refused' and v is not null and (select email_verified_at from profiles where id = U) = v then 'PASS' else 'FAIL' end, t, v);

  raise exception E'TEST REPORT 7 (rolled back):\n%', lg;
end $$;
