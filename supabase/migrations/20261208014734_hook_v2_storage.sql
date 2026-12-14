insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('products', 'products', true, 3145728, array['image/jpeg','image/png','image/webp']),
       ('docs', 'docs', false, 5242880, array['image/jpeg','image/png','image/webp'])
on conflict (id) do nothing;

-- product images: anyone can view; only the store owner can write into products/<store_id>/...
drop policy if exists "products_read" on storage.objects;
drop policy if exists "products_owner_insert" on storage.objects;
drop policy if exists "products_owner_update" on storage.objects;
drop policy if exists "products_owner_delete" on storage.objects;
create policy "products_read" on storage.objects for select using (bucket_id = 'products');
create policy "products_owner_insert" on storage.objects for insert to authenticated
  with check (bucket_id = 'products' and app_owns_store(((storage.foldername(name))[1])::uuid));
create policy "products_owner_update" on storage.objects for update to authenticated
  using (bucket_id = 'products' and app_owns_store(((storage.foldername(name))[1])::uuid));
create policy "products_owner_delete" on storage.objects for delete to authenticated
  using (bucket_id = 'products' and app_owns_store(((storage.foldername(name))[1])::uuid));

-- verification documents: private; the uploader writes into docs/<own uid>/...; only the uploader and admins can read
drop policy if exists "docs_owner_insert" on storage.objects;
drop policy if exists "docs_owner_read" on storage.objects;
drop policy if exists "docs_owner_update" on storage.objects;
create policy "docs_owner_insert" on storage.objects for insert to authenticated
  with check (bucket_id = 'docs' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy "docs_owner_update" on storage.objects for update to authenticated
  using (bucket_id = 'docs' and (storage.foldername(name))[1] = (select auth.uid())::text);
create policy "docs_owner_read" on storage.objects for select to authenticated
  using (bucket_id = 'docs' and ((storage.foldername(name))[1] = (select auth.uid())::text or is_admin()));
