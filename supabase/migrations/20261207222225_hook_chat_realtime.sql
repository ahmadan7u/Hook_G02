-- live updates for messages (RLS still applies to realtime)
alter publication supabase_realtime add table messages;

-- customer opens (or reuses) a chat with a store or with the assigned courier
create function get_or_create_conversation(p_type conversation_type, p_store uuid, p_courier uuid, p_order uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_uid uuid := auth.uid(); cid uuid;
begin
  if v_uid is null then raise exception 'not authenticated'; end if;
  if p_type = 'store' then
    if p_store is null then raise exception 'store required'; end if;
    select id into cid from conversations
      where type='store' and customer_id=v_uid and store_id=p_store and closed_at is null
      order by created_at desc limit 1;
    if cid is null then
      insert into conversations(type,customer_id,store_id,order_id) values('store',v_uid,p_store,p_order) returning id into cid;
    end if;
  elsif p_type = 'delivery' then
    if p_courier is null then raise exception 'courier required'; end if;
    select id into cid from conversations
      where type='delivery' and customer_id=v_uid and courier_id=p_courier and closed_at is null
      order by created_at desc limit 1;
    if cid is null then
      insert into conversations(type,customer_id,courier_id,order_id) values('delivery',v_uid,p_courier,p_order) returning id into cid;
    end if;
  else raise exception 'bad type'; end if;
  return cid;
end; $$;
revoke execute on function get_or_create_conversation(conversation_type,uuid,uuid,uuid) from public, anon;
grant execute on function get_or_create_conversation(conversation_type,uuid,uuid,uuid) to authenticated;
