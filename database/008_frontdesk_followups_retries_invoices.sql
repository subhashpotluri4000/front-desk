-- Phase 3, last part: follow-ups, retries with a list of what still failed, and invoices.

alter table frontdesk.audit_log drop constraint audit_log_event_check;
alter table frontdesk.audit_log add constraint audit_log_event_check check (event in
  ('received', 'duplicate_ignored', 'sheet_saved', 'sheet_failed', 'analysed', 'analysis_failed',
   'approved', 'rejected', 'sent', 'send_failed', 'sheet_replied', 'sheet_reply_failed',
   'booked', 'booking_failed', 'followup_created', 'invoice_read', 'invoice_failed'));
alter table frontdesk.messages drop constraint messages_channel_check;
alter table frontdesk.messages add constraint messages_channel_check check (channel in ('email', 'web_form', 'follow_up'));
alter table frontdesk.analyses drop constraint analyses_source_check;
alter table frontdesk.analyses add constraint analyses_source_check check (source in ('ai', 'fallback', 'rule'));

-- ---- Follow-ups ----
-- A polite draft when someone we answered has said nothing for 2 days. It waits for approval like any reply.
create function frontdesk.make_followups() returns integer
language plpgsql security definer set search_path = '' as $$
declare r record; v_id uuid; v_n integer := 0;
begin
  perform pg_advisory_xact_lock(hashtextextended('frontdesk:followups', 0));
  for r in
    select m.*, a.category, a.language, a.final_reply
      from frontdesk.messages m join frontdesk.analyses a on a.message_id = m.id
     where m.channel <> 'follow_up' and a.reply_status = 'sent'
       and a.category in ('booking', 'question', 'new_lead')
       and a.decided_at < now() - interval '2 days' and a.decided_at > now() - interval '7 days'
       and frontdesk.can_email(m.sender_email)
       -- nothing from them since, no newer reply to them, no appointment, no bounce, no recent follow-up
       and not exists (select 1 from frontdesk.messages o where lower(o.sender_email) = lower(m.sender_email)
                        and o.channel <> 'follow_up' and o.received_at > a.decided_at)
       and not exists (select 1 from frontdesk.messages o join frontdesk.analyses b on b.message_id = o.id
                        where lower(o.sender_email) = lower(m.sender_email) and o.id <> m.id
                          and b.reply_status = 'sent' and b.decided_at > a.decided_at)
       and not exists (select 1 from frontdesk.bookings k join frontdesk.messages o on o.id = k.message_id
                        where lower(o.sender_email) = lower(m.sender_email))
       and not exists (select 1 from frontdesk.messages b where b.sender_email = 'mailer-daemon@googlemail.com'
                        and b.received_at > a.decided_at and strpos(lower(b.body), lower(m.sender_email)) > 0)
       and not exists (select 1 from frontdesk.messages o where o.channel = 'follow_up'
                        and lower(o.sender_email) = lower(m.sender_email) and o.received_at > now() - interval '30 days')
     order by a.decided_at desc
  loop
    continue when exists (select 1 from frontdesk.messages o where o.channel = 'follow_up'
                           and lower(o.sender_email) = lower(r.sender_email) and o.received_at > now() - interval '30 days');
    insert into frontdesk.messages (channel, external_id, content_hash, sender_name, sender_email, sender_phone, subject, body)
    values ('follow_up', 'followup:' || r.id, 'followup:' || r.id, r.sender_name, r.sender_email, r.sender_phone, r.subject,
            left('No reply for 2 days. They first wrote:' || E'\n' || r.body, 3000))
    on conflict (channel, external_id) do nothing returning id into v_id;
    continue when v_id is null;
    insert into frontdesk.analyses (message_id, category, language, urgency, confidence, needs_person, reply_draft, reply_status, source)
    values (v_id, r.category, r.language, 'normal', 1, false,
            'Hello ' || coalesce(nullif(r.sender_name, ''), 'there') || E',\n\nWe wrote to you a few days ago and wanted to check if you still need any help. '
            || E'You can reply here or call us during opening hours.\n\nKaveri Lane Dental', 'pending_approval', 'rule');
    insert into frontdesk.audit_log (message_id, event, detail) values (v_id, 'followup_created', jsonb_build_object('after', r.id));
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

