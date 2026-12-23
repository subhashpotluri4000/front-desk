#!/bin/bash
# Runs against a throw-away local database, never the real one. Needs PGHOST/PGPORT/PGUSER set.
A="psql -XqAt -v ON_ERROR_STOP=1 -d fdtest"; N="env PGUSER=frontdesk_n8n PGPASSWORD=$FD_TEST_PW psql -XqAt -v ON_ERROR_STOP=1 -d fdtest"
p=0;f=0; ok(){ if [ "$2" = "$3" ]; then echo "PASS  $1"; p=$((p+1)); else echo "FAIL  $1 (got: $2 | wanted: $3)"; f=$((f+1)); fi; }
no(){ if out=$($N -c "$2" 2>&1); then echo "FAIL  $1 (was allowed)"; f=$((f+1)); else echo "PASS  $1"; p=$((p+1)); fi; }
g(){ $N -F, -c "select is_new from frontdesk.ingest_message('$1'::jsonb)"; }
M='{"channel":"email","external_id":"gm-1","sender_email":"asha@example.com","body":"What does a cleaning cost?"}'
ok "first email is saved" "$(g "$M")" t
ok "same email again is ignored" "$(g "$M")" f
ok "only one row exists" "$($A -c "select count(*) from frontdesk.messages where external_id='gm-1'")" 1
ok "both attempts are in the log" "$($A -c "select string_agg(event,',' order by id) from frontdesk.audit_log")" received,duplicate_ignored
for i in $(seq 1 10); do g "{\"channel\":\"web_form\",\"external_id\":\"race-$i\",\"sender_email\":\"r@example.com\",\"body\":\"Is Saturday free?\"}" >/dev/null & done; wait
ok "10 identical form posts at the same instant give one row" "$($A -c "select count(*) from frontdesk.messages where body='Is Saturday free?'")" 1
for i in $(seq 1 10); do g '{"channel":"email","external_id":"same-id","sender_email":"'$i'@example.com","body":"x'$i'"}' >/dev/null & done; wait
ok "10 posts sharing one id give one row" "$($A -c "select count(*) from frontdesk.messages where external_id='same-id'")" 1
ok "a very long message is cut and marked" "$($N -c "select is_new from frontdesk.ingest_message(jsonb_build_object('channel','email','external_id','long','body',repeat('a',50000)))" ; $A -c "select char_length(body)||body_was_cut::text from frontdesk.messages where external_id='long'")" $'t\n20000true'
g '{"channel":"email","external_id":"inj","body":"'"''); drop table frontdesk.messages; --"'"}' >/dev/null
ok "SQL inside a message is just text" "$($A -c "select count(*) from frontdesk.messages where external_id='inj'")" 1
no "n8n login cannot read messages" "select * from frontdesk.messages"
no "n8n login cannot read the log" "select * from frontdesk.audit_log"
no "n8n login cannot delete the log" "delete from frontdesk.audit_log"
no "n8n login cannot read another app's table" "select * from public.documents"
no "unknown channel is refused" "select * from frontdesk.ingest_message('{\"channel\":\"fax\",\"external_id\":\"1\",\"body\":\"x\"}')"
no "log entry for a message that does not exist is refused" "select frontdesk.log_sheet_result(gen_random_uuid(), true)"
for r in anon authenticated service_role; do ok "$r has no access" "$($A -c "set role $r; select count(*) from frontdesk.messages" 2>&1 | grep -c 'permission denied')" 1; done
ok "even the admin cannot edit the log" "$($A -c "update frontdesk.audit_log set event='received'" 2>&1 | grep -c append-only)" 1
ok "even the admin cannot empty the log" "$($A -c "truncate frontdesk.audit_log" 2>&1 | grep -c append-only)" 1
ok "row-level security is on for the first two tables" "$($A -c "select count(*) from pg_class where relnamespace='frontdesk'::regnamespace and relkind='r' and relrowsecurity and relname in ('messages','audit_log')")" 2

