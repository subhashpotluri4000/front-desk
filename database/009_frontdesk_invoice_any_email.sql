-- An email with little or no text was sorted as spam, so its invoice PDF was never opened.
-- Now the PDF is checked on every customer or supplier email, whatever the text was sorted as.

create or replace function frontdesk.invoice_target(p_message_id uuid) returns text
language sql security definer set search_path = '' as $$
  select m.external_id from frontdesk.messages m join frontdesk.analyses a on a.message_id = m.id
   where m.id = p_message_id and m.channel = 'email' and frontdesk.can_email(m.sender_email)
     and not exists (select 1 from frontdesk.invoices i where i.message_id = m.id and i.sheet_written)
$$;

create or replace function frontdesk.save_invoice(p jsonb) returns jsonb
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
  -- the PDF is a real invoice, so an email the AI called spam or other (often one with no text) is filed as an invoice
  update frontdesk.analyses set needs_person = true,
      category = case when category in ('spam', 'other') then 'invoice' else category end, needs_person_reason =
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
