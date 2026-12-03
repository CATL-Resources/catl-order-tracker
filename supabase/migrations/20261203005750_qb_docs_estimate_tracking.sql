-- TITLE: Keep QuickBooks estimate status and sent details in qb_docs (2 Dec 2026)
-- Already applied to project CRLE with the Supabase MCP (version 20261203005750); this file is the record.
-- The hourly QuickBooks pull already downloads every document in full. This keeps the parts Tim needs to see:
-- whether an estimate was emailed (and when, to whom), whether the customer accepted it, and whether it became an invoice.
alter table public.qb_docs
  add column if not exists txn_status text,          -- QuickBooks: Pending / Accepted / Closed / Rejected / Converted
  add column if not exists email_status text,        -- QuickBooks: EmailSent / NeedToSend / NotSet
  add column if not exists sent_at timestamptz,      -- QuickBooks DeliveryInfo.DeliveryTime (last time QuickBooks emailed it)
  add column if not exists sent_to text,             -- address it was set to email to
  add column if not exists accepted_by text,
  add column if not exists accepted_date date,
  add column if not exists expiration_date date,
  add column if not exists linked_txns jsonb,        -- [{type, id}] e.g. the invoice an estimate became
  add column if not exists memo text,
  add column if not exists qb_created_at timestamptz,
  add column if not exists qb_updated_at timestamptz;

create index if not exists qb_docs_estimate_status_idx on public.qb_docs (qb_type, txn_status, email_status);

create or replace function public.qb_docs_save(p_docs jsonb)
 returns integer
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare n int;
begin
  if coalesce(auth.role(), '') in ('anon', 'authenticated') then raise exception 'robot only'; end if;
  insert into qb_docs as q (qb_type, qb_id, doc_number, txn_date, party_name, party_id, total, balance, keys_contract, keys_serial, keys_catl, fetched_at,
                            txn_status, email_status, sent_at, sent_to, accepted_by, accepted_date, expiration_date, linked_txns, memo, qb_created_at, qb_updated_at)
  select d->>'qb_type', d->>'qb_id', d->>'doc_number', (d->>'txn_date')::date, d->>'party_name', d->>'party_id',
         (d->>'total')::numeric, (d->>'balance')::numeric,
         coalesce(array(select jsonb_array_elements_text(d->'keys_contract')), '{}'),
         coalesce(array(select jsonb_array_elements_text(d->'keys_serial')), '{}'),
         coalesce(array(select jsonb_array_elements_text(d->'keys_catl')), '{}'),
         now(),
         d->>'txn_status', d->>'email_status', nullif(d->>'sent_at','')::timestamptz, d->>'sent_to', d->>'accepted_by',
         nullif(d->>'accepted_date','')::date, nullif(d->>'expiration_date','')::date, d->'linked_txns', d->>'memo',
         nullif(d->>'qb_created_at','')::timestamptz, nullif(d->>'qb_updated_at','')::timestamptz
  from jsonb_array_elements(p_docs) d
  on conflict (qb_type, qb_id) do update set
    doc_number = excluded.doc_number, txn_date = excluded.txn_date, party_name = excluded.party_name,
    party_id = excluded.party_id, total = excluded.total, balance = excluded.balance,
    keys_contract = excluded.keys_contract, keys_serial = excluded.keys_serial, keys_catl = excluded.keys_catl, fetched_at = now(),
    txn_status = excluded.txn_status, email_status = excluded.email_status, sent_at = excluded.sent_at, sent_to = excluded.sent_to,
    accepted_by = excluded.accepted_by, accepted_date = excluded.accepted_date, expiration_date = excluded.expiration_date,
    linked_txns = excluded.linked_txns, memo = excluded.memo, qb_created_at = excluded.qb_created_at, qb_updated_at = excluded.qb_updated_at;
  get diagnostics n = row_count;

  delete from qb_doc_lines l using jsonb_array_elements(p_docs) d
   where l.qb_type = d->>'qb_type' and l.qb_id = d->>'qb_id';
  insert into qb_doc_lines (qb_type, qb_id, line_no, item_id, item_name, description, qty, unit_price, amount, serials)
  select d->>'qb_type', d->>'qb_id', (l->>'line_no')::int, l->>'item_id', l->>'item_name', l->>'description',
         (l->>'qty')::numeric, (l->>'unit_price')::numeric, (l->>'amount')::numeric,
         coalesce(array(select jsonb_array_elements_text(l->'serials')), '{}')
  from jsonb_array_elements(p_docs) d, jsonb_array_elements(coalesce(d->'lines','[]')) l
  on conflict do nothing;
  return n;
end $function$;

-- One row per QuickBooks estimate, in plain terms, for the Hub's Estimates screen.
create or replace view public.qb_estimates_tracker as
select q.qb_id, q.doc_number, q.txn_date as estimate_date, q.party_name as customer, q.party_id as qb_customer_id, q.total,
       q.txn_status,
       case
         when q.txn_status = 'Converted' or exists (select 1 from jsonb_array_elements(coalesce(q.linked_txns,'[]')) x where x->>'type' = 'Invoice') then 'Invoiced'
         when q.txn_status = 'Accepted' then 'Accepted'
         when q.txn_status = 'Rejected' then 'Declined'
         when q.txn_status = 'Closed' then 'Closed'
         when q.email_status = 'EmailSent' or q.sent_at is not null then 'Sent - waiting'
         else 'Not sent'
       end as tracking_status,
       (q.email_status = 'EmailSent' or q.sent_at is not null) as was_emailed,
       q.sent_at, q.sent_to, q.accepted_by, q.accepted_date, q.expiration_date, q.memo,
       (select string_agg(x->>'id', ',') from jsonb_array_elements(coalesce(q.linked_txns,'[]')) x where x->>'type' = 'Invoice') as invoice_qb_ids,
       e.id as hub_estimate_id, q.qb_updated_at, q.fetched_at
from public.qb_docs q
left join public.estimates e on e.qb_estimate_id = q.qb_id
where q.qb_type = 'Estimate';

alter view public.qb_estimates_tracker set (security_invoker = true);
grant select on public.qb_estimates_tracker to authenticated;