-- ---- Retries ----
create table frontdesk.retries (
  message_id uuid not null references frontdesk.messages(id) on delete cascade,
  step       text not null check (step in ('ai', 'sheet', 'invoice')),
  attempts   integer not null default 0,
  last_at    timestamptz not null default now(),
  primary key (message_id, step)
);
-- Only messages from now on are retried, so old test messages are left alone.
create table frontdesk.retry_since (at timestamptz not null default now());
insert into frontdesk.retry_since default values;
alter table frontdesk.retries enable row level security;
alter table frontdesk.retry_since enable row level security;
revoke all on frontdesk.retries, frontdesk.retry_since from public, anon, authenticated, service_role;

-- What is still not done, 10 minutes after it arrived.
create function frontdesk.failing() returns table (message_id uuid, step text)
language sql security definer set search_path = '' as $$
  with recent as (
    select m.* from frontdesk.messages m
     where m.channel <> 'follow_up' and (m.channel = 'web_form' or frontdesk.can_email(m.sender_email))
       and m.received_at < now() - interval '10 minutes' and m.received_at > now() - interval '7 days'
       and m.received_at > (select at from frontdesk.retry_since limit 1))
  select r.id, 'ai' from recent r left join frontdesk.analyses a on a.message_id = r.id
   where a.message_id is null
      or (a.source = 'fallback' and a.reply_status = 'none' and a.needs_person_reason = 'the AI service did not answer')
  union all
  select r.id, 'sheet' from recent r
   where not exists (select 1 from frontdesk.audit_log l where l.message_id = r.id and l.event = 'sheet_saved')
  union all
  select r.id, 'invoice' from recent r
   where (select l.event from frontdesk.audit_log l where l.message_id = r.id and l.event in ('invoice_read', 'invoice_failed')
           order by l.id desc limit 1) = 'invoice_failed'
$$;

