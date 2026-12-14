create or replace function hook_tests.e2e6() returns void
language plpgsql
set search_path = public
as $$
declare
  M  uuid := 'ffffffff-0000-4000-8000-000000000001';
  M2 uuid := 'ffffffff-0000-4000-8000-000000000002';
  C  uuid := 'ffffffff-0000-4000-8000-000000000003';
  C2 uuid := 'ffffffff-0000-4000-8000-000000000004';
  S1 uuid; S2 uuid; P1 uuid; P2 uuid; P3 uuid; Z uuid; AD uuid; O uuid; lg text := ''; t text; e text; n int; v numeric; j jsonb; b1 boolean; b2 boolean; b3 boolean;
  opts jsonb := '[{"name":"الحجم","required":true,"choices":[{"label":"صغير","price":0},{"label":"وسط","price":5},{"label":"كبير","price":10}]},{"name":"إضافات","multi":true,"choices":[{"label":"جبنة","price":3},{"label":"صوص","price":2}]}]';
begin
  insert into auth.users(id, instance_id, aud, role, email, encrypted_password, raw_user_meta_data, created_at, updated_at) values
   (M ,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t6_m@hook.test','','{"full_name":"مطعم اختبار","role":"merchant"}',now(),now()),
   (M2,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t6_m2@hook.test','','{"full_name":"صيدلية أخرى","role":"merchant"}',now(),now()),
   (C ,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t6_c@hook.test','','{"full_name":"زبون خيارات","role":"customer"}',now(),now()),
   (C2,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t6_c2@hook.test','','{"full_name":"زبون آخر","role":"customer"}',now(),now());
  insert into stores(owner_id, owner_type, name, category, layout, is_verified, verify_status, commission_rate) values (M,'merchant','مطعم الخيارات','مطاعم ووجبات','grid',true,'verified',10) returning id into S1;
  insert into stores(owner_id, owner_type, name, category, layout, is_verified, verify_status, commission_rate) values (M2,'merchant','صيدلية بعيدة','صيدلية ومستلزمات طبية','grid',true,'verified',10) returning id into S2;
  insert into products(store_id, title, price, is_active, options) values (S1, 'شاورما عربي', 20, true, opts) returning id into P1;
  insert into products(store_id, title, price, is_active, sizes, colors) values (S1, 'قميص', 50, true, '["S","M"]', '["#000000","#FFFFFF"]') returning id into P2;
  insert into products(store_id, title, price, is_active, rx) values (S1, 'مضاد حيوي', 15, true, true) returning id into P3;
  select id into Z from delivery_zones where is_active order by sort limit 1;
  insert into addresses(customer_id, zone_id, description, phone) values (C, Z, 'عنوان اختبار', '0599000000') returning id into AD;

  -- 76 bad options are refused by the database
  begin update products set options = '[{"name":"الحجم","choices":[{"label":"كبير","price":-5}]}]' where id = P1; t := 'negative allowed'; exception when others then t := 'negative refused'; end;
  begin update products set options = '[{"name":"أ","choices":[{"label":"x","price":1},{"label":"x","price":2}]}]' where id = P1; t := t || ', duplicate allowed'; exception when others then t := t || ', duplicate refused'; end;
  lg := lg || format(E'%s 76 option rules in the database: %s\n', case when t = 'negative refused, duplicate refused' then 'PASS' else 'FAIL' end, t);

  perform set_config('request.jwt.claims', json_build_object('sub',C,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  -- 77 wrong choices are refused
  t := '';
  begin perform place_order(jsonb_build_array(jsonb_build_object('product_id',P1,'qty',1)), AD, 'consolidated'); t := 'no size ok'; exception when others then t := sqlerrm; end;
  begin perform place_order(jsonb_build_array(jsonb_build_object('product_id',P1,'qty',1,'opts','[{"g":"الحجم","c":["عملاق"]}]'::jsonb)), AD, 'consolidated'); t := t || ' | unknown ok'; exception when others then t := t || ' | ' || sqlerrm; end;
  begin perform place_order(jsonb_build_array(jsonb_build_object('product_id',P1,'qty',1,'opts','[{"g":"الحجم","c":["صغير","كبير"]}]'::jsonb)), AD, 'consolidated'); t := t || ' | two ok'; exception when others then t := t || ' | ' || sqlerrm; end;
  begin perform place_order(jsonb_build_array(jsonb_build_object('product_id',P1,'qty',1,'opts','[{"g":"الحجم","c":["صغير"]},{"g":"مزيف","c":["x"]}]'::jsonb)), AD, 'consolidated'); t := t || ' | fake group ok'; exception when others then t := t || ' | ' || sqlerrm; end;
  begin perform place_order(jsonb_build_array(jsonb_build_object('product_id',P2,'qty',1)), AD, 'consolidated'); t := t || ' | no shirt size ok'; exception when others then t := t || ' | ' || sqlerrm; end;
  begin perform place_order(jsonb_build_array(jsonb_build_object('product_id',P2,'qty',1,'size','XL')), AD, 'consolidated'); t := t || ' | XL ok'; exception when others then t := t || ' | ' || sqlerrm; end;
  lg := lg || format(E'%s 77 wrong choices refused: %s\n',
    case when t = 'choose options | option unavailable | option unavailable | option unavailable | choose options | option unavailable' then 'PASS' else 'FAIL' end, t);

  -- 78 options priced by the server and kept on the order
  O := place_order(jsonb_build_array(
         jsonb_build_object('product_id',P1,'qty',2,'opts','[{"g":"الحجم","c":["كبير"]},{"g":"إضافات","c":["جبنة","صوص","جبنة"]}]'::jsonb,'price',1),
         jsonb_build_object('product_id',P2,'qty',1,'size','M','color','#000000'),
         jsonb_build_object('product_id',P2,'qty',1,'size','S','color','#FF00FF')), AD, 'consolidated');
  execute 'reset role';
  select price_snapshot, options into v, j from order_items oi join order_stores os on os.id = oi.order_store_id where os.order_id = O and oi.product_id = P1;
  select count(*) into n from order_items oi join order_stores os on os.id = oi.order_store_id where os.order_id = O and oi.product_id = P2 and ((oi.size = 'M' and oi.color = '#000000') or (oi.size = 'S' and oi.color is null));
  select products_total into e from orders where id = O;
  lg := lg || format(E'%s 78 server prices options: unit %s (20+10+3+2), products total %s, shirts with size/color %s, options %s\n',
    case when v = 35 and e::numeric = 170 and n = 2 and j @> '[{"g":"الحجم","c":["كبير"]}]' and jsonb_array_length(j->1->'c') = 2 then 'PASS' else 'FAIL' end, v, e, n, j::text);

  -- 79 medicine needs the customer's own prescription photo; only that pharmacy sees it
  insert into storage.objects(bucket_id, name, owner) values ('rx', C::text || '/rx1.jpg', C), ('rx', C2::text || '/rx2.jpg', C2);
  perform set_config('request.jwt.claims', json_build_object('sub',C,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  t := '';
  begin perform place_order(jsonb_build_array(jsonb_build_object('product_id',P3,'qty',1)), AD, 'consolidated'); t := 'no rx ok'; exception when others then t := sqlerrm; end;
  begin perform place_order(jsonb_build_array(jsonb_build_object('product_id',P3,'qty',1,'rx',C2::text || '/rx2.jpg')), AD, 'consolidated'); t := t || ' | foreign rx ok'; exception when others then t := t || ' | ' || sqlerrm; end;
  begin perform place_order(jsonb_build_array(jsonb_build_object('product_id',P3,'qty',1,'rx',C::text || '/missing.jpg')), AD, 'consolidated'); t := t || ' | missing rx ok'; exception when others then t := t || ' | ' || sqlerrm; end;
  O := place_order(jsonb_build_array(jsonb_build_object('product_id',P3,'qty',1,'rx',C::text || '/rx1.jpg')), AD, 'consolidated');
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub',M,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  b1 := app_can_see_rx(C::text || '/rx1.jpg');
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub',M2,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  b2 := app_can_see_rx(C::text || '/rx1.jpg');
  execute 'reset role';
  select rx_path is not null into b3 from order_items oi join order_stores os on os.id = oi.order_store_id where os.order_id = O;
  lg := lg || format(E'%s 79 prescription: %s · pharmacy sees it %s, other pharmacy %s, kept on order %s\n',
    case when t = 'prescription required | prescription required | prescription required' and b1 and not b2 and b3 then 'PASS' else 'FAIL' end, t, b1, b2, b3);

  raise exception E'TEST REPORT 6 (rolled back):\n%', lg;
end $$;