# ---- Phase 2: what the AI decided ----
MID=$($N -c "select message_id from frontdesk.ingest_message('{\"channel\":\"email\",\"external_id\":\"p2-1\",\"sender_email\":\"asha@example.com\",\"body\":\"Is Saturday free?\"}'::jsonb)")
A1='{"message_id":"'$MID'","category":"question","language":"en","urgency":"normal","confidence":0.9,"extracted":{"name":null},"needs_person":false,"reply_draft":"We are open Monday to Saturday.","facts_used":["F1"],"source":"ai","model":"m","input_tokens":10,"output_tokens":5}'
ok "n8n can read just the one message it was told about" "$($N -c "select body from frontdesk.get_message_for_analysis('$MID')")" "Is Saturday free?"
ok "first analysis is saved" "$($N -c "select frontdesk.save_analysis('$A1'::jsonb)")" t
ok "same analysis again is ignored" "$($N -c "select frontdesk.save_analysis('$A1'::jsonb)")" f
ok "one analysis row per message" "$($A -c "select count(*) from frontdesk.analyses where message_id='$MID'")" 1
ok "a draft is marked as waiting for approval" "$($A -c "select reply_status from frontdesk.analyses where message_id='$MID'")" pending_approval
ok "the log has one analysed entry" "$($A -c "select count(*) from frontdesk.audit_log where message_id='$MID' and event='analysed'")" 1
no "a made-up category is refused" "select frontdesk.save_analysis(jsonb_set('$A1'::jsonb,'{category}','\"refund_now\"'))"
no "confidence above 1 is refused" "select frontdesk.save_analysis(jsonb_set('$A1'::jsonb,'{confidence}','7'))"
no "an analysis for a message that does not exist is refused" "select frontdesk.save_analysis(jsonb_set('$A1'::jsonb,'{message_id}','\"00000000-0000-0000-0000-000000000000\"'))"
no "n8n login cannot read analyses" "select * from frontdesk.analyses"
no "n8n login cannot change an analysis" "update frontdesk.analyses set category='spam'"
ok "analysis failure can be logged" "$($N -c "select frontdesk.log_analysis_failed('$MID','test')" >/dev/null; $A -c "select count(*) from frontdesk.audit_log where event='analysis_failed'")" 1
for r in anon authenticated service_role; do ok "$r cannot read analyses" "$($A -c "set role $r; select count(*) from frontdesk.analyses" 2>&1 | grep -c 'permission denied')" 1; done
ok "row-level security is on for the other tables" "$($A -c "select count(*) from pg_class where relnamespace='frontdesk'::regnamespace and relkind='r' and not relrowsecurity")" 0
# ---- Phase 3: the owner decides ----
q(){ $N -c "$1"; }
ok "inbox lists the waiting draft" "$(q "select jsonb_array_length(frontdesk.inbox_list()->'waiting') >= 1")" t
for i in $(seq 1 10); do q "select frontdesk.claim_reply('$MID','Yes, we are open.')->>'ok'" > /tmp/claim.$i & done; wait
ok "10 approvals at the same instant claim the reply once" "$(cat /tmp/claim.* | grep -c true)" 1
ok "one approval in the log" "$($A -c "select count(*) from frontdesk.audit_log where message_id='$MID' and event='approved'")" 1
ok "cannot reject after approval" "$(q "select frontdesk.reject_reply('$MID')->>'ok'")" false
q "select frontdesk.finish_send('$MID', false, 'test')" >/dev/null
ok "a failed send can be approved again" "$(q "select frontdesk.claim_reply('$MID','Yes.')->>'ok'")" true
q "select frontdesk.finish_send('$MID', true)" >/dev/null
ok "a sent reply cannot be approved again" "$(q "select frontdesk.claim_reply('$MID','Again')->>'reason'")" already_decided
no "cannot mark sent when nothing is being sent" "select frontdesk.finish_send('$MID', true)"
for bad in 'x,victim@example.com' 'a@b.com, c@d.com' 'noreply@google.com' 'studio-noreply@google.com' 'no-reply@x.in' 'notifications@x.in' ''; do
  ok "never emails [$bad]" "$($A -c "select frontdesk.can_email('$bad')")" f