-- n8n asks: what should I try again now? Each step is tried 3 more times at most.
create function frontdesk.take_retries()
returns table (step text, message_id uuid, channel text, name text, email text, phone text, subject text, message text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
begin
  perform pg_advisory_xact_lock(hashtextextended('frontdesk:retries', 0));
  perform frontdesk.make_followups();
  return query
  with due as (
    select f.message_id, f.step from frontdesk.failing() f
      left join frontdesk.retries t on t.message_id = f.message_id and t.step = f.step
     where t.message_id is null or (t.attempts < 3 and t.last_at < now() - t.attempts * interval '10 minutes')
     limit 6),
  counted as (
    insert into frontdesk.retries as t (message_id, step, attempts) select d.message_id, d.step, 1 from due d
    on conflict (message_id, step) do update set attempts = t.attempts + 1, last_at = now()
    returning t.message_id, t.step),
  cleared as (
    -- an "AI did not answer" placeholder is removed so the new answer can take its place
    delete from frontdesk.analyses a using counted c
     where c.step = 'ai' and a.message_id = c.message_id and a.source = 'fallback')
  select c.step, m.id, m.channel, m.sender_name, m.sender_email, m.sender_phone, m.subject, m.body
    from counted c join frontdesk.messages m on m.id = c.message_id;
end $$;

-- ---- Invoices ----
create table frontdesk.invoices (
  message_id     uuid primary key references frontdesk.messages(id) on delete cascade,
  supplier_email text not null,
  supplier       text check (char_length(supplier) <= 200),
  invoice_number text check (char_length(invoice_number) <= 60),
  invoice_date   text check (char_length(invoice_date) <= 10),
  due_date       text check (char_length(due_date) <= 10),
  amount         numeric(14,2),
  currency       text check (char_length(currency) <= 8),
  account_hash   text,          -- the account number itself is never kept, only a fingerprint
  account_last4  text check (char_length(account_last4) <= 4),
  duplicate      boolean not null,
  bank_changed   boolean not null,
  sheet_written  boolean not null default false,
  created_at     timestamptz not null default now()
);
alter table frontdesk.invoices enable row level security;
revoke all on frontdesk.invoices from public, anon, authenticated, service_role;

-- Should this email's PDF be read? Returns its Gmail id, or nothing.
create function frontdesk.invoice_target(p_message_id uuid) returns text
language sql security definer set search_path = '' as $$
  select m.external_id from frontdesk.messages m join frontdesk.analyses a on a.message_id = m.id
   where m.id = p_message_id and m.channel = 'email' and frontdesk.can_email(m.sender_email)
     and a.category in ('invoice', 'other')
     and not exists (select 1 from frontdesk.invoices i where i.message_id = m.id and i.sheet_written)
$$;

create function frontdesk.save_invoice(p jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_id uuid := (p->>'message_id')::uuid;
  v_from text; v_acct text; v_hash text; v_first text; v_num text; i frontdesk.invoices%rowtype;
begin
  select lower(m.sender_email) into v_from from frontdesk.messages m where m.id = v_id;
  if v_from is null then raise exception 'unknown message'; end if;
  perform pg_advisory_xact_lock(hashtextextended('frontdesk:invoice:' || v_from, 0));
  v_acct := nullif(upper(regexp_replace(coalesce(p->>'account_number', ''), '[^0-9A-Za-z]', '', 'g')), '');
  v_hash := encode(sha256(convert_to(v_acct, 'UTF8')), 'hex');
  v_num  := nullif(upper(btrim(left(coalesce(p->>'invoice_number', ''), 60))), '');
  select o.account_hash into v_first from frontdesk.invoices o
   where o.supplier_email = v_from and o.account_hash is not null and o.message_id <> v_id order by o.created_at limit 1;
  insert into frontdesk.invoices (message_id, supplier_email, supplier, invoice_number, invoice_date, due_date, amount, currency,
                                  account_hash, account_last4, duplicate, bank_changed)
  values (v_id, v_from, left(p->>'supplier', 200), v_num, left(p->>'invoice_date', 10), left(p->>'due_date', 10),
          case when p->>'amount' ~ '^[0-9]{1,11}(\.[0-9]+)?$' then (p->>'amount')::numeric end, left(p->>'currency', 8),
          v_hash, right(v_acct, 4),
          v_num is not null and exists (select 1 from frontdesk.invoices o where o.supplier_email = v_from
                                         and o.invoice_number = v_num and o.message_id <> v_id),
          v_hash is not null and v_first is not null and v_hash <> v_first)
  on conflict (message_id) do nothing;
  select * into i from frontdesk.invoices where message_id = v_id;
  update frontdesk.analyses set needs_person = true, needs_person_reason =
      case when i.bank_changed then 'Bank details changed. Possible fraud: phone the supplier before paying'
           when i.duplicate then 'This invoice number was already received. Do not pay twice'
           else 'Invoice: check it before paying' end
   where message_id = v_id;
  return jsonb_build_object('supplier', coalesce(i.supplier, ''), 'supplier_email', i.supplier_email,
    'invoice_number', coalesce(i.invoice_number, ''), 'invoice_date', coalesce(i.invoice_date, ''),
    'due_date', coalesce(i.due_date, ''), 'amount', coalesce(i.amount::text, ''), 'currency', coalesce(i.currency, ''),
    'account_ends', coalesce(i.account_last4, ''),
    'warning', concat_ws('; ', case when i.bank_changed then 'BANK DETAILS CHANGED' end, case when i.duplicate then 'DUPLICATE' end));
end $$;

create function frontdesk.finish_invoice(p_message_id uuid, p_ok boolean, p_detail text default null) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if p_ok then update frontdesk.invoices set sheet_written = true where message_id = p_message_id; end if;
  insert into frontdesk.audit_log (message_id, event, detail)
  values (p_message_id, case when p_ok then 'invoice_read' else 'invoice_failed' end,
          case when p_detail is null then '{}'::jsonb else jsonb_build_object('note', left(p_detail, 500)) end);
end $$;

revoke all on function frontdesk.make_followups(), frontdesk.failing(), frontdesk.take_retries(), frontdesk.invoice_target(uuid),
  frontdesk.save_invoice(jsonb), frontdesk.finish_invoice(uuid, boolean, text) from public, anon, authenticated, service_role;
grant execute on function frontdesk.take_retries(), frontdesk.invoice_target(uuid), frontdesk.save_invoice(jsonb),
  frontdesk.finish_invoice(uuid, boolean, text) to frontdesk_n8n;

-- ---- The inbox and the daily summary learn about all of this ----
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
           (select jsonb_build_object('supplier', v.supplier, 'invoice_number', v.invoice_number, 'amount', v.amount,
                     'currency', v.currency, 'invoice_date', v.invoice_date, 'due_date', v.due_date,
                     'account_ends', v.account_last4, 'duplicate', v.duplicate, 'bank_changed', v.bank_changed,
                     'in_sheet', v.sheet_written)
              from frontdesk.invoices v where v.message_id = m.id) as invoice,
           (select jsonb_build_object('starts_at', k.starts_at, 'status', k.status)
              from frontdesk.bookings k where k.message_id = m.id) as booking,
           (a.reply_status in ('pending_approval', 'send_failed', 'approved')
             or (a.reply_status = 'none' and a.needs_person)) as waiting,
           (select jsonb_agg(jsonb_build_object('at', l.at, 'event', l.event) order by l.id)
              from frontdesk.audit_log l where l.message_id = m.id) as history
      from frontdesk.messages m join frontdesk.analyses a on a.message_id = m.id
  )
  select jsonb_build_object(
    'failed', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'step', f.step, 'who',
                    coalesce(m.sender_name, m.sender_email, m.sender_phone, 'Unknown'), 'phone', m.sender_phone,
                    'subject', m.subject, 'body', left(m.body, 600), 'received_at', m.received_at) order by m.received_at desc)
                  from frontdesk.failing() f
                  join frontdesk.retries t on t.message_id = f.message_id and t.step = f.step
                  join frontdesk.messages m on m.id = f.message_id
                 where t.attempts >= 3 and t.last_at < now() - interval '5 minutes'), '[]'::jsonb),
    'waiting', coalesce((select jsonb_agg(to_jsonb(w) order by w.received_at desc)
                  from (select * from item where waiting order by received_at desc limit 100) w), '[]'::jsonb),
    'decided', coalesce((select jsonb_agg(to_jsonb(d) order by d.decided_at desc)
                  from (select * from item where reply_status in ('sent', 'rejected')
                        order by decided_at desc limit 20) d), '[]'::jsonb));
