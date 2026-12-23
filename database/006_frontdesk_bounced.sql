create or replace function frontdesk.inbox_list() returns jsonb
language sql security definer set search_path = '' as $$
  with item as (
    select m.id, m.channel, m.sender_name, m.sender_email, m.sender_phone, m.subject,
           left(m.body, 6000) as body, m.received_at, a.category, a.urgency, a.extracted,
           a.needs_person_reason, a.reply_draft, a.final_reply, a.reply_status, a.decided_at,
           frontdesk.can_email(m.sender_email) as can_email,
           -- Gmail's "could not deliver" notice, matched to the last email sent to that address before it.
           (a.reply_status = 'sent' and exists (
              select 1 from frontdesk.messages b
               where b.sender_email = 'mailer-daemon@googlemail.com'
                 and b.subject like 'Delivery Status Notification (Failure)%'
                 and b.received_at > a.decided_at and b.received_at < a.decided_at + interval '3 days'
                 and exists (select 1 from regexp_matches(lower(left(b.body, 600)), '[a-z0-9._%+-]+@[a-z0-9-]+(?:[.][a-z0-9-]+)+', 'g') r
                              where r[1] = lower(m.sender_email))
                 and not exists (
                   select 1 from frontdesk.messages m2 join frontdesk.analyses a2 on a2.message_id = m2.id
                    where a2.reply_status = 'sent' and lower(m2.sender_email) = lower(m.sender_email)
                      and a2.decided_at > a.decided_at and a2.decided_at < b.received_at))) as bounced,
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

