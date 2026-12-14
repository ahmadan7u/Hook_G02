create policy qa_cleanup_admin_delete on storage.objects for delete to authenticated
  using (bucket_id in ('docs','products') and public.is_admin());
