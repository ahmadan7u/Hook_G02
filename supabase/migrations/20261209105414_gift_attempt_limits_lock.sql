create or replace function public.gift_redeem(p_code text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare v_uid uuid := auth.uid(); v_code text := upper(regexp_replace(coalesce(p_code,''), '[^A-Za-z0-9]', '', 'g')); g gift_cards%rowtype; v_found boolean;
begin
  if v_uid is null then raise exception 'not authenticated'; end if;
  perform pg_advisory_xact_lock(hashtext('gift:' || v_uid::text));
  if (select count(*) from gift_attempts where profile_id = v_uid and at > now() - interval '1 hour') >= 6 then
    raise exception 'too many attempts'; end if;
  select * into g from gift_cards where code = v_code for update;
  v_found := found;
  if not v_found or g.status <> 'active' then
    insert into gift_attempts(profile_id) values (v_uid);
    return jsonb_build_object('ok', false, 'reason', case when v_found and g.status = 'redeemed' then 'used' else 'invalid' end);
  end if;
  insert into wallets(profile_id, party, available) values (v_uid, 'customer', g.amount)
    on conflict (profile_id, party) do update set available = wallets.available + excluded.available;
  insert into wallet_entries(profile_id, party, order_id, amount, kind) values (v_uid, 'customer', null, g.amount, 'gift_card');
  update gift_cards set status = 'redeemed', redeemed_by = v_uid, redeemed_at = now() where id = g.id;
  if g.buyer_id <> v_uid then
    perform _notify(g.buyer_id, 'gift_used', 'وصلت هديتك', display_name(v_uid) || ' استخدم بطاقة ' || _money(g.amount) || ' ₪.', 'gifts', '{}'::jsonb, 'gift-' || g.id);
  end if;
  return jsonb_build_object('ok', true, 'amount', g.amount);
end $function$;

create or replace function public.gift_buy(p_amount numeric, p_to_name text default null::text, p_message text default null::text)
 returns uuid
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare v_uid uuid := auth.uid(); v_id uuid; v_amt numeric(10,2) := round(coalesce(p_amount,0), 2);
begin
  if v_uid is null then raise exception 'not authenticated'; end if;
  perform pg_advisory_xact_lock(hashtext('giftbuy:' || v_uid::text));
  if v_amt < 10 or v_amt > 500 then raise exception 'invalid gift amount'; end if;
  if (select count(*) from gift_cards where buyer_id = v_uid and status in ('awaiting_payment','under_review')) >= 3 then
    raise exception 'too many pending gifts'; end if;
  insert into gift_cards(buyer_id, amount, to_name, message)
  values (v_uid, v_amt, nullif(left(trim(coalesce(p_to_name,'')),40),''), nullif(left(trim(coalesce(p_message,'')),140),''))
  returning id into v_id;
  return v_id;
end $function$;
