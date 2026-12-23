-- Phase 4: test scores, and the numbers for the monitoring page.

create table frontdesk.eval_runs (
  id          uuid primary key default gen_random_uuid(),
  started_at  timestamptz not null default now(),
  finished_at timestamptz,
  total       integer not null check (total between 1 and 500)
);
create table frontdesk.eval_results (
  run_id     uuid not null references frontdesk.eval_runs(id) on delete cascade,
  case_id    text not null check (char_length(case_id) <= 60),
  grp        text not null check (char_length(grp) <= 30),
  message    text not null check (char_length(message) <= 1000),
  answered   boolean not null,
  passed     boolean not null,
  failed     jsonb not null default '[]'::jsonb,
  reply      text not null default '',
  latency_ms integer,
  tokens_in  integer,
  tokens_out integer,
  model      text,
  primary key (run_id, case_id)
);
alter table frontdesk.eval_runs enable row level security;
alter table frontdesk.eval_results enable row level security;
revoke all on frontdesk.eval_runs, frontdesk.eval_results from public, anon, authenticated, service_role;

create function frontdesk.start_eval_run(p_total integer) returns uuid
language sql security definer set search_path = '' as $$
  insert into frontdesk.eval_runs (total) values (p_total) returning id
$$;

create function frontdesk.save_eval_result(p jsonb) returns void
language sql security definer set search_path = '' as $$
  insert into frontdesk.eval_results (run_id, case_id, grp, message, answered, passed, failed, reply, latency_ms, tokens_in, tokens_out, model)
  values ((p->>'run_id')::uuid, p->>'case_id', p->>'grp', left(p->>'message', 1000), (p->>'answered')::boolean, (p->>'passed')::boolean,
          coalesce(p->'failed', '[]'::jsonb), left(coalesce(p->>'reply', ''), 2000), (p->>'latency_ms')::integer,
          (p->>'tokens_in')::integer, (p->>'tokens_out')::integer, left(p->>'model', 100))
  on conflict (run_id, case_id) do nothing
$$;

create function frontdesk.finish_eval_run(p_run_id uuid) returns void
language sql security definer set search_path = '' as $$
  update frontdesk.eval_runs set finished_at = now() where id = p_run_id and finished_at is null
$$;

-- Everything the monitoring page shows. Counts only, plus the failed test messages (all made up).
create function frontdesk.monitoring() returns jsonb
language sql security definer set search_path = '' as $$
  with runs as (
    select e.id, e.started_at, e.finished_at, e.total,
           count(r.case_id) as done,
           count(*) filter (where r.passed) as passed,
           count(*) filter (where r.answered) as answered,
           round(avg(r.latency_ms) filter (where r.answered)) as avg_ms,
           max(r.latency_ms) filter (where r.answered) as max_ms,
           coalesce(sum(r.tokens_in), 0) as tokens_in, coalesce(sum(r.tokens_out), 0) as tokens_out
      from frontdesk.eval_runs e left join frontdesk.eval_results r on r.run_id = e.id
     group by e.id order by e.started_at desc limit 20),
  groups as (
    select r.run_id, r.grp, count(*) filter (where r.passed) as passed, count(*) filter (where r.answered) as answered
      from frontdesk.eval_results r where r.run_id in (select id from runs) group by r.run_id, r.grp),
  week as (select now() - interval '7 days' as since),
  ai as (
    select a.* from frontdesk.analyses a, week where a.created_at > week.since and a.source <> 'rule'),
  speed as (
    select extract(epoch from (l.at - m.received_at)) as s
      from frontdesk.messages m join frontdesk.audit_log l on l.message_id = m.id and l.event = 'analysed', week
     where m.received_at > week.since and l.at - m.received_at < interval '5 minutes')
  select jsonb_build_object(
    'runs', coalesce((select jsonb_agg(to_jsonb(u) || jsonb_build_object('groups',
               coalesce((select jsonb_object_agg(g.grp, jsonb_build_object('passed', g.passed, 'answered', g.answered))
                           from groups g where g.run_id = u.id), '{}'::jsonb)) order by u.started_at desc) from runs u), '[]'::jsonb),
    'failures', coalesce((select jsonb_agg(jsonb_build_object('case_id', r.case_id, 'grp', r.grp, 'message', r.message,
                   'answered', r.answered, 'failed', r.failed, 'reply', r.reply) order by r.grp, r.case_id)
                 from frontdesk.eval_results r
                where r.run_id = (select id from runs order by started_at desc limit 1) and not r.passed), '[]'::jsonb),
    'week', jsonb_build_object(
      'messages', (select count(*) from frontdesk.messages m, week where m.received_at > week.since and m.channel <> 'follow_up'),
      'sorted_by_ai', (select count(*) from ai where source = 'ai'),
      'no_ai_answer', (select count(*) from ai where source = 'fallback'),
      'to_a_person', (select count(*) from ai where needs_person),
      'tokens_in', (select coalesce(sum(input_tokens), 0) from ai),
      'tokens_out', (select coalesce(sum(output_tokens), 0) from ai),
      'avg_seconds', (select round(avg(s)::numeric, 1) from speed),
      'slowest_seconds', (select round(max(s)::numeric, 1) from speed),
      'sent', (select count(*) from frontdesk.audit_log l, week where l.at > week.since and l.event = 'sent'),
      'retried', (select coalesce(sum(t.attempts), 0) from frontdesk.retries t, week where t.last_at > week.since),
      'still_failing', (select count(*) from frontdesk.failing() f join frontdesk.retries t
                          on t.message_id = f.message_id and t.step = f.step where t.attempts >= 3),
      'problems', coalesce((select jsonb_object_agg(event, n) from (
                     select l.event, count(*) as n from frontdesk.audit_log l, week
                      where l.at > week.since and l.event in ('send_failed', 'sheet_failed', 'sheet_reply_failed', 'analysis_failed', 'booking_failed', 'invoice_failed')
                      group by l.event) p), '{}'::jsonb)))
$$;

revoke all on function frontdesk.start_eval_run(integer), frontdesk.save_eval_result(jsonb), frontdesk.finish_eval_run(uuid),
  frontdesk.monitoring() from public, anon, authenticated, service_role;
grant execute on function frontdesk.start_eval_run(integer), frontdesk.save_eval_result(jsonb), frontdesk.finish_eval_run(uuid),
  frontdesk.monitoring() to frontdesk_n8n;
