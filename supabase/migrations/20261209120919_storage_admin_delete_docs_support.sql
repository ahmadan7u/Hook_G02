-- admins can remove files from the private buckets (rejected documents, test files, abusive screenshots)
create policy docs_admin_delete on storage.objects for delete to authenticated
  using (bucket_id = 'docs' and public.is_admin());
create policy support_files_admin_delete on storage.objects for delete to authenticated
  using (bucket_id = 'support' and public.is_admin());
