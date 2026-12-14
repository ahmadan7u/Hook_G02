create or replace function hook_tests.e2e3() returns void language plpgsql set search_path to 'public','pg_temp' as $$
declare
  A  uuid := 'cccccccc-0000-4000-8000-000000000001';
  R  uuid := 'cccccccc-0000-4000-8000-000000000002';
  C  uuid := 'cccccccc-0000-4000-8000-000000000003';
  C2 uuid := 'cccccccc-0000-4000-8000-000000000004';
  C3 uuid := 'cccccccc-0000-4000-8000-000000000005';
  M  uuid := 'cccccccc-0000-4000-8000-000000000006';
  M2 uuid := 'cccccccc-0000-4000-8000-000000000007';
  NW uuid := 'cccccccc-0000-4000-8000-000000000008';
  S1 uuid; S2 uuid; P1 uuid; P2 uuid; P3 uuid; OF1 uuid; OF2 uuid; Z uuid; AD uuid; O1 uuid; O2 uuid; G1 uuid;
  code text; j jsonb; n int; k int; t text; lg text := ''; x numeric;
begin
  insert into auth.users(id, instance_id, aud, role, email, encrypted_password, raw_user_meta_data, created_at, updated_at) values
   (A ,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t3_admin@hook.test','','{"full_name":"مدير ثالث"}',now(),now()),
   (R ,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t3_rev@hook.test','','{"full_name":"مراجع اختبار","role":"customer"}',now(),now()),
   (C ,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t3_c@hook.test','','{"full_name":"مشتري هدية","role":"customer"}',now(),now()),
   (C2,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t3_c2@hook.test','','{"full_name":"صديق مستلم","role":"customer"}',now(),now()),
   (C3,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t3_c3@hook.test','','{"full_name":"محاول عشوائي","role":"customer"}',now(),now()),
   (M ,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t3_m@hook.test','','{"full_name":"تاجر أسعار","role":"merchant"}',now(),now()),
   (M2,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t3_m2@hook.test','','{"full_name":"تاجر آخر","role":"merchant"}',now(),now()),
   (NW,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t3_n@hook.test','','{"full_name":"تاجر جديد","role":"customer"}',now(),now());
  update profiles set role = 'admin' where id = A;
  insert into stores(owner_id, owner_type, name, category, layout, is_verified, verify_status, commission_rate) values (M,'merchant','متجر الأسعار','بقالة','grid',true,'verified',10) returning id into S1;
  insert into stores(owner_id, owner_type, name, category, layout, is_verified, verify_status, commission_rate) values (M2,'merchant','متجر آخر','بقالة','grid',true,'verified',10) returning id into S2;
  insert into products(store_id, title, price, is_active) values (S1,'أرز',10,true) returning id into P1;
  insert into products(store_id, title, price, is_active) values (S1,'سكر',20,true) returning id into P2;
  insert into products(store_id, title, price, is_active) values (S2,'طحين',30,true) returning id into P3;
  insert into offers(product_id, store_id, kind, percent, price_before, starts_at, ends_at) values (P1,S1,'percent',10,10,now()-interval '1 hour',now()+interval '1 day') returning id into OF1;
  insert into offers(product_id, store_id, kind, offer_price, price_before, starts_at, ends_at) values (P2,S1,'price',15,20,now()-interval '1 hour',now()+interval '1 day') returning id into OF2;
  select id into Z from delivery_zones where is_active order by sort limit 1;

  -- 55 reviewer: blocked until added; then lists and confirms; still cannot read orders directly
  perform set_config('request.jwt.claims', json_build_object('sub',C,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  insert into addresses(customer_id, zone_id, description) values (C, Z, 'حي اختبار') returning id into AD;
  O1 := place_order(jsonb_build_array(jsonb_build_object('product_id',P3,'qty',1)), AD, 'consolidated');
  perform submit_payment_ref(O1, 't3ref1');
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub',R,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  begin perform review_queue(); t := 'listed'; exception when others then t := 'blocked'; end;
  begin perform confirm_payment(O1); t := t || ', confirmed'; exception when others then t := t || ', confirm blocked'; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub',A,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  perform admin_set_reviewer('T3_REV@hook.test', true);
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub',R,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  j := review_queue(); n := jsonb_array_length(j->'orders');
  perform confirm_payment(O1);
  select count(*) into k from orders where id = O1;
  execute 'reset role';
  lg := lg || format(E'\n%s 55 reviewer: before (%s), queue %s, order %s, direct read %s', case when t = 'blocked, confirm blocked' and n >= 1 and (select payment_status::text from orders where id = O1) = 'approved' and k = 0 and (select confirmed_by from payments where order_id = O1) = R then 'PASS' else 'FAIL' end, t, n, (select payment_status from orders where id = O1), k);

  -- 56 gift buy: amount limits, buyer cannot activate it, nobody else sees it
  perform set_config('request.jwt.claims', json_build_object('sub',C,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  begin perform gift_buy(5); t := 'small accepted'; exception when others then t := 'small rejected'; end;
  begin perform gift_buy(600); t := t || ', big accepted'; exception when others then t := t || ', big rejected'; end;
  G1 := gift_buy(50, 'سامي', 'كل عام وأنت بخير');
  begin update gift_cards set status = 'active', code = 'HACKHACKHACK' where id = G1; get diagnostics n = row_count; exception when others then n := -1; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub',C2,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  select count(*) into k from gift_cards;
  execute 'reset role';
  lg := lg || format(E'\n%s 56 gift buy: %s, self-activate rows %s, other user sees %s, status %s', case when t = 'small rejected, big rejected' and n <= 0 and k = 0 and (select status from gift_cards where id = G1) = 'awaiting_payment' then 'PASS' else 'FAIL' end, t, n, k, (select status from gift_cards where id = G1));

  -- 57 one wallet reference = one purchase, across orders and gift cards
  perform set_config('request.jwt.claims', json_build_object('sub',C,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  begin perform gift_submit_ref(G1, 'T3REF1'); t := 'order ref accepted'; exception when others then t := 'order ref rejected'; end;
  perform gift_submit_ref(G1, 'g-ref-777');
  O2 := place_order(jsonb_build_array(jsonb_build_object('product_id',P3,'qty',1)), AD, 'consolidated');
  begin perform submit_payment_ref(O2, 'G-REF-777'); t := t || ', gift ref reused'; exception when others then t := t || ', gift ref blocked'; end;
  execute 'reset role';
  lg := lg || format(E'\n%s 57 one reference per purchase: %s, gift %s', case when t = 'order ref rejected, gift ref blocked' and (select status from gift_cards where id = G1) = 'under_review' then 'PASS' else 'FAIL' end, t, (select status || '/' || payment_ref from gift_cards where id = G1));

  -- 58 gift review: reviewer notified, outsiders blocked, unguessable code
  select count(*) into k from notifications where profile_id = R and kind = 'gift_review' and route = 'rv_pay';
  perform set_config('request.jwt.claims', json_build_object('sub',C2,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  begin perform gift_review(G1, true); t := 'outsider activated'; exception when others then t := 'outsider blocked'; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub',R,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  code := gift_review(G1, true);
  execute 'reset role';
  lg := lg || format(E'\n%s 58 gift review: reviewer notified (%s), %s, code %s chars, buyer told (%s)', case when k = 1 and t = 'outsider blocked' and length(code) = 12 and code ~ '^[A-HJ-NP-Z2-9]+$' and exists (select 1 from notifications where profile_id = C and kind = 'gift_ready') then 'PASS' else 'FAIL' end, k, t, length(code), (select count(*) from notifications where profile_id = C and kind = 'gift_ready'));

  -- 59 redeem once: credit added, second use refused, buyer told
  perform set_config('request.jwt.claims', json_build_object('sub',C2,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  j := gift_redeem(lower(substr(code,1,4) || '-' || substr(code,5,4) || ' ' || substr(code,9,4)));
  t := (j->>'ok') || '/' || coalesce(j->>'amount','');
  j := gift_redeem(code);
  t := t || ', again ' || (j->>'reason');
  select available into x from wallets where profile_id = C2 and party = 'customer';
  execute 'reset role';
  lg := lg || format(E'\n%s 59 redeem: %s, credit %s, card %s, buyer told %s', case when t = 'true/50.00, again used' and x = 50 and (select status from gift_cards where id = G1) = 'redeemed' and exists (select 1 from notifications where profile_id = C and kind = 'gift_used') then 'PASS' else 'FAIL' end, t, x, (select status from gift_cards where id = G1), (select count(*) from notifications where profile_id = C and kind = 'gift_used'));

  -- 60 guessing codes: locked after 6 wrong tries in an hour, tries are private
  perform set_config('request.jwt.claims', json_build_object('sub',C3,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  for n in 1..6 loop j := gift_redeem('WRONGCODE' || n); end loop;
  begin j := gift_redeem(code); t := 'still allowed'; exception when others then t := 'locked'; end;
  select count(*) into k from gift_attempts;
  execute 'reset role';
  lg := lg || format(E'\n%s 60 brute force: after 6 wrong codes %s, attempts visible %s, logged %s', case when t = 'locked' and k = 0 and (select count(*) from gift_attempts where profile_id = C3) = 6 then 'PASS' else 'FAIL' end, t, k, (select count(*) from gift_attempts where profile_id = C3));

  -- 61 quick prices: own products only, valid prices, offers follow the price
  perform set_config('request.jwt.claims', json_build_object('sub',M,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  n := bulk_update_products(jsonb_build_array(jsonb_build_object('id',P1,'price',12), jsonb_build_object('id',P2,'is_active',false)));
  begin perform bulk_update_products(jsonb_build_array(jsonb_build_object('id',P3,'price',1))); t := 'foreign updated'; exception when others then t := 'foreign blocked'; end;
  begin perform bulk_update_products(jsonb_build_array(jsonb_build_object('id',P1,'price',-3))); t := t || ', negative accepted'; exception when others then t := t || ', negative blocked'; end;
  begin perform bulk_update_products(jsonb_build_array(jsonb_build_object('id',P2,'price',14))); t := t || ', below offer accepted'; exception when others then t := t || ', below offer blocked'; end;
  perform bulk_update_products(jsonb_build_array(jsonb_build_object('id',P2,'price',30)));
  execute 'reset role';
  lg := lg || format(E'\n%s 61 quick prices: saved %s, %s, percent offer %s, price offer %s%%', case when n = 2 and t = 'foreign blocked, negative blocked, below offer blocked' and (select price from products where id = P1) = 12 and not (select is_active from products where id = P2) and (select offer_price from offers where id = OF1) = 10.80 and (select percent from offers where id = OF2) = 50 and (select price from products where id = P3) = 30 then 'PASS' else 'FAIL' end, n, t, (select offer_price from offers where id = OF1), (select percent from offers where id = OF2));

  -- 62 admin opens a store for a merchant and adds its products
  perform set_config('request.jwt.claims', json_build_object('sub',M,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  begin perform admin_store_for('t3_n@hook.test','متجر مسروق','بقالة','grid',true); t := 'merchant created'; exception when others then t := 'merchant blocked'; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub',A,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  j := admin_store_for(' T3_N@hook.test ','متجر نيابة','بقالة','grid',true);
  begin perform admin_store_for('t3_n@hook.test','ثاني','بقالة','grid',false); t := t || ', second store'; exception when others then t := t || ', one store only'; end;
  begin perform admin_store_for('nobody@hook.test','س','بقالة','grid',false); t := t || ', ghost made'; exception when others then t := t || ', unknown email blocked'; end;
  insert into products(store_id, title, price, is_active) values ((j->>'store_id')::uuid, 'منتج نيابة', 7, true); get diagnostics n = row_count;
  execute 'reset role';
  lg := lg || format(E'\n%s 62 store for a merchant: %s, owner role %s, verified %s, admin added product (%s)', case when t = 'merchant blocked, one store only, unknown email blocked' and (select role::text from profiles where id = NW) = 'merchant' and (select is_verified and owner_id = NW from stores where id = (j->>'store_id')::uuid) and n = 1 then 'PASS' else 'FAIL' end, t, (select role from profiles where id = NW), (select is_verified from stores where id = (j->>'store_id')::uuid), n);

  -- 63 team: admin lists and removes reviewers; customers cannot see the team
  perform set_config('request.jwt.claims', json_build_object('sub',A,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  select count(*) into n from admin_reviewers();
  perform admin_set_reviewer('t3_rev@hook.test', false);
  select count(*) into k from admin_reviewers();
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub',R,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  begin perform review_queue(); t := 'still reviewing'; exception when others then t := 'removed'; end;
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub',C,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  begin perform admin_reviewers(); t := t || ', customer listed team'; exception when others then t := t || ', team private'; end;
  execute 'reset role';
  lg := lg || format(E'\n%s 63 team: listed %s then %s, %s', case when n = 1 and k = 0 and t = 'removed, team private' then 'PASS' else 'FAIL' end, n, k, t);

  -- 64 guests: no gift purchase, no review list, no card data
  perform set_config('request.jwt.claims', json_build_object('role','anon')::text, true);
  execute 'set local role anon';
  begin perform gift_buy(50); t := 'anon bought'; exception when others then t := 'anon blocked'; end;
  begin perform review_queue(); t := t || ', anon listed'; exception when others then t := t || ', anon queue blocked'; end;
  begin select count(*) into n from gift_cards; t := t || ', anon read ' || n; exception when others then t := t || ', anon read denied'; end;
  execute 'reset role';
  lg := lg || format(E'\n%s 64 guests: %s', case when t in ('anon blocked, anon queue blocked, anon read 0','anon blocked, anon queue blocked, anon read denied') then 'PASS' else 'FAIL' end, t);

  raise exception 'TEST REPORT 3 (rolled back):%', lg;
end $$;
