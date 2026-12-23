-- Phase 5, step 2: WhatsApp messages are sorted, drafted and, after Approve, answered.
create table frontdesk.wa_state (
  one             boolean primary key default true check (one),
  since           timestamptz not null default now(),   -- older messages are left alone
  phone_number_id text check (phone_number_id ~ '^[0-9]{5,30}$')  -- which of our numbers to send from; not a secret
);
insert into frontdesk.wa_state default values;
create table frontdesk.wa_taken (
  message_id uuid primary key references frontdesk.messages(id) on delete cascade,
  at         timestamptz not null default now()
);
alter table frontdesk.wa_state enable row level security;
alter table frontdesk.wa_taken enable row level security;
revoke all on frontdesk.wa_state, frontdesk.wa_taken from public, anon, authenticated, service_role;

create or replace function public.fd_wa_receive(p jsonb) returns text
language plpgsql security definer set search_path = '' as $$
declare v_new boolean;
begin
  if (select count(*) from frontdesk.messages
       where channel = 'whatsapp' and received_at > now() - interval '24 hours') >= 200 then
    return 'daily_limit';
  end if;
  if p->>'via' ~ '^[0-9]{5,30}$' then
    update frontdesk.wa_state set phone_number_id = p->>'via' where one;  -- Supabase refuses an update without where
  end if;
  select i.is_new into v_new from frontdesk.ingest_message(jsonb_build_object(
    'channel', 'whatsapp', 'external_id', p->>'id', 'sender_phone', p->>'phone',
    'sender_name', p->>'name', 'body', p->>'body', 'sent_at', p->>'sent_at')) i;
  return case when v_new then 'saved' else 'duplicate' end;
end $$;

-- n8n asks: any new WhatsApp messages? Each one is handed out once.
create function frontdesk.take_whatsapp()
returns table (message_id uuid, channel text, name text, email text, phone text, subject text, message text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform pg_advisory_xact_lock(hashtextextended('frontdesk:whatsapp', 0));
  return query
  with due as (
    select m.id from frontdesk.messages m
     where m.channel = 'whatsapp' and m.received_at > (select since from frontdesk.wa_state)
       and not exists (select 1 from frontdesk.analyses a where a.message_id = m.id)
       and not exists (select 1 from frontdesk.wa_taken t where t.message_id = m.id)
     order by m.received_at limit 5),
  taken as (
    insert into frontdesk.wa_taken (message_id) select id from due returning message_id)
  select m.id, m.channel, m.sender_name, m.sender_email, m.sender_phone, m.subject, m.body
    from taken t join frontdesk.messages m on m.id = t.message_id order by m.received_at;
end $$;
revoke all on function frontdesk.take_whatsapp() from public, anon, authenticated, service_role;
grant execute on function frontdesk.take_whatsapp() to frontdesk_n8n;

-- Approve, now for both kinds of reply. WhatsApp only allows a free reply within 24 hours of their last message.
create or replace function frontdesk.claim_reply(p_message_id uuid, p_text text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  m frontdesk.messages%rowtype;
  v_text text := btrim(coalesce(p_text, ''));
  v_draft text;
  v_wa boolean;
  v_from text;
begin
  select * into m from frontdesk.messages where id = p_message_id;
  if not found then return jsonb_build_object('ok', false, 'reason', 'unknown'); end if;
  v_wa := m.channel = 'whatsapp';
  if v_text = '' or char_length(v_text) > (case when v_wa then 4096 else 5000 end) then
    return jsonb_build_object('ok', false, 'reason', 'bad_text');
  end if;
  if v_wa then
    select phone_number_id into v_from from frontdesk.wa_state;
    if v_from is null or coalesce(m.sender_phone, '') !~ '^\+[0-9]{6,20}$' then
      return jsonb_build_object('ok', false, 'reason', 'not_set_up');
    end if;
    if not exists (select 1 from frontdesk.messages o where o.channel = 'whatsapp' and o.sender_phone = m.sender_phone
                    and coalesce(o.sent_at, o.received_at) > now() - interval '23 hours 55 minutes') then
      return jsonb_build_object('ok', false, 'reason', 'window_closed');
    end if;
  elsif not frontdesk.can_email(m.sender_email) then
    return jsonb_build_object('ok', false, 'reason', 'no_email');
  end if;

  update frontdesk.analyses set reply_status = 'approved', final_reply = v_text, decided_at = now()
   where message_id = p_message_id and reply_status in ('none', 'pending_approval', 'send_failed')
  returning reply_draft into v_draft;
  if not found then return jsonb_build_object('ok', false, 'reason', 'already_decided'); end if;

  insert into frontdesk.audit_log (message_id, event, detail)
  values (p_message_id, 'approved', jsonb_build_object('edited', v_text <> btrim(v_draft), 'text', v_text));
  if v_wa then
    return jsonb_build_object('ok', true, 'channel', 'whatsapp', 'to', ltrim(m.sender_phone, '+'), 'from', v_from, 'text', v_text);
  end if;
  return jsonb_build_object('ok', true, 'channel', 'email', 'to', m.sender_email, 'text', v_text, 'subject',
    'Re: ' || regexp_replace(coalesce(nullif(m.subject, ''), 'your message'), '[\r\n]+', ' ', 'g'));
end $$;

-- The "Replied" mark in the sheet is matched by email, so it is skipped when there is none.
create or replace function frontdesk.replied_target(p_message_id uuid) returns jsonb
language sql security definer set search_path = '' as $$
  select jsonb_build_object('email', m.sender_email, 'mark', m.sender_email is not null and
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

-- Failed WhatsApp steps are retried like the others, and the summary no longer says "email" for every reply.
do $$
declare v text;
begin
  v := pg_get_functiondef('frontdesk.failing()'::regprocedure);
  if position('m.channel = ''web_form'' or ' in v) = 0 then raise exception 'failing() is not as expected'; end if;
  execute replace(v, 'm.channel = ''web_form'' or ',
    'm.channel = ''web_form'' or (m.channel = ''whatsapp'' and m.received_at > (select since from frontdesk.wa_state)) or ');
  execute replace(pg_get_functiondef('frontdesk.daily_summary()'::regprocedure), 'an email could not be sent', 'a reply could not be sent');
end $$;
