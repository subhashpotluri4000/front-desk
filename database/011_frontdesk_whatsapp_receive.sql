-- Phase 5, step 1: WhatsApp messages arrive through one Supabase Edge Function.
alter table frontdesk.messages drop constraint messages_channel_check;
alter table frontdesk.messages add constraint messages_channel_check
  check (channel in ('email', 'web_form', 'follow_up', 'whatsapp'));

-- The only thing the receiver may do: add one WhatsApp message. Server key only.
create function public.fd_wa_receive(p jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare v_new boolean;
begin
  -- a ceiling, so a flood cannot fill the database or run up AI use later
  if (select count(*) from frontdesk.messages
       where channel = 'whatsapp' and received_at > now() - interval '24 hours') >= 200 then
    return 'daily_limit';
  end if;
  select i.is_new into v_new from frontdesk.ingest_message(jsonb_build_object(
    'channel', 'whatsapp', 'external_id', p->>'id', 'sender_phone', p->>'phone',
    'sender_name', p->>'name', 'body', p->>'body', 'sent_at', p->>'sent_at')) i;
  return case when v_new then 'saved' else 'duplicate' end;
end $$;
revoke all on function public.fd_wa_receive(jsonb) from public, anon, authenticated;
grant execute on function public.fd_wa_receive(jsonb) to service_role;
