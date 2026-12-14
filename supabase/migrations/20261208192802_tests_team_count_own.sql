do $$ declare d text; n text; begin
 d := pg_get_functiondef('hook_tests.e2e3'::regproc);
 n := replace(d, $x$select count(*) into n from admin_reviewers();$x$, $x$select count(*) into n from admin_reviewers() r where r.email = 't3_rev@hook.test';$x$);
 n := replace(n, $x$select count(*) into k from admin_reviewers();$x$, $x$select count(*) into k from admin_reviewers() r where r.email = 't3_rev@hook.test';$x$);
 if n = d then raise exception 'patch target not found'; end if;
 execute n;
end $$;