done
ok "a normal address is allowed" "$($A -c "select frontdesk.can_email('asha.rao+1@example.co.in')")" t
no "n8n login cannot change a reply directly" "update frontdesk.analyses set reply_status='sent'"
# ---- "Replied" in the CRM sheet ----
ok "a sent reply marks the sheet" "$(q "select frontdesk.replied_target('$MID')->>'mark'")" true
EM=$($A -c "select sender_email from frontdesk.messages where id='$MID'")
g "{\"channel\":\"email\",\"external_id\":\"newer\",\"sender_email\":\"$EM\",\"body\":\"one more thing\"}" >/dev/null
ok "not while a newer message of theirs is waiting" "$(q "select frontdesk.replied_target('$MID')->>'mark'")" false
q "select frontdesk.log_replied('$MID', true)" >/dev/null
ok "marking is logged" "$($A -c "select count(*) from frontdesk.audit_log where event='sheet_replied'")" 1
# ---- Bookings ----
BID(){ g "{\"channel\":\"web_form\",\"external_id\":\"book-$1\",\"sender_email\":\"b$1@example.com\",\"body\":\"book\"}" >/dev/null
  I=$($A -c "select id from frontdesk.messages where external_id='book-$1'")
  $A -c "insert into frontdesk.analyses (message_id,category,language,urgency,confidence,needs_person,reply_draft,reply_status,source) values ('$I','booking','en','normal',1,false,'ok','pending_approval','ai')"; echo $I; }
W="now() + interval '2 days'"; T=$($A -c "select date_trunc('hour', $W)")
for i in $(seq 1 8); do IDS[$i]=$(BID $i); done
for i in $(seq 1 8); do q "select frontdesk.claim_booking('${IDS[$i]}','$T')->>'ok'" > /tmp/book.$i & done; wait
ok "8 bookings of one slot at once: one gets it" "$(cat /tmp/book.[1-8] | grep -c true)" 1
W1=$($A -c "select message_id from frontdesk.bookings")
q "select frontdesk.finish_booking('$W1', false, 'x')" >/dev/null
ok "a failed calendar entry frees the slot" "$($A -c "select count(*) from frontdesk.bookings")" 0
ok "can claim again" "$(q "select frontdesk.claim_booking('$W1','$T')->>'ok'")" true
q "select frontdesk.finish_booking('$W1', true, 'evt1')" >/dev/null
ok "one booking per message" "$(q "select frontdesk.claim_booking('$W1','$T'::timestamptz + interval '1 hour')->>'reason'")" already_booked
ok "no booking in the past" "$(q "select frontdesk.claim_booking('${IDS[1]}', now() - interval '1 hour')->>'reason'" )" bad_time
ok "inbox shows the booking" "$(q "select count(*) from jsonb_array_elements(frontdesk.inbox_list()->'waiting') e where e->'booking'->>'status'='booked'")" 1
no "n8n login cannot read bookings" "select * from frontdesk.bookings"
# ---- Bounced replies ----
SENT(){ g "{\"channel\":\"web_form\",\"external_id\":\"bn-$1\",\"sender_email\":\"$2\",\"body\":\"hi $1\"}" >/dev/null
  I=$($A -c "select id from frontdesk.messages where external_id='bn-$1'")
  $A -c "insert into frontdesk.analyses (message_id,category,language,urgency,confidence,needs_person,reply_draft,reply_status,source,decided_at) values ('$I','other','en','normal',1,false,'ok','sent','ai', now() - interval '$3')"; }
BOUNCE(){ g "{\"channel\":\"email\",\"external_id\":\"dsn-$1\",\"sender_email\":\"$2\",\"subject\":\"$3\",\"body\":\"Your message was not delivered to $4 because the domain could not be found.\"}" >/dev/null; }
B(){ I=$($A -c "select id from frontdesk.messages where external_id='bn-$1'")
  q "select coalesce((select e->>'bounced' from jsonb_array_elements(frontdesk.inbox_list()->'decided') e where e->>'id'='$I'),'missing')"; }
