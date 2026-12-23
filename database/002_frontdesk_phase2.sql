-- Front Desk, Phase 2: what the AI decided about each message.
-- Same rules as Phase 1: row-level security on, nobody but the two functions below can touch the table.

alter table frontdesk.audit_log drop constraint audit_log_event_check;
alter table frontdesk.audit_log add constraint audit_log_event_check check (event in
  ('received', 'duplicate_ignored', 'sheet_saved', 'sheet_failed', 'analysed', 'analysis_failed'));

create table frontdesk.analyses (
  id                  uuid primary key default gen_random_uuid(),
  message_id          uuid not null unique references frontdesk.messages(id) on delete cascade,
  category            text not null check (category in ('booking','question','new_lead','complaint','invoice','spam','other')),
  language            text not null check (language in ('en','te','hi','mixed','other')),
  urgency             text not null check (urgency in ('low','normal','high')),
  confidence          numeric(3,2) not null check (confidence between 0 and 1),
  extracted           jsonb not null default '{}'::jsonb,
  needs_person        boolean not null,
  needs_person_reason text check (char_length(needs_person_reason) <= 300),
  reply_draft         text not null default '' check (char_length(reply_draft) <= 2000),
  reply_status        text not null default 'none' check (reply_status in ('none','pending_approval')),
  facts_used          text[] not null default '{}',
  source              text not null check (source in ('ai','fallback')),
  model               text check (char_length(model) <= 100),
  input_tokens        integer check (input_tokens >= 0),
  output_tokens       integer check (output_tokens >= 0),
  created_at          timestamptz not null default now()
);
alter table frontdesk.analyses enable row level security;
revoke all on frontdesk.analyses from public, anon, authenticated, service_role;

-- n8n cannot read tables, so it gets the one message it was told about, nothing else.
create function frontdesk.get_message_for_analysis(p_message_id uuid)
returns table (message_id uuid, channel text, sender_name text, sender_email text, subject text, body text)
language sql security definer set search_path = '' as $$
  select m.id, m.channel, m.sender_name, m.sender_email, m.subject, m.body
    from frontdesk.messages m where m.id = p_message_id;
$$;

-- Saves the result once per message. Calling it twice changes nothing and logs nothing extra.
create function frontdesk.save_analysis(p jsonb)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v_id   uuid := (p->>'message_id')::uuid;
  v_draft text := coalesce(p->>'reply_draft', '');
  v_new  uuid;
begin
  if not exists (select 1 from frontdesk.messages where id = v_id) then
    raise exception 'unknown message';
  end if;
  insert into frontdesk.analyses
    (message_id, category, language, urgency, confidence, extracted, needs_person, needs_person_reason,
     reply_draft, reply_status, facts_used, source, model, input_tokens, output_tokens)
  values
    (v_id, p->>'category', p->>'language', p->>'urgency', (p->>'confidence')::numeric,
     coalesce(p->'extracted', '{}'::jsonb), (p->>'needs_person')::boolean, left(p->>'needs_person_reason', 300),
     v_draft, case when v_draft <> '' then 'pending_approval' else 'none' end,
     coalesce(array(select jsonb_array_elements_text(coalesce(p->'facts_used', '[]'::jsonb))), '{}'),
     p->>'source', left(p->>'model', 100), (p->>'input_tokens')::integer, (p->>'output_tokens')::integer)
  on conflict (message_id) do nothing
  returning message_id into v_new;

  if v_new is null then return false; end if;
  insert into frontdesk.audit_log (message_id, event, detail)
  values (v_id, 'analysed', jsonb_build_object(
    'category', p->>'category', 'confidence', (p->>'confidence')::numeric,
    'needs_person', (p->>'needs_person')::boolean, 'source', p->>'source',
    'tokens_in', (p->>'input_tokens')::integer, 'tokens_out', (p->>'output_tokens')::integer));
  return true;
end $$;

create function frontdesk.log_analysis_failed(p_message_id uuid, p_detail text default null)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from frontdesk.messages where id = p_message_id) then
    raise exception 'unknown message';
  end if;
  insert into frontdesk.audit_log (message_id, event, detail)
  values (p_message_id, 'analysis_failed',
          case when p_detail is null then '{}'::jsonb else jsonb_build_object('note', left(p_detail, 500)) end);
end $$;

revoke all on all functions in schema frontdesk from public, anon, authenticated, service_role;
grant execute on function frontdesk.get_message_for_analysis(uuid) to frontdesk_n8n;
grant execute on function frontdesk.save_analysis(jsonb) to frontdesk_n8n;
grant execute on function frontdesk.log_analysis_failed(uuid, text) to frontdesk_n8n;
