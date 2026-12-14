do $$ declare d text; n text; begin
 d := pg_get_functiondef('hook_tests.e2e3'::regproc);
 n := replace(d, $x$begin perform admin_store_for('nobody@hook.test','س','بقالة','grid',false); t := t || ', ghost made'; exception when others then t := t || ', unknown email blocked'; end;$x$,
   $x$if (admin_store_for('nobody@hook.test','س','بقالة','grid',false) ? 'need_account') and not exists (select 1 from stores where name = 'س') then t := t || ', unknown email blocked'; else t := t || ', ghost made'; end if;$x$);
 if n = d then raise exception 'patch target not found'; end if;
 execute n;
end $$;
