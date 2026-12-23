-- Front Desk, Phase 3: the owner decides, then (and only then) a reply is sent.
-- A reply can be claimed for sending only once, so two clicks or two tabs can never send it twice.

alter table frontdesk.audit_log drop constraint audit_log_event_check;
alter table frontdesk.audit_log add constraint audit_log_event_check check (event in
  ('received', 'duplicate_ignored', 'sheet_saved', 'sheet_failed', 'analysed', 'analysis_failed',
   'approved', 'rejected', 'sent', 'send_failed'));

alter table frontdesk.analyses drop constraint analyses_reply_status_check;
alter table frontdesk.analyses add constraint analyses_reply_status_check check (reply_status in
  ('none', 'pending_approval', 'approved', 'sent', 'send_failed', 'rejected'));
alter table frontdesk.analyses add column final_reply text check (char_length(final_reply) <= 5000);
alter table frontdesk.analyses add column decided_at timestamptz;

-- One plain address, no commas or spaces, and not a machine's address. Anything else is never emailed.
create function frontdesk.can_email(p_email text) returns boolean
language sql immutable set search_path = '' as $$
  select coalesce(p_email ~* '^[a-z0-9._%+''-]+@[a-z0-9.-]+\.[a-z]{2,}$'
     and p_email !~* '^(no-?reply|do-?not-?reply|mailer-daemon|postmaster|bounces?|notifications?@)|no-?reply@|-noreply', false);
$$;

-- What the inbox page shows: everything waiting, plus the last 20 decided.
create function frontdesk.inbox_list() returns jsonb
language sql security definer set search_path = '' as $$
  with item as (
    select m.id, m.channel, m.sender_name, m.sender_email, m.sender_phone, m.subject,
           left(m.body, 6000) as body, m.received_at, a.category, a.urgency, a.extracted,
           a.needs_person_reason, a.reply_draft, a.final_reply, a.reply_status, a.decided_at,
           frontdesk.can_email(m.sender_email) as can_email,
           (a.reply_status in ('pending_approval', 'send_failed', 'approved')
             or (a.reply_status = 'none' and a.needs_person)) as waiting,
           (select jsonb_agg(jsonb_build_object('at', l.at, 'event', l.event) order by l.id)
              from frontdesk.audit_log l where l.message_id = m.id) as history
      from frontdesk.messages m join frontdesk.analyses a on a.message_id = m.id
  )
  select jsonb_build_object(
    'waiting', coalesce((select jsonb_agg(to_jsonb(w) order by w.received_at desc)
                  from (select * from item where waiting order by received_at desc limit 100) w), '[]'::jsonb),
    'decided', coalesce((select jsonb_agg(to_jsonb(d) order by d.decided_at desc)
                  from (select * from item where reply_status in ('sent', 'rejected')
                        order by decided_at desc limit 20) d), '[]'::jsonb));
$$;

-- Approve: takes the reply for sending, once. Returns who to send what, or why not.
create function frontdesk.claim_reply(p_message_id uuid, p_text text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  m frontdesk.messages%rowtype;
  v_text text := btrim(coalesce(p_text, ''));
  v_draft text;
begin
  select * into m from frontdesk.messages where id = p_message_id;
  if not found then return jsonb_build_object('ok', false, 'reason', 'unknown'); end if;
  if v_text = '' or char_length(v_text) > 5000 then return jsonb_build_object('ok', false, 'reason', 'bad_text'); end if;
  if not frontdesk.can_email(m.sender_email) then return jsonb_build_object('ok', false, 'reason', 'no_email'); end if;

  update frontdesk.analyses set reply_status = 'approved', final_reply = v_text, decided_at = now()
   where message_id = p_message_id and reply_status in ('none', 'pending_approval', 'send_failed')
  returning reply_draft into v_draft;
  if not found then return jsonb_build_object('ok', false, 'reason', 'already_decided'); end if;

  insert into frontdesk.audit_log (message_id, event, detail)
  values (p_message_id, 'approved', jsonb_build_object('edited', v_text <> btrim(v_draft), 'text', v_text));
  return jsonb_build_object('ok', true, 'to', m.sender_email, 'text', v_text, 'subject',
    'Re: ' || regexp_replace(coalesce(nullif(m.subject, ''), 'your message'), '[\r\n]+', ' ', 'g'));
end $$;

create function frontdesk.reject_reply(p_message_id uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  update frontdesk.analyses set reply_status = 'rejected', decided_at = now()
   where message_id = p_message_id and reply_status in ('none', 'pending_approval', 'send_failed');
  if not found then return jsonb_build_object('ok', false, 'reason', 'already_decided'); end if;
  insert into frontdesk.audit_log (message_id, event) values (p_message_id, 'rejected');
  return jsonb_build_object('ok', true);
end $$;

-- Notes how the send went. Only for a reply that is being sent.
create function frontdesk.finish_send(p_message_id uuid, p_ok boolean, p_detail text default null)
returns void language plpgsql security definer set search_path = '' as $$
begin
  update frontdesk.analyses set reply_status = case when p_ok then 'sent' else 'send_failed' end
   where message_id = p_message_id and reply_status = 'approved';
  if not found then raise exception 'nothing was being sent for this message'; end if;
  insert into frontdesk.audit_log (message_id, event, detail)
  values (p_message_id, case when p_ok then 'sent' else 'send_failed' end,
          case when p_detail is null then '{}'::jsonb else jsonb_build_object('note', left(p_detail, 500)) end);
end $$;

revoke all on all functions in schema frontdesk from public, anon, authenticated, service_role;
grant execute on function frontdesk.inbox_list() to frontdesk_n8n;
grant execute on function frontdesk.claim_reply(uuid, text) to frontdesk_n8n;
grant execute on function frontdesk.reject_reply(uuid) to frontdesk_n8n;
grant execute on function frontdesk.finish_send(uuid, boolean, text) to frontdesk_n8n;
