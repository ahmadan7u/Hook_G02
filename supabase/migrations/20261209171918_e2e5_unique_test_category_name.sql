do $$
declare src text;
begin
  select pg_get_functiondef('hook_tests.e2e5()'::regprocedure) into src;
  src := replace(src, 'بصريات ونظارات', 'نوع اختبار خامس');
  execute src;
end $$;
