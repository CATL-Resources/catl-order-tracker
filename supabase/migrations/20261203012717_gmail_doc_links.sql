-- TITLE: Link Tim's emails to QuickBooks estimates, invoices and Moly/Daniels bills (2 Dec 2026)
-- Already applied to project CRLE with the Supabase MCP (version 20261203012717); this file is the record.
-- Tim's Gmail (timselect@gmail.com) is copied into gmail_inbox every 15 minutes by gmail-scan.
-- This reads subject lines and links each email to the document it is about, by document number:
--   estimate_sent / estimate_reply / estimate_approved, invoice_sent / invoice_reply, moly_invoice (contract = last 5 digits), daniels_invoice.
-- Also fills gmail_inbox.customer_id (from the QuickBooks customer) and matched_order_id / matched_contract_number.
-- Runs every 15 minutes (pg_cron gmail-link-docs-every-15min) and writes a heartbeat; never silent.

create table if not exists public.gmail_doc_links (
  gmail_id uuid not null references public.gmail_inbox(id) on delete cascade,
  kind text not null,
  qb_type text,
  qb_id text,
  doc_number text not null,
  order_id uuid references public.orders(id) on delete set null,
  received_at timestamptz,
  linked_at timestamptz not null default now(),
  primary key (gmail_id, kind, doc_number)
);
create index if not exists gmail_doc_links_doc_idx on public.gmail_doc_links (qb_type, qb_id);
create index if not exists gmail_doc_links_order_idx on public.gmail_doc_links (order_id);
alter table public.gmail_doc_links enable row level security;
do $$ begin
  if not exists (select 1 from pg_policies where tablename = 'gmail_doc_links' and policyname = 'gmail_doc_links_staff_read') then
    create policy gmail_doc_links_staff_read on public.gmail_doc_links for select to authenticated using (public.is_staff());
  end if;
end $$;

create or replace function public.gmail_link_docs()
returns jsonb language plpgsql security definer set search_path to 'public','pg_temp' as $f$
declare n_new int; n_cust int; n_ord int;
begin
  with found as (
    select g.id gmail_id, g.received_at,
      case
        when g.subject ~* '^\s*(re|fwd?):.*estimate\s*#?\s*\d{4}EST-\d+' then 'estimate_reply'
        when g.subject ~* 'estimate\s*#?\s*\d{4}EST-\d+\s+approved' then 'estimate_approved'
        when g.subject ~* '^\s*estimate\s*#?\s*\d{4}EST-\d+\s+from\s+CATL' then 'estimate_sent'
        when g.subject ~* '^\s*(re|fwd?):.*payment request from CATL.*invoice' then 'invoice_reply'
        when g.subject ~* 'payment request from CATL.*invoice' then 'invoice_sent'
        when g.subject ~* 'Moly Manufacturing.*Invoice' then 'moly_invoice'
        when g.subject ~* 'payment request from DANIELS.*invoice' then 'daniels_invoice'
      end as kind,
      case
        when g.subject ~* '\d{4}EST-\d+' then upper(substring(g.subject from '(?i)(\d{4}EST-\d+)'))
        when g.subject ~* 'payment request from (CATL|DANIELS).*invoice' then substring(g.subject from '(?i)invoice\s+#?\s*([0-9][0-9-]*)\s*$')
        when g.subject ~* 'Moly Manufacturing.*Invoice' then right(substring(g.subject from '\d{1,2}/\d{1,2}/\d{4}(C?\d+)\s*$'), 7)
      end as doc_number
    from gmail_inbox g
    where g.subject ~* '(\d{4}EST-\d+|payment request from (CATL|DANIELS)|Moly Manufacturing.*Invoice)'
  ), resolved as (
    select f.*,
      case when f.kind like 'estimate%' then 'Estimate' when f.kind like 'invoice%' then 'Invoice' end as qb_type,
      case when f.kind = 'moly_invoice' and f.doc_number ~ '^\d+$' then ltrim(right(f.doc_number,5),'0') end as contract
    from found f where f.kind is not null and f.doc_number is not null
  )
  insert into gmail_doc_links (gmail_id, kind, qb_type, qb_id, doc_number, order_id, received_at)
  select r.gmail_id, r.kind, r.qb_type,
         (select q.qb_id from qb_docs q where q.qb_type = r.qb_type and upper(q.doc_number) = upper(r.doc_number) limit 1),
         coalesce(r.contract, r.doc_number),
         (select o.id from orders o where r.contract is not null and (o.contract_number = r.contract or o.moly_contract_number = r.contract) order by o.archived_at nulls first limit 1),
         r.received_at
  from resolved r
  on conflict (gmail_id, kind, doc_number) do update set
    qb_id = coalesce(excluded.qb_id, gmail_doc_links.qb_id), order_id = coalesce(excluded.order_id, gmail_doc_links.order_id);
  get diagnostics n_new = row_count;

  update gmail_inbox g set customer_id = c.id
  from gmail_doc_links l join qb_docs q on q.qb_type = l.qb_type and q.qb_id = l.qb_id
  join customers c on c.qb_customer_id = q.party_id
  where l.gmail_id = g.id and g.customer_id is null;
  get diagnostics n_cust = row_count;

  update gmail_inbox g set matched_order_id = l.order_id, matched_contract_number = l.doc_number
  from gmail_doc_links l
  where l.gmail_id = g.id and l.order_id is not null and g.matched_order_id is null;
  get diagnostics n_ord = row_count;

  insert into robot_heartbeats (check_key, label, ok, detail, how_to_fix, last_checked_at, last_ok_at, failing_since)
  values ('gmail_link_docs', 'Tim''s emails linked to estimates, invoices and Moly invoices', true,
          format('Linked %s email/document pairs; %s emails got a customer, %s got a unit.', n_new, n_cust, n_ord),
          'Run select public.gmail_link_docs(); and read the error.', now(), now(), null)
  on conflict (check_key) do update set ok = true, detail = excluded.detail, last_checked_at = now(), last_ok_at = now(), failing_since = null;
  return jsonb_build_object('links', n_new, 'customers_set', n_cust, 'orders_set', n_ord);
exception when others then
  insert into robot_heartbeats (check_key, label, ok, detail, how_to_fix, last_checked_at, failing_since)
  values ('gmail_link_docs', 'Tim''s emails linked to estimates, invoices and Moly invoices', false, sqlerrm,
          'Run select public.gmail_link_docs(); and read the error.', now(), now())
  on conflict (check_key) do update set ok = false, detail = excluded.detail, last_checked_at = now(),
     failing_since = coalesce(robot_heartbeats.failing_since, now());
  return jsonb_build_object('ok', false, 'error', sqlerrm);
end $f$;
revoke all on function public.gmail_link_docs() from public, anon, authenticated;

select cron.schedule('gmail-link-docs-every-15min', '4,19,34,49 * * * *', $$select public.gmail_link_docs();$$);
