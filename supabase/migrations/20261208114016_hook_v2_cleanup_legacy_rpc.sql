-- trigger function must never be callable over the API
revoke execute on function public.auto_confirm_email() from public, anon, authenticated;
-- legacy v1 endpoints replaced by open_store_chat / open_delivery_chat / courier_feed (they bypassed the new chat rules)
drop function if exists public.get_or_create_conversation(conversation_type, uuid, uuid, uuid);
drop function if exists public.open_delivery_jobs();
