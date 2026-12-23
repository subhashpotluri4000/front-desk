-- Front Desk: bookings. The Google Calendar is the truth about what is free; this table stops two
-- approvals racing for one slot, and records what was booked.
alter table frontdesk.audit_log drop constraint audit_log_event_check;
alter table frontdesk.audit_log add constraint audit_log_event_check check (event in
  ('received', 'duplicate_ignored', 'sheet_saved', 'sheet_failed', 'analysed', 'analysis_failed',
   'approved', 'rejected', 'sent', 'send_failed', 'sheet_replied', 'sheet_reply_failed',
   'booked', 'booking_failed'));

create table frontdesk.bookings (
  message_id uuid primary key references frontdesk.messages(id),
  starts_at  timestamptz not null,
  status     text not null default 'claimed' check (status in ('claimed', 'booked')),
  event_id   text check (char_length(event_id) <= 1024),
  created_at timestamptz not null default now()
);
alter table frontdesk.bookings enable row level security;
revoke all on frontdesk.bookings from public, anon, authenticated, service_role;
-- Only one booking for a given time can be "in progress" at once.
create unique index bookings_one_claim_per_slot on frontdesk.bookings (starts_at) where status = 'claimed';

-- Step 1 of booking: take the slot. The calendar is read AFTER this, so a finished booking is seen there.
create function frontdesk.claim_booking(p_message_id uuid, p_starts timestamptz) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare m frontdesk.messages%rowtype; a frontdesk.analyses%rowtype;
begin
  select * into m from frontdesk.messages where id = p_message_id;
  if not found then return jsonb_build_object('ok', false, 'reason', 'unknown'); end if;
  select * into a from frontdesk.analyses where message_id = p_message_id;
  if not found or a.reply_status = 'rejected' then return jsonb_build_object('ok', false, 'reason', 'already_decided'); end if;
  if p_starts is null or p_starts <= now() or p_starts > now() + interval '120 days' then
    return jsonb_build_object('ok', false, 'reason', 'bad_time');
  end if;
  -- A claim left behind by a crash is dropped after 5 minutes.
  delete from frontdesk.bookings where status = 'claimed' and created_at < now() - interval '5 minutes';
  if exists (select 1 from frontdesk.bookings where message_id = p_message_id) then
    return jsonb_build_object('ok', false, 'reason', 'already_booked');
  end if;
  begin
    insert into frontdesk.bookings (message_id, starts_at) values (p_message_id, p_starts);
  exception when unique_violation then
    return jsonb_build_object('ok', false, 'reason', 'slot_taken');
  end;
  return jsonb_build_object('ok', true,
    'name', coalesce(nullif(m.sender_name, ''), a.extracted->>'name', m.sender_email, 'Patient'),
    'email', m.sender_email, 'phone', coalesce(nullif(m.sender_phone, ''), a.extracted->>'phone'),
    'service', coalesce(a.extracted->>'service', 'Appointment'));
end $$;

-- Step 2: the calendar entry was made, or it was not (then the slot is released).
create function frontdesk.finish_booking(p_message_id uuid, p_ok boolean, p_detail text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare v_start timestamptz;
begin
  if p_ok then
    update frontdesk.bookings set status = 'booked', event_id = left(p_detail, 1024)
     where message_id = p_message_id and status = 'claimed' returning starts_at into v_start;
  else
    delete from frontdesk.bookings where message_id = p_message_id and status = 'claimed' returning starts_at into v_start;
  end if;
  if v_start is null then raise exception 'nothing was being booked for this message'; end if;
  insert into frontdesk.audit_log (message_id, event, detail)
  values (p_message_id, case when p_ok then 'booked' else 'booking_failed' end,
          jsonb_build_object('starts_at', v_start, 'note', left(p_detail, 500)));
end $$;

-- What the inbox page shows: everything waiting, plus the last 20 decided.
create or replace function frontdesk.inbox_list() returns jsonb
language sql security definer set search_path = '' as $$
  with item as (
    select m.id, m.channel, m.sender_name, m.sender_email, m.sender_phone, m.subject,
           left(m.body, 6000) as body, m.received_at, a.category, a.urgency, a.extracted,
           a.needs_person_reason, a.reply_draft, a.final_reply, a.reply_status, a.decided_at,
           frontdesk.can_email(m.sender_email) as can_email,
           (select jsonb_build_object('starts_at', k.starts_at, 'status', k.status)
              from frontdesk.bookings k where k.message_id = m.id) as booking,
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

revoke all on function frontdesk.claim_booking(uuid, timestamptz), frontdesk.finish_booking(uuid, boolean, text)
  from public, anon, authenticated, service_role;
grant execute on function frontdesk.claim_booking(uuid, timestamptz) to frontdesk_n8n;
grant execute on function frontdesk.finish_booking(uuid, boolean, text) to frontdesk_n8n;