SENT old gone@example.com '2 hours'; SENT new gone@example.com '1 minute'; SENT other xgone@example.com '1 minute'
BOUNCE fake someone@evil.example 'Delivery Status Notification (Failure)' gone@example.com
BOUNCE delay mailer-daemon@googlemail.com 'Delivery Status Notification (Delay)' gone@example.com
ok "a delay notice or a stranger's mail flags nothing" "$(B new)" false
BOUNCE real mailer-daemon@googlemail.com 'Delivery Status Notification (Failure)' gone@example.com
ok "a bounce flags the last reply to that address" "$(B new)" true
ok "not an earlier reply" "$(B old)" false
ok "not a look-alike address" "$(B other)" false
# ---- Daily summary ----
q "select 1" >/dev/null
S=$(q "select frontdesk.daily_summary()->>'text'")
ok "summary counts the bounce" "$(grep -c '^NOT DELIVERED, PLEASE CALL: 1' <<<"$S")" 1
T1=$($A -c "select id from frontdesk.messages where external_id='book-2'")
$A -c "insert into frontdesk.bookings (message_id,starts_at,status) values ('$T1', (((now() at time zone 'Asia/Kolkata')::date + 1) + time '16:00') at time zone 'Asia/Kolkata', 'booked')"
ok "summary lists tomorrow at 4" "$(q "select frontdesk.daily_summary()->>'text'" | grep -c '^- 4:00 pm  b2@example.com')" 1
ok "subject is one the inbox ignores" "$(q "select frontdesk.daily_summary()->>'subject' like 'Front Desk summary, %'")" t
no "n8n login still cannot read messages" "select * from frontdesk.messages"
# ---- Follow-ups ----
NEW(){ g "{\"channel\":\"web_form\",\"external_id\":\"$1\",\"sender_email\":\"$2\",\"sender_name\":\"Meena\",\"body\":\"hello $1\"}" >/dev/null; $A -c "select id from frontdesk.messages where external_id='$1'"; }
ANS(){ $A -c "insert into frontdesk.analyses (message_id,category,language,urgency,confidence,needs_person,reply_draft,reply_status,source,decided_at) values ('$1','$2','en','normal',1,false,'ok','$3','ai', now() - interval '$4')"; }
Q1=$(NEW fu-1 quiet@example.com); ANS $Q1 question sent '3 days'
$A -c "update frontdesk.messages set received_at = now() - interval '4 days' where id='$Q1'"
Q2=$(NEW fu-2 fresh@example.com); ANS $Q2 question sent '1 day'
ok "one follow-up for the quiet person only" "$($A -c "select frontdesk.make_followups()")" 1
ok "never a second one" "$($A -c "select frontdesk.make_followups()")" 0
FU=$($A -c "select id from frontdesk.messages where channel='follow_up'")
ok "it waits for approval" "$($A -c "select reply_status from frontdesk.analyses where message_id='$FU'")" pending_approval
ok "it can be approved and sent once" "$(q "select frontdesk.claim_reply('$FU','Hi')->>'to'")" quiet@example.com
# ---- Retries ----
$A -c "update frontdesk.retry_since set at = now() - interval '1 hour'"
R1=$(NEW rt-1 retry@example.com)
$A -c "update frontdesk.messages set received_at = now() - interval '20 minutes' where id='$R1'"
q "select * from frontdesk.take_retries()" >/dev/null
ok "a message with no AI answer and no sheet row is retried" "$($A -c "select string_agg(step||attempts, ',' order by step) from frontdesk.retries where message_id='$R1'")" ai1,sheet1
ok "not again straight away" "$(q "select count(*) from frontdesk.take_retries()")" 0
for i in 2 3 4; do $A -c "update frontdesk.retries set last_at = now() - interval '1 hour'"; q "select * from frontdesk.take_retries()" >/dev/null; done
ok "stops after 3 tries" "$($A -c "select max(attempts) from frontdesk.retries")" 3
$A -c "update frontdesk.retries set last_at = now() - interval '1 hour'"
ok "then shows in the inbox as failed" "$(q "select count(*) from jsonb_array_elements(frontdesk.inbox_list()->'failed') e where e->>'id'='$R1'")" 2
ok "old messages are left alone" "$($A -c "select count(*) from frontdesk.failing() where message_id='$Q1'")" 0
# ---- Invoices ----
INV(){ g "{\"channel\":\"email\",\"external_id\":\"$1\",\"sender_email\":\"supplier@example.com\",\"body\":\"invoice $1\"}" >/dev/null
  I=$($A -c "select id from frontdesk.messages where external_id='$1'"); ANS $I invoice none '0 days'; $A -c "update frontdesk.analyses set decided_at=null where message_id='$I'"
  W=$(q "select frontdesk.save_invoice('{\"message_id\":\"$I\",\"invoice_number\":\"$2\",\"amount\":\"4500\",\"account_number\":\"$3\"}')->>'warning'"); }
