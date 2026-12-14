create or replace function hook_tests.e2e5() returns void
language plpgsql
set search_path = public
as $$
declare
  A  uuid := 'eeeeeeee-0000-4000-8000-000000000001';
  C1 uuid := 'eeeeeeee-0000-4000-8000-000000000002';
  C2 uuid := 'eeeeeeee-0000-4000-8000-000000000003';
  M  uuid := 'eeeeeeee-0000-4000-8000-000000000004';
  lg text := ''; t text; n int; k int; r text; v_ok boolean;
begin
  insert into auth.users(id, instance_id, aud, role, email, encrypted_password, raw_user_meta_data, created_at, updated_at) values
   (A ,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t5_admin@hook.test','','{"full_name":"مدير خامس"}',now(),now()),
   (C1,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t5_c1@hook.test','','{"full_name":"مشتري يصير تاجر","role":"customer"}',now(),now()),
   (C2,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t5_c2@hook.test','','{"full_name":"مشتري يصير سائق","role":"customer"}',now(),now()),
   (M ,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t5_m@hook.test','','{"full_name":"تاجر قائم","role":"merchant"}',now(),now());
  update profiles set role = 'admin' where id = A;
  insert into stores(owner_id, owner_type, name, category, layout, is_verified, verify_status, commission_rate) values (M,'merchant','متجر قائم','بقالة ومواد غذائية','grid',false,'pending',10);

  -- 72 buyer -> courier with the same account
  perform set_config('request.jwt.claims', json_build_object('sub',C2,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  perform become_courier(); perform become_courier();
  execute 'reset role';
  select role::text into r from profiles where id = C2; select count(*) into n from couriers where profile_id = C2 and verify_status = 'pending' and not is_verified;
  perform set_config('request.jwt.claims', json_build_object('sub',M,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  begin perform become_courier(); t := 'merchant allowed'; exception when others then t := 'merchant blocked'; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  execute 'set local role anon';
  begin perform become_courier(); t := t || ', anon allowed'; exception when others then t := t || ', anon blocked'; end;
  execute 'reset role';
  lg := lg || format(E'%s 72 buyer becomes courier: role %s, pending courier rows %s, twice ok, %s\n',
    case when r = 'courier' and n = 1 and t = 'merchant blocked, anon blocked' then 'PASS' else 'FAIL' end, r, n, t);

  -- 73 buyer -> merchant with the same account, then cannot also become a courier
  perform set_config('request.jwt.claims', json_build_object('sub',C1,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  perform open_my_store('محل الأمانة', 'ملابس وأزياء', 'rail');
  begin perform become_courier(); t := 'courier allowed'; exception when others then t := 'courier blocked'; end;
  begin perform open_my_store('متجر ثان', 'ملابس وأزياء', 'grid'); t := t || ', second store allowed'; exception when others then t := t || ', second store blocked'; end;
  execute 'reset role';
  select role::text into r from profiles where id = C1;
  select count(*) into n from stores where owner_id = C1 and verify_status = 'pending' and not is_verified and category = 'ملابس وأزياء' and layout = 'rail';
  lg := lg || format(E'%s 73 buyer opens a store: role %s, pending store %s, %s\n',
    case when r = 'merchant' and n = 1 and t = 'courier blocked, second store blocked' then 'PASS' else 'FAIL' end, r, n, t);

  -- 74 trade types: everyone reads, only the admin edits
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  execute 'set local role anon';
  select count(*) into n from store_categories where is_active;
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub',C2,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  begin insert into store_categories(name) values ('تصنيف مزيف'); t := 'customer insert allowed'; exception when others then t := 'customer insert blocked'; end;
  update store_categories set is_active = false where name = 'ملابس وأزياء'; get diagnostics k = row_count;
  t := t || ', customer updated ' || k;
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub',A,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  insert into store_categories(name, layout, sort) values ('بصريات ونظارات', 'grid', 999);
  update store_categories set is_active = false where name = 'بصريات ونظارات';
  begin insert into store_categories(name) values ('بصريات ونظارات'); t := t || ', duplicate allowed'; exception when others then t := t || ', duplicate blocked'; end;
  execute 'reset role';
  select not is_active into v_ok from store_categories where name = 'بصريات ونظارات';
  lg := lg || format(E'%s 74 trade types: guests read %s, %s, admin added and hid one %s\n',
    case when n >= 18 and t = 'customer insert blocked, customer updated 0, duplicate blocked' and v_ok then 'PASS' else 'FAIL' end, n, t, v_ok);

  -- 75 no anonymous accounts, normal sign-up unaffected
  begin
    insert into auth.users(id, instance_id, aud, role, raw_user_meta_data, is_anonymous, created_at, updated_at)
    values (gen_random_uuid(), '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated', '{}', true, now(), now());
    t := 'anonymous allowed';
  exception when others then t := 'anonymous blocked'; end;
  select count(*) into n from profiles where id in (A, C1, C2, M);
  lg := lg || format(E'%s 75 sign-up: %s, normal accounts with profiles %s\n', case when t = 'anonymous blocked' and n = 4 then 'PASS' else 'FAIL' end, t, n);

  raise exception E'TEST REPORT 5 (rolled back):\n%', lg;
end $$;
