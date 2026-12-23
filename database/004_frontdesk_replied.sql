-- Front Desk: after a reply is sent, the CRM sheet row can say "Replied".
alter table frontdesk.audit_log drop constraint audit_log_event_check;
alter table frontdesk.audit_log add constraint audit_log_event_check check (event in
  ('received', 'duplicate_ignored', 'sheet_saved', 'sheet_failed', 'analysed', 'analysis_failed',
   'approved', 'rejected', 'sent', 'send_failed', 'sheet_replied', 'sheet_reply_failed'));

-- Should this person's row be marked? Only after a real send, and only if nothing else of theirs is waiting.
create function frontdesk.replied_target(p_message_id uuid) returns jsonb
language sql security definer set search_path = '' as $$
  select jsonb_build_object('email', m.sender_email, 'mark',
    a.reply_status = 'sent' and not exists (
      select 1 from frontdesk.messages o left join frontdesk.analyses b on b.message_id = o.id
       where o.id <> m.id and lower(o.sender_email) = lower(m.sender_email)
         and (b.reply_status in ('pending_approval', 'approved', 'send_failed')
              or (b.reply_status = 'none' and b.needs_person)
              or (b.message_id is null and o.received_at > m.received_at
                  and frontdesk.can_email(o.sender_email)))))
    from frontdesk.messages m join frontdesk.analyses a on a.message_id = m.id
   where m.id = p_message_id
$$;

create function frontdesk.log_replied(p_message_id uuid, p_ok boolean, p_detail text default null)
returns void language sql security definer set search_path = '' as $$
  insert into frontdesk.audit_log (message_id, event, detail)
  values (p_message_id, case when p_ok then 'sheet_replied' else 'sheet_reply_failed' end,
          case when p_detail is null then '{}'::jsonb else jsonb_build_object('note', left(p_detail, 500)) end)
$$;

revoke all on function frontdesk.replied_target(uuid), frontdesk.log_replied(uuid, boolean, text)
  from public, anon, authenticated, service_role;
grant execute on function frontdesk.replied_target(uuid) to frontdesk_n8n;
grant execute on function frontdesk.log_replied(uuid, boolean, text) to frontdesk_n8n;