INV iv-1 SD-1 "1111 2222 3333"; ok "a first invoice has no warning" "$W" ""
ok "asks for its Gmail id until the sheet has it" "$(q "select frontdesk.invoice_target('$I')")" iv-1
q "select frontdesk.finish_invoice('$I', true)" >/dev/null
ok "then not again" "$(q "select coalesce(frontdesk.invoice_target('$I'),'none')")" none
INV iv-2 SD-1 111122223333; ok "same number is a duplicate" "$W" DUPLICATE
INV iv-3 SD-2 999988887777; ok "new bank account is flagged" "$W" "BANK DETAILS CHANGED"
ok "the account number is not stored" "$($A -c "select count(*) from frontdesk.invoices i where row(i.*)::text ~ '999988887777'")" 0
ok "inbox shows the warning" "$(q "select count(*) from jsonb_array_elements(frontdesk.inbox_list()->'waiting') e where e->'invoice'->>'bank_changed'='true'")" 1
ok "summary counts it" "$(q "select frontdesk.daily_summary()->>'text'" | grep -c '^INVOICES WITH WARNINGS IN THE LAST 24 HOURS: 2')" 1
INV iv-4 SD-9 ""; $A -c "delete from frontdesk.invoices where message_id='$I'"; $A -c "update frontdesk.analyses set category='spam', needs_person=false where message_id='$I'"
ok "a PDF on an email sorted as spam is still read" "$(q "select frontdesk.invoice_target('$I')")" iv-4
q "select frontdesk.save_invoice('{\"message_id\":\"$I\",\"invoice_number\":\"SD-9\"}')" >/dev/null
ok "and is then filed as an invoice" "$($A -c "select category||needs_person from frontdesk.analyses where message_id='$I'")" invoicetrue
ok "so it shows in the inbox" "$(q "select count(*) from jsonb_array_elements(frontdesk.inbox_list()->'waiting') e where e->>'id'='$I'")" 1
no "n8n login cannot read invoices" "select * from frontdesk.invoices"
# ---- Phase 4: test scores and monitoring ----
RUN=$(q "select frontdesk.start_eval_run(2)")
for c in a b; do q "select frontdesk.save_eval_result('{\"run_id\":\"$RUN\",\"case_id\":\"$c\",\"grp\":\"sorting\",\"message\":\"m\",\"answered\":true,\"passed\":$([ $c = a ] && echo true || echo false),\"latency_ms\":1500,\"tokens_in\":900,\"tokens_out\":100}')" >/dev/null; done
q "select frontdesk.finish_eval_run('$RUN')" >/dev/null
ok "monitoring shows the score" "$(q "select (frontdesk.monitoring()->'runs'->0->'groups'->'sorting'->>'passed')||'/'||(frontdesk.monitoring()->'runs'->0->>'answered')")" 1/2
ok "monitoring lists the failed case" "$(q "select frontdesk.monitoring()->'failures'->0->>'case_id'")" b
no "n8n login cannot read the scores" "select * from frontdesk.eval_results"
ok "row-level security stays on everywhere" "$($A -c "select count(*) from pg_class where relnamespace='frontdesk'::regnamespace and relkind='r' and not relrowsecurity")" 0
# ---- Phase 5: WhatsApp receiving ----
WA="select public.fd_wa_receive('{\"id\":\"wamid.1\",\"phone\":\"+919999900000\",\"name\":\"Demo\",\"body\":\"hi\"}')"
ok "a WhatsApp message is saved once" "$($A -c "set role service_role; $WA" ; $A -c "set role service_role; $WA")" $'saved\nduplicate'
ok "it is stored under whatsapp" "$($A -c "select channel||' '||sender_phone from frontdesk.messages where external_id='wamid.1'")" "whatsapp +919999900000"
for r in anon authenticated; do ok "$r cannot send in WhatsApp messages" "$($A -c "set role $r; $WA" 2>&1 | grep -c 'permission denied')" 1; done
no "n8n login cannot use the receiver" "$WA"
$A -c "insert into frontdesk.messages (channel,external_id,content_hash,body) select 'whatsapp','f'||g,'h','x' from generate_series(1,200) g"
ok "stops at 200 a day" "$($A -c "set role service_role; select public.fd_wa_receive('{\"id\":\"wamid.999\",\"body\":\"x\"}')")" daily_limit
$A -c "delete from frontdesk.messages where external_id like 'f%' and channel='whatsapp' and body='x'"
# ---- Phase 5: WhatsApp replies ----
RX(){ $A -c "set role service_role; select public.fd_wa_receive('{\"id\":\"$1\",\"phone\":\"$2\",\"name\":\"Demo\",\"body\":\"hello\",\"via\":\"1234567890\",\"sent_at\":\"$($A -c "select now() - interval '$3'")\"}')" >/dev/null; }
$A -c "update frontdesk.wa_state set since = now()"
RX wamid.a +919999900001 '0 seconds'; RX wamid.b +919999900002 '30 hours'
ok "new WhatsApp messages are handed to n8n" "$(q "select count(*) from frontdesk.take_whatsapp()")" 2
ok "only once" "$(q "select count(*) from frontdesk.take_whatsapp()")" 0
WID(){ $A -c "select id from frontdesk.messages where external_id='$1'"; }
for i in wamid.a wamid.b; do $A -c "insert into frontdesk.analyses (message_id,category,language,urgency,confidence,needs_person,reply_draft,reply_status,source) values ('$(WID $i)','question','en','normal',1,false,'ok','pending_approval','ai')"; done
ok "approve gives WhatsApp details" "$(q "select r->>'channel'||' '||(r->>'to')||' '||(r->>'from') from frontdesk.claim_reply('$(WID wamid.a)','Hi') r")" "whatsapp 919999900001 1234567890"
ok "and only once" "$(q "select frontdesk.claim_reply('$(WID wamid.a)','Hi')->>'reason'")" already_decided
ok "not after 24 hours" "$(q "select frontdesk.claim_reply('$(WID wamid.b)','Hi')->>'reason'")" window_closed
ok "too long for WhatsApp is refused" "$(q "select frontdesk.claim_reply('$(WID wamid.b)',repeat('a',4097))->>'reason'")" bad_text
q "select frontdesk.finish_send('$(WID wamid.a)', true)" >/dev/null
ok "no sheet mark without an email" "$(q "select frontdesk.replied_target('$(WID wamid.a)')->>'mark'")" false
RX wamid.c +919999900003 '0 seconds'; $A -c "update frontdesk.messages set received_at = now() - interval '20 minutes' where external_id='wamid.c'"
$A -c "update frontdesk.wa_state set since = now() - interval '1 hour'"
ok "a WhatsApp message the AI missed is retried" "$($A -c "select string_agg(step, ',' order by step) from frontdesk.failing() where message_id='$(WID wamid.c)'")" ai,sheet
no "n8n login cannot read the WhatsApp state" "select * from frontdesk.wa_state"
ok "row-level security still everywhere" "$($A -c "select count(*) from pg_class where relnamespace='frontdesk'::regnamespace and relkind='r' and not relrowsecurity")" 0
echo "$p passed, $f failed"; [ $f = 0 ]
