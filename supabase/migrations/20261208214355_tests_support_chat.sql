create or replace function hook_tests.e2e4() returns void language plpgsql set search_path to 'public','pg_temp' as $$
declare
  A  uuid := 'dddddddd-0000-4000-8000-000000000001';
  U  uuid := 'dddddddd-0000-4000-8000-000000000002';
  U2 uuid := 'dddddddd-0000-4000-8000-000000000003';
  MR uuid := 'dddddddd-0000-4000-8000-000000000004';
  S1 uuid; P1 uuid; Z uuid; AD uuid; O1 uuid; O2 uuid; TH uuid; j jsonb; n int; k int; t text; lg text := ''; img text;
begin
  insert into auth.users(id, instance_id, aud, role, email, encrypted_password, raw_user_meta_data, created_at, updated_at) values
   (A ,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t4_admin@hook.test','','{"full_name":"مدير دعم"}',now(),now()),
   (U ,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t4_u@hook.test','','{"full_name":"سائل الدعم","role":"customer"}',now(),now()),
   (U2,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t4_u2@hook.test','','{"full_name":"فضولي","role":"customer"}',now(),now()),
   (MR,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t4_m@hook.test','','{"full_name":"تاجر دعم","role":"merchant"}',now(),now());
  update profiles set role = 'admin' where id = A;
  insert into stores(owner_id, owner_type, name, category, layout, is_verified, verify_status, commission_rate) values (MR,'merchant','متجر الدعم','بقالة','grid',false,'pending',10) returning id into S1;
  insert into stores(owner_id, owner_type, name, category, layout, is_verified, verify_status, commission_rate) values (A,'merchant','متجر موثق','بقالة','grid',true,'verified',10);
  update stores set owner_id = null where owner_id = A;
  insert into products(store_id, title, price, is_active) select id, 'منتج', 10, true from stores where name = 'متجر موثق' returning id into P1;
  select id into Z from delivery_zones where is_active order by sort limit 1;

  -- 65 first message opens a thread, admins notified, nobody else sees it, no direct inserts
  perform set_config('request.jwt.claims', json_build_object('sub',U,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  perform support_send('التطبيق يعلق عند الدفع', null);
  select id into TH from support_threads;
  begin insert into support_messages(thread_id, sender_id, body) values (TH, U, 'مزيف'); t := 'direct insert allowed'; exception when others then t := 'direct insert blocked'; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub',U2,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  select count(*) into n from support_threads; select count(*) into k from support_messages;
  begin perform support_inbox(); t := t || ', inbox open'; exception when others then t := t || ', inbox admin-only'; end;
  execute 'reset role';
  lg := lg || format(E'\n%s 65 support thread: %s, outsider sees %s/%s, admin unread %s, admin notified %s', case when t = 'direct insert blocked, inbox admin-only' and n = 0 and k = 0 and (select admin_unread from support_threads where id = TH) = 1 and exists (select 1 from notifications where profile_id = A and kind = 'support_msg' and route = 'a_support_chat' and params->>'id' = TH::text) then 'PASS' else 'FAIL' end, t, n, k, (select admin_unread from support_threads where id = TH), (select count(*) from notifications where profile_id = A and kind = 'support_msg'));

  -- 66 topic answers come from real data; another customer's order is refused
  perform set_config('request.jwt.claims', json_build_object('sub',U2,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  insert into addresses(customer_id, zone_id, description) values (U2, Z, 'حي') returning id into AD;
  O2 := place_order(jsonb_build_array(jsonb_build_object('product_id',P1,'qty',1)), AD, 'consolidated');
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub',U,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  insert into addresses(customer_id, zone_id, description) values (U, Z, 'حي') returning id into AD;
  O1 := place_order(jsonb_build_array(jsonb_build_object('product_id',P1,'qty',1)), AD, 'consolidated');
  perform submit_payment_ref(O1, 't4ref1');
  begin perform support_topic('order', O2); t := 'foreign order answered'; exception when others then t := 'foreign order refused'; end;
  perform support_topic('order', O1);
  select body into j from (select to_jsonb(m.body) body from support_messages m where m.kind = 'auto' order by m.created_at desc limit 1) x;
  execute 'reset role';
  lg := lg || format(E'\n%s 66 instant answer: %s, says "%s"', case when t = 'foreign order refused' and (j #>> '{}') like '%نراجع الدفعة الآن%' and (select topic from support_threads where id = TH) = 'order' then 'PASS' else 'FAIL' end, t, left(j #>> '{}', 50));

  -- 67 admin replies; user notified; only admins can reply or read the context
  perform set_config('request.jwt.claims', json_build_object('sub',U2,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  begin perform support_reply(TH, 'رد مزيف', null); t := 'outsider replied'; exception when others then t := 'outsider blocked'; end;
  begin perform support_context(TH); t := t || ', context leaked'; exception when others then t := t || ', context private'; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub',A,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  perform support_reply(TH, 'أهلاً، نراجع دفعتك الآن', null);
  j := support_context(TH); select count(*) into n from support_inbox();
  execute 'reset role';
  lg := lg || format(E'\n%s 67 admin reply: %s, user unread %s, user told %s, context orders %s, inbox %s', case when t = 'outsider blocked, context private' and (select user_unread from support_threads where id = TH) = 1 and exists (select 1 from notifications where profile_id = U and kind = 'support_reply') and jsonb_array_length(j->'orders') = 1 and n >= 1 then 'PASS' else 'FAIL' end, t, (select user_unread from support_threads where id = TH), (select count(*) from notifications where profile_id = U and kind = 'support_reply'), jsonb_array_length(j->'orders'), n);

  -- 68 screenshots: only files the user uploaded into their own folder
  insert into storage.objects(bucket_id, name) values ('support', U2::text || '/aaaaaaaa-0000-4000-8000-000000000001.jpg');
  insert into storage.objects(bucket_id, name) values ('support', U::text || '/bbbbbbbb-0000-4000-8000-000000000002.jpg');
  perform set_config('request.jwt.claims', json_build_object('sub',U,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  begin perform support_send(null, U2::text || '/aaaaaaaa-0000-4000-8000-000000000001.jpg'); t := 'foreign file accepted'; exception when others then t := 'foreign file refused'; end;
  begin perform support_send(null, U::text || '/cccccccc-0000-4000-8000-000000000009.jpg'); t := t || ', missing file accepted'; exception when others then t := t || ', missing file refused'; end;
  perform support_send('هذه لقطة الشاشة', U::text || '/bbbbbbbb-0000-4000-8000-000000000002.jpg');
  select count(*) into n from storage.objects where bucket_id = 'support';
  execute 'reset role';
  lg := lg || format(E'\n%s 68 screenshots: %s, own file sent, user sees files %s', case when t = 'foreign file refused, missing file refused' and exists (select 1 from support_messages where image_path like U::text || '/%') and n = 1 then 'PASS' else 'FAIL' end, t, n);

  -- 69 close then reopen when the user writes again
  perform set_config('request.jwt.claims', json_build_object('sub',A,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  perform support_set_status(TH, 'closed');
  execute 'reset role';
  t := (select status from support_threads where id = TH);
  perform set_config('request.jwt.claims', json_build_object('sub',U,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  perform support_read(null);
  perform support_send('عندي سؤال آخر', null);
  execute 'reset role';
  lg := lg || format(E'\n%s 69 close/reopen: after close %s, after new message %s, user unread %s', case when t = 'closed' and (select status from support_threads where id = TH) = 'open' and (select user_unread from support_threads where id = TH) = 0 and exists (select 1 from support_messages where thread_id = TH and kind = 'system') then 'PASS' else 'FAIL' end, t, (select status from support_threads where id = TH), (select user_unread from support_threads where id = TH));

  -- 70 spam guard: 30 messages per 10 minutes
  perform set_config('request.jwt.claims', json_build_object('sub',MR,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  perform support_topic('verify', null);
  t := (select body from support_messages m join support_threads s on s.id = m.thread_id where s.user_id = MR and m.kind = 'auto' limit 1);
  for n in 1..29 loop perform support_send('رسالة ' || n, null); end loop;
  begin perform support_send('رسالة زائدة', null); k := 0; exception when others then k := 1; end;
  execute 'reset role';
  lg := lg || format(E'\n%s 70 merchant topic answer "%s", spam guard after 30: %s', case when t like '%بانتظار التوثيق%' and k = 1 then 'PASS' else 'FAIL' end, left(t, 40), case when k = 1 then 'blocked' else 'open' end);

  -- 71 guests cannot use support
  perform set_config('request.jwt.claims', json_build_object('role','anon')::text, true);
  execute 'set local role anon';
  begin perform support_send('ضيف', null); t := 'anon sent'; exception when others then t := 'anon blocked'; end;
  begin select count(*) into n from support_messages; t := t || ', anon read ' || n; exception when others then t := t || ', anon read denied'; end;
  execute 'reset role';
  lg := lg || format(E'\n%s 71 guests: %s', case when t in ('anon blocked, anon read 0', 'anon blocked, anon read denied') then 'PASS' else 'FAIL' end, t);

  raise exception 'TEST REPORT 4 (rolled back):%', lg;
end $$;
