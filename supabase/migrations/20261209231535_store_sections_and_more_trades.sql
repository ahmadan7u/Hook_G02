-- Store sections: ordered section names per store (menus, aisles). products.category holds the section name.
create or replace function public._valid_sections(s text[]) returns boolean
language sql immutable set search_path = public as $$
  select coalesce(cardinality(s), 0) <= 40
     and not exists (select 1 from unnest(coalesce(s, '{}'::text[])) x
                     where x is null or x <> btrim(x) or char_length(x) not between 1 and 40)
     and (select count(*) from unnest(coalesce(s, '{}'::text[]))) = (select count(distinct x) from unnest(coalesce(s, '{}'::text[])) x)
$$;

alter table public.stores add column if not exists sections text[] not null default '{}';
alter table public.stores drop constraint if exists stores_sections_valid;
alter table public.stores add constraint stores_sections_valid check (public._valid_sections(sections));

create or replace function public.store_section_rename(p_store uuid, p_old text, p_new text)
returns text[] language plpgsql security invoker set search_path = public as $$
declare v_new text := btrim(coalesce(p_new, '')); v_secs text[];
begin
  if char_length(v_new) not between 1 and 40 then raise exception 'section name invalid'; end if;
  select sections into v_secs from stores where id = p_store for update;
  if not found then raise exception 'not allowed' using errcode = '42501'; end if;
  update products set category = v_new where store_id = p_store and category = p_old;
  if v_new <> p_old and v_new = any(v_secs) then
    v_secs := array_remove(v_secs, p_old);
  elsif p_old = any(v_secs) then
    v_secs := array_replace(v_secs, p_old, v_new);
  else
    v_secs := v_secs || v_new;
  end if;
  update stores set sections = v_secs where id = p_store;
  return v_secs;
end $$;

create or replace function public.store_section_delete(p_store uuid, p_name text)
returns text[] language plpgsql security invoker set search_path = public as $$
declare v_secs text[];
begin
  select sections into v_secs from stores where id = p_store for update;
  if not found then raise exception 'not allowed' using errcode = '42501'; end if;
  update products set category = null where store_id = p_store and category = p_name;
  v_secs := array_remove(v_secs, p_name);
  update stores set sections = v_secs where id = p_store;
  return v_secs;
end $$;

revoke execute on function public.store_section_rename(uuid, text, text) from public, anon;
revoke execute on function public.store_section_delete(uuid, text) from public, anon;
grant execute on function public.store_section_rename(uuid, text, text) to authenticated;
grant execute on function public.store_section_delete(uuid, text) to authenticated;

-- More kinds of trade
insert into public.store_categories(name, layout, sort) values
 ('أقمشة وخياطة','grid',15),
 ('أجهزة كهربائية','grid',35),
 ('طاقة شمسية وبطاريات','grid',37),
 ('كافيهات ومشروبات','grid',55),
 ('عصائر وآيس كريم','grid',57),
 ('مكسرات وبن وبهارات','grid',72),
 ('مياه شرب','grid',74),
 ('أسماك ومأكولات بحرية','grid',92),
 ('منظفات ومواد تنظيف','grid',115),
 ('غاز وفحم وحطب','grid',117),
 ('صناعات يدوية وتراثية','grid',155),
 ('قطع غيار سيارات ودراجات','grid',185),
 ('زراعة ومشاتل','grid',195),
 ('مستلزمات حيوانات أليفة','grid',200)
on conflict (name) do nothing;

-- Test 8: sections (rolled back)
create or replace function hook_tests.e2e8() returns void language plpgsql set search_path = public as $$
declare
  A uuid := 'acacacac-0000-4000-8000-000000000001';
  B uuid := 'acacacac-0000-4000-8000-000000000002';
  ST uuid := 'acacacac-0000-4000-8000-0000000000a1';
  lg text := ''; t text; r text[];
