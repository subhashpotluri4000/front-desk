-- One plain-text summary for the owner. Customer names are cut to one short line.
create function frontdesk.daily_summary() returns jsonb
language sql security definer set search_path = '' as $$
  with box as (select frontdesk.inbox_list() as j),
  one as (select (now() at time zone 'Asia/Kolkata')::date as today),
  fresh as (
    select a.category, count(*) as n from frontdesk.messages m join frontdesk.analyses a on a.message_id = m.id
     where m.received_at > now() - interval '24 hours' group by a.category),
  waiting as (
    select w, row_number() over () as n from box, jsonb_array_elements(box.j->'waiting') w),
  lost as (
    select d from box, jsonb_array_elements(box.j->'decided') d
     where d->>'bounced' = 'true' and (d->>'decided_at')::timestamptz > now() - interval '24 hours'),
  tomorrow as (
    select k.starts_at, coalesce(nullif(m.sender_name, ''), a.extracted->>'name', m.sender_email, 'Patient') as name,
           coalesce(nullif(m.sender_phone, ''), a.extracted->>'phone') as phone
      from frontdesk.bookings k join frontdesk.messages m on m.id = k.message_id
      join frontdesk.analyses a on a.message_id = m.id, one
     where k.status = 'booked' and (k.starts_at at time zone 'Asia/Kolkata')::date = one.today + 1),
  failed as (
    select event, count(*) as n from frontdesk.audit_log
     where at > now() - interval '24 hours'
       and event in ('send_failed', 'sheet_failed', 'sheet_reply_failed', 'analysis_failed', 'booking_failed')
     group by event)
  select jsonb_build_object(
    'subject', 'Front Desk summary, ' || to_char(one.today, 'FMDD FMMonth'),
    'text', concat_ws(E'\n',
      'NEW MESSAGES IN THE LAST 24 HOURS: ' || coalesce((select sum(n) from fresh), 0),
      (select string_agg('- ' || replace(category, '_', ' ') || ': ' || n, E'\n' order by n desc, category) from fresh),
      '',
      'WAITING FOR YOUR APPROVAL: ' || (select count(*) from waiting),
      (select string_agg('- ' || left(regexp_replace(coalesce(w->>'sender_name', w->>'sender_email', 'Unknown'), '\s+', ' ', 'g'), 60)
                 || ' (' || replace(w->>'category', '_', ' ') || ')', E'\n' order by n) from waiting where n <= 10),
      '',
      'NOT DELIVERED, PLEASE CALL: ' || (select count(*) from lost),
      (select string_agg('- ' || left(regexp_replace(coalesce(d->>'sender_name', d->>'sender_email'), '\s+', ' ', 'g'), 60)
                 || ', ' || left(coalesce(d->>'sender_phone', d->'extracted'->>'phone', 'no phone number'), 40), E'\n') from lost),
      '',
      'APPOINTMENTS TOMORROW: ' || (select count(*) from tomorrow),
      (select string_agg('- ' || to_char(starts_at at time zone 'Asia/Kolkata', 'FMHH12:MI am') || '  '
                 || left(regexp_replace(name, '\s+', ' ', 'g'), 60) || coalesce(', ' || left(phone, 40), ''), E'\n' order by starts_at) from tomorrow),
      '',
      'PROBLEMS IN THE LAST 24 HOURS: ' || coalesce((select sum(n) from failed), 0),
      (select string_agg('- ' || case event
                 when 'send_failed' then 'an email could not be sent' when 'booking_failed' then 'a booking was not made'
                 when 'analysis_failed' then 'the AI step failed' else 'the CRM sheet was not updated' end
                 || ': ' || n, E'\n' order by event) from failed),
      '',
      'Open the inbox: http://localhost:8080/inbox/'))
  from one;
$$;
revoke all on function frontdesk.daily_summary() from public, anon, authenticated, service_role;
grant execute on function frontdesk.daily_summary() to frontdesk_n8n;
