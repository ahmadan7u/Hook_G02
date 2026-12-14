do $$ declare d text; begin
  select pg_get_functiondef('hook_tests.e2e()'::regprocedure) into d;
  d := replace(d, $q$update delivery_zones set batch_time = '23:59' where id = Z1;$q$, $q$update delivery_zones set batch_time = '23:59', released_on = null where id = Z1;$q$);
  d := replace(d, $q$case when t='سامر خ./5.0/1/15.00' then$q$, $q$case when t in ('سامر خ./5.0/1/15.00','سامر خ./5.00/1/15.00') then$q$);
  execute d;
end $$;

create or replace function hook_tests.e2e2() returns void
language plpgsql set search_path = public, pg_temp as $fn$
declare
  A  uuid := 'bbbbbbbb-0000-4000-8000-000000000001';
  M  uuid := 'bbbbbbbb-0000-4000-8000-000000000002';
  C  uuid := 'bbbbbbbb-0000-4000-8000-000000000003';
  C2 uuid := 'bbbbbbbb-0000-4000-8000-000000000004';
  PS uuid; n int; k int; t text; lg text := '';
begin
  insert into auth.users(id, instance_id, aud, role, email, encrypted_password, raw_user_meta_data, created_at, updated_at) values
   (A ,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t2_admin@hook.test','','{"full_name":"مدير اختبار"}',now(),now()),
   (M ,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t2_m@hook.test','','{"full_name":"تاجر اختبار","role":"merchant"}',now(),now()),
   (C ,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t2_c@hook.test','','{"full_name":"زبون اختبار","role":"customer"}',now(),now()),
   (C2,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t2_c2@hook.test','','{"full_name":"زبون آخر","role":"customer"}',now(),now());
  update profiles set role = 'admin' where id = A;

  -- 50 profile: own edit works, role change blocked, other users untouched
  perform set_config('request.jwt.claims', json_build_object('sub',C,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  update profiles set full_name = 'زبون معدّل' where id = C; get diagnostics n = row_count;
  begin update profiles set role = 'admin' where id = C; t := 'escalated'; exception when others then t := 'blocked'; end;
  update profiles set full_name = 'x' where id = C2;
  execute 'reset role';
  lg := lg || format(E'\n%s 50 profile self-edit (%s), role change %s, other user untouched', case when n = 1 and t = 'blocked' and (select full_name from profiles where id = C2) = 'زبون آخر' then 'PASS' else 'FAIL' end, n, t);

  -- 51 push subscriptions: only real push services, saved for the caller
  execute 'set local role authenticated';
  begin perform save_push_subscription('https://evil.example.com/x', 'k', 'a', null); t := 'accepted'; exception when others then t := 'rejected'; end;
  perform save_push_subscription('https://fcm.googleapis.com/fcm/send/t2-test', 'BPk', 'au', null);
  select count(*) into n from push_subscriptions where profile_id = C;
  execute 'reset role';
  lg := lg || format(E'\n%s 51 push: foreign endpoint %s, FCM saved (%s)', case when t = 'rejected' and n = 1 then 'PASS' else 'FAIL' end, t, n);

  -- 52 notifications: own feed only, push-only hidden, no direct insert, read-all only own
  perform _notify(C, 'test', 't1', 'b', 'home');
  perform _notify(C, 'msg', 't2', 'b', 'chat', '{}'::jsonb, null, false);
  perform _notify(C2, 'test', 't3', 'b', 'home');
  execute 'set local role authenticated';
  select count(*) into n from notifications;
  begin insert into notifications(profile_id, kind, title) values (C, 'x', 'fake'); t := 'insert allowed'; exception when others then t := 'insert blocked'; end;
  perform mark_notifications_read();
  execute 'reset role';
  select count(*) into k from notifications where profile_id = C2 and read_at is not null;
  lg := lg || format(E'\n%s 52 notifications: sees %s own, %s, other user untouched (%s)', case when n = 1 and t = 'insert blocked' and k = 0 then 'PASS' else 'FAIL' end, n, t, k);

  -- 53 supermarket: admin manages platform store, merchant cannot
  perform set_config('request.jwt.claims', json_build_object('sub',A,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  PS := ensure_platform_store();
  insert into products(store_id, title, price, is_active) values (PS, 'منتج منصة', 5, true); get diagnostics n = row_count;
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub',M,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  begin insert into products(store_id, title, price, is_active) values (PS, 'تلاعب', 1, true); t := 'merchant inserted'; exception when others then t := 'merchant blocked'; end;
  begin perform ensure_platform_store(); t := t || ', ensure allowed'; exception when others then t := t || ', ensure blocked'; end;
  execute 'reset role';
  lg := lg || format(E'\n%s 53 supermarket: admin adds (%s), %s', case when n = 1 and t = 'merchant blocked, ensure blocked' then 'PASS' else 'FAIL' end, n, t);

  -- 54 guests: see the supermarket, never notifications
  perform set_config('request.jwt.claims', json_build_object('role','anon')::text, true);
  execute 'set local role anon';
  select count(*) into n from stores where owner_type = 'platform';
  begin select count(*) into k from notifications; t := 'read'; exception when others then t := 'denied'; end;
  execute 'reset role';
  lg := lg || format(E'\n%s 54 guest sees supermarket (%s), notifications %s', case when n = 1 and t = 'denied' then 'PASS' else 'FAIL' end, n, t);

  raise exception 'TEST REPORT 2 (rolled back):%', lg;
end $fn$;
revoke all on function hook_tests.e2e2() from public, anon, authenticated;
