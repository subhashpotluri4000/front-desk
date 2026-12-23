-- Front Desk, Phase 1. Lives in its own schema (a locked section of the database).
-- n8n signs in as frontdesk_n8n, which can ONLY run the two functions at the bottom.
-- It cannot read, change or delete any table directly.

create schema if not exists frontdesk;
revoke all on schema frontdesk from public;

create table frontdesk.messages (
  id            uuid primary key default gen_random_uuid(),
  channel       text not null check (channel in ('email', 'web_form')),
  external_id   text not null check (char_length(external_id) between 1 and 200),
  content_hash  text not null,
  sender_name   text check (char_length(sender_name) <= 200),
  sender_email  text check (char_length(sender_email) <= 320),
  sender_phone  text check (char_length(sender_phone) <= 40),
  subject       text check (char_length(subject) <= 500),
  body          text not null check (char_length(body) <= 20000),
  body_was_cut  boolean not null default false,
  sent_at       timestamptz,
  received_at   timestamptz not null default now(),
  -- the same message id can exist only once per channel
  unique (channel, external_id)
);
create index messages_recent_hash on frontdesk.messages (channel, content_hash, received_at desc);

create table frontdesk.audit_log (
  id          bigint generated always as identity primary key,
  at          timestamptz not null default now(),
  message_id  uuid,  -- no foreign key: the log must outlive a message deleted on request
  event       text not null check (event in ('received', 'duplicate_ignored', 'sheet_saved', 'sheet_failed')),
  actor       text not null default session_user,
  detail      jsonb not null default '{}'::jsonb
);
create index audit_log_message on frontdesk.audit_log (message_id, id);

-- Row-level security on, with no policies: nobody gets rows unless a later phase allows it.
alter table frontdesk.messages  enable row level security;
alter table frontdesk.audit_log enable row level security;
revoke all on all tables in schema frontdesk from public, anon, authenticated, service_role;

-- The log can be added to, never edited or erased.
create function frontdesk.audit_log_is_append_only() returns trigger
language plpgsql set search_path = '' as $$
begin
  raise exception 'audit_log is append-only';
end $$;
create trigger audit_log_no_change before update or delete on frontdesk.audit_log
  for each row execute function frontdesk.audit_log_is_append_only();
create trigger audit_log_no_truncate before truncate on frontdesk.audit_log
  for each statement execute function frontdesk.audit_log_is_append_only();

-- Saves one incoming message and logs it. Safe to call twice with the same message.
create function frontdesk.ingest_message(msg jsonb)
returns table (message_id uuid, is_new boolean)
language plpgsql security definer set search_path = '' as $$
declare
  v_channel text := msg->>'channel';
  v_ext     text := nullif(btrim(msg->>'external_id'), '');
  v_body    text := coalesce(msg->>'body', '');
  v_hash    text;
  v_id      uuid;
begin
  if v_channel is null or v_ext is null then
    raise exception 'channel and external_id are required';
  end if;

  v_hash := encode(sha256(convert_to(jsonb_build_array(
    lower(btrim(msg->>'sender_email')), btrim(msg->>'sender_phone'),
    btrim(msg->>'subject'), btrim(v_body))::text, 'UTF8')), 'hex');

  -- Two identical requests at the same instant wait for each other here.
  perform pg_advisory_xact_lock(hashtextextended('frontdesk:' || v_channel || ':' || v_hash, 0));

  -- Web form only: the same words from the same person within 10 minutes is a re-send.
  if v_channel = 'web_form' then
    select m.id into v_id from frontdesk.messages m
     where m.channel = v_channel and m.content_hash = v_hash
       and m.received_at > now() - interval '10 minutes'
     order by m.received_at desc limit 1;
  end if;

  if v_id is null then
    insert into frontdesk.messages as m
      (channel, external_id, content_hash, sender_name, sender_email, sender_phone,
       subject, body, body_was_cut, sent_at)
    values
      (v_channel, v_ext, v_hash, left(msg->>'sender_name', 200), left(msg->>'sender_email', 320),
       left(msg->>'sender_phone', 40), left(msg->>'subject', 500), left(v_body, 20000),
       char_length(v_body) > 20000, (msg->>'sent_at')::timestamptz)
    on conflict (channel, external_id) do nothing
    returning m.id into v_id;

    if v_id is not null then
      insert into frontdesk.audit_log (message_id, event, detail)
      values (v_id, 'received', jsonb_build_object('channel', v_channel, 'external_id', v_ext));
      return query select v_id, true;
      return;
    end if;

    select m.id into v_id from frontdesk.messages m
     where m.channel = v_channel and m.external_id = v_ext;
  end if;

  insert into frontdesk.audit_log (message_id, event, detail)
  values (v_id, 'duplicate_ignored', jsonb_build_object('channel', v_channel, 'external_id', v_ext));
  return query select v_id, false;
end $$;

-- Lets n8n note what happened next. Only these two events, only for a real message.
create function frontdesk.log_sheet_result(p_message_id uuid, p_ok boolean, p_detail text default null)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from frontdesk.messages where id = p_message_id) then
    raise exception 'unknown message';
  end if;
  insert into frontdesk.audit_log (message_id, event, detail)
  values (p_message_id, case when p_ok then 'sheet_saved' else 'sheet_failed' end,
          case when p_detail is null then '{}'::jsonb else jsonb_build_object('note', left(p_detail, 500)) end);
end $$;

revoke all on all functions in schema frontdesk from public, anon, authenticated, service_role;

-- The login for n8n. It cannot sign in until you set a password (see START-HERE).
create role frontdesk_n8n nologin noinherit connection limit 10;
alter role frontdesk_n8n set statement_timeout = '15s';
grant usage on schema frontdesk to frontdesk_n8n;
grant execute on function frontdesk.ingest_message(jsonb) to frontdesk_n8n;
grant execute on function frontdesk.log_sheet_result(uuid, boolean, text) to frontdesk_n8n;