$$;


create or replace function frontdesk.daily_summary() returns jsonb
language sql security definer set search_path = '' as $$
  with box as (select frontdesk.inbox_list() as j),
  one as (select (now() at time zone 'Asia/Kolkata')::date as today),
  fresh as (
    select a.category, count(*) as n from frontdesk.messages m join frontdesk.analyses a on a.message_id = m.id
     where m.received_at > now() - interval '24 hours' and m.channel <> 'follow_up' group by a.category),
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
       and event in ('send_failed', 'sheet_failed', 'sheet_reply_failed', 'analysis_failed', 'booking_failed', 'invoice_failed')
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
      'INVOICES WITH WARNINGS IN THE LAST 24 HOURS: ' || (select count(*) from frontdesk.invoices
          where created_at > now() - interval '24 hours' and (duplicate or bank_changed)),
      '',
      'APPOINTMENTS TOMORROW: ' || (select count(*) from tomorrow),
      (select string_agg('- ' || to_char(starts_at at time zone 'Asia/Kolkata', 'FMHH12:MI am') || '  '
                 || left(regexp_replace(name, '\s+', ' ', 'g'), 60) || coalesce(', ' || left(phone, 40), ''), E'\n' order by starts_at) from tomorrow),
      '',
      'PROBLEMS IN THE LAST 24 HOURS: ' || coalesce((select sum(n) from failed), 0),
      (select string_agg('- ' || case event
                 when 'send_failed' then 'an email could not be sent' when 'booking_failed' then 'a booking was not made'
                 when 'analysis_failed' then 'the AI step failed' when 'invoice_failed' then 'an invoice could not be read' else 'the CRM sheet was not updated' end
                 || ': ' || n, E'\n' order by event) from failed),
      '',
      'Open the inbox: http://localhost:8080/inbox/'))
  from one;
$$;