begin
  insert into auth.users(id, instance_id, aud, role, email, encrypted_password, raw_user_meta_data, created_at, updated_at) values
   (A,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t8_a@hook.test','','{"full_name":"صاحب كافيه","role":"merchant"}',now(),now()),
   (B,'00000000-0000-0000-0000-000000000000','authenticated','authenticated','t8_b@hook.test','','{"full_name":"تاجر آخر","role":"merchant"}',now(),now());
  insert into stores(id, owner_id, owner_type, name, category, layout, is_verified, is_open, verify_status)
   values (ST, A, 'merchant', 'كافيه اختبار ثامن', 'كافيهات ومشروبات', 'grid', true, true, 'verified');
  insert into products(store_id, title, price, category) values
   (ST,'لاتيه',8,'مشروبات ساخنة'),(ST,'موكا',9,'مشروبات ساخنة'),(ST,'آيس لاتيه',10,'مشروبات باردة'),(ST,'كيك',7,null);

  -- 83 owner orders sections; bad lists are refused
  perform set_config('request.jwt.claims', json_build_object('sub',A,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  update stores set sections = array['مشروبات باردة','مشروبات ساخنة'] where id = ST;
  begin update stores set sections = array['حلويات','حلويات'] where id = ST; t := 'dup allowed'; exception when others then t := 'dup refused'; end;
  begin update stores set sections = array[' '] where id = ST; t := t || ', blank allowed'; exception when others then t := t || ', blank refused'; end;
  begin update stores set sections = (select array_agg('قسم ' || g) from generate_series(1,41) g) where id = ST; t := t || ', 41 allowed'; exception when others then t := t || ', 41 refused'; end;
  execute 'reset role';
  lg := lg || format(E'%s 83 sections order: %s | %s\n', case when t = 'dup refused, blank refused, 41 refused' and (select sections from stores where id = ST) = array['مشروبات باردة','مشروبات ساخنة'] then 'PASS' else 'FAIL' end, t, (select sections from stores where id = ST));

  -- 84 rename moves the products; renaming onto an existing section merges
  perform set_config('request.jwt.claims', json_build_object('sub',A,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  r := store_section_rename(ST, 'مشروبات ساخنة', 'قهوة');
  r := store_section_rename(ST, 'مشروبات باردة', 'قهوة');
  execute 'reset role';
  lg := lg || format(E'%s 84 rename/merge: %s, coffee items %s\n', case when r = array['قهوة'] and (select count(*) from products where store_id = ST and category = 'قهوة') = 3 then 'PASS' else 'FAIL' end, r, (select count(*) from products where store_id = ST and category = 'قهوة'));

  -- 85 another merchant cannot touch the sections
  perform set_config('request.jwt.claims', json_build_object('sub',B,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  begin perform store_section_rename(ST, 'قهوة', 'مسروق'); t := 'rename allowed'; exception when others then t := 'rename refused'; end;
  begin perform store_section_delete(ST, 'قهوة'); t := t || ', delete allowed'; exception when others then t := t || ', delete refused'; end;
  update stores set sections = array['x'] where id = ST;
  execute 'reset role';
  lg := lg || format(E'%s 85 other merchant: %s, sections %s\n', case when t = 'rename refused, delete refused' and (select sections from stores where id = ST) = array['قهوة'] then 'PASS' else 'FAIL' end, t, (select sections from stores where id = ST));

  -- 86 delete keeps the products, without a section
  perform set_config('request.jwt.claims', json_build_object('sub',A,'role','authenticated')::text, true);
  execute 'set local role authenticated';
  r := store_section_delete(ST, 'قهوة');
  execute 'reset role';
  lg := lg || format(E'%s 86 delete: sections %s, products %s, without section %s\n', case when r = '{}'::text[] and (select count(*) from products where store_id = ST) = 4 and (select count(*) from products where store_id = ST and category is null) = 4 then 'PASS' else 'FAIL' end, r, (select count(*) from products where store_id = ST), (select count(*) from products where store_id = ST and category is null));

  raise exception E'TEST REPORT 8 (rolled back):\n%', lg;
end $$;
