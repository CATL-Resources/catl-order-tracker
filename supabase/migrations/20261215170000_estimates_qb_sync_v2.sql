-- TITLE: QuickBooks estimates in the Hub, v2: real activity dates, contacts, lead and unit links (Chandy, 15 Dec 2026)
-- Chandy: the dates looked wrong, old estimates crowd the list, and each estimate needs a contact and a link.
-- Dates: QuickBooks' "Estimate date" (txn_date) is often typed in by hand (2026EST-342 says Mar 25 but was entered and
--   emailed Dec 10). So the copy now also carries when it was entered in QuickBooks (qb_created_at), last changed
--   (qb_last_modified_at), emailed (emailed_at / emailed_to) and its expiry (qb_expires_on), and last_activity_at = the newest
--   of those, an acceptance and the Hub's own call notes. The Hub sorts and filters on last_activity_at.
-- Contacts: a QuickBooks customer with no Hub contact is linked to the one active contact with the same name or email
--   (no QuickBooks link yet); none = a new contact (notes 'Made from a QuickBooks estimate'); 2+ = left alone.
-- Links: web_lead_id = that customer's newest real website lead (same contact or same email); order_id = the unit the document
--   chain (doc_chain_units) matched to this estimate.
-- Archive: staff may archive old copies. A copy archived by staff comes back by itself if QuickBooks changes it afterwards
--   (Tim edits or re-sends it). Copies gone from QuickBooks are archived as before.
-- estimates_qb_source_v2() replaces estimates_qb_source() (new columns; the old one is no longer called).
-- Read-only on QuickBooks; nothing is sent to anyone. Rollback: project doc claude/rollback-estimate-contacts-2026-12-15.csv.

alter table public.estimates add column if not exists qb_created_at timestamptz;
alter table public.estimates add column if not exists qb_expires_on date;
alter table public.estimates add column if not exists last_activity_at timestamptz;
create index if not exists estimates_last_activity_idx on public.estimates (last_activity_at desc);

create or replace function public.estimates_qb_source_v2()
returns table (qb_id text, doc_number text, party_id text, party_name text, cust_id uuid, txn_date date, st text, li jsonb,
               pre_tax numeric, total numeric, freight numeric, qb_created timestamptz, qb_updated timestamptz,
               sent_at timestamptz, sent_to text, expires date, activity timestamptz, lead_id uuid, unit_id uuid)
language sql stable set search_path = public as $$
  select d.qb_id, d.doc_number, d.party_id, d.party_name, c.id, d.txn_date,
         case d.txn_status when 'Accepted' then 'approved' when 'Converted' then 'approved' when 'Rejected' then 'declined'
                           when 'Closed' then 'expired' else case when d.email_status = 'EmailSent' then 'sent' else 'open' end end,
         coalesce((select jsonb_agg(jsonb_build_object('qty', coalesce(l.qty, 1), 'item', regexp_replace(coalesce(l.item_name, ''), '^.*:', ''),
                                                       'detail', nullif(trim(l.description), ''), 'price', coalesce(l.amount, 0),
                                                       'code', null, 'qb_item_id', l.item_id) order by l.line_no)
                     from public.qb_doc_lines l where l.qb_type = 'Estimate' and l.qb_id = d.qb_id and l.item_id is not null), '[]'::jsonb),
         coalesce((select sum(l.amount) from public.qb_doc_lines l where l.qb_type = 'Estimate' and l.qb_id = d.qb_id and l.item_id is not null), 0),
         d.total,
         coalesce((select sum(l.amount) from public.qb_doc_lines l where l.qb_type = 'Estimate' and l.qb_id = d.qb_id
                    and l.item_name ~* '^Equipment Service:Freight'), 0),
         d.qb_created_at, d.qb_updated_at, d.sent_at, nullif(trim(d.sent_to), ''), d.expiration_date,
         greatest(d.txn_date::timestamptz, d.qb_created_at, d.qb_updated_at, d.sent_at, d.accepted_date::timestamptz),
         (select w.id from public.web_leads w
           where w.flag is null
             and ((c.id is not null and w.customer_id = c.id)
                  or (d.sent_to is not null and lower(w.email) = lower(trim(split_part(d.sent_to, ',', 1)))))
           order by w.created_at desc limit 1),
         (select t.order_id from public.doc_chain_units t join public.orders o on o.id = t.order_id
           where t.est_qb_id = d.qb_id and o.archived_at is null order by t.computed_at desc limit 1)
    from public.qb_docs d
    left join lateral (select c.id from public.customers c where c.qb_customer_id = d.party_id and c.archived_at is null
                        order by c.created_at limit 1) c on true
   where d.qb_type = 'Estimate' and d.txn_date >= date '2026-01-01'
$$;

-- Link or make a Hub contact for each QuickBooks customer on a 2026 estimate. Returns {linked, made}.
create or replace function public.estimates_qb_contacts()
returns jsonb language plpgsql security definer set search_path = public as $$
declare n_link int := 0; n_made int := 0;
begin
  if coalesce(auth.role(), '') in ('anon', 'authenticated') then raise exception 'robot only'; end if;

  -- p = each QuickBooks customer with no Hub contact; m = how many active unlinked contacts share its name or email.
  with p as (
    select distinct on (d.party_id) d.party_id, trim(d.party_name) party_name,
           nullif(lower(trim(split_part(coalesce(d.sent_to, ''), ',', 1))), '') email
      from public.qb_docs d
     where d.qb_type = 'Estimate' and d.txn_date >= date '2026-01-01' and d.party_id is not null and nullif(trim(d.party_name), '') is not null
       and not exists (select 1 from public.customers c where c.qb_customer_id = d.party_id)
     order by d.party_id, d.sent_to is null, d.txn_date desc),
  m as (
    select p.party_id, p.party_name, p.email, min(c.id::text)::uuid cust, count(c.id) n
      from p left join public.customers c
        on c.archived_at is null and c.qb_customer_id is null
       and (lower(trim(c.name)) = lower(p.party_name) or (p.email is not null and c.email = p.email))
     group by p.party_id, p.party_name, p.email),
  linked as (
    update public.customers c set qb_customer_id = m.party_id, updated_at = now()
      from m
     where m.n = 1 and c.id = m.cust and c.qb_customer_id is null
       and (select count(*) from m m2 where m2.n = 1 and m2.cust = m.cust) = 1   -- one QuickBooks customer per contact
    returning 1),
  made as (
    insert into public.customers (name, email, qb_customer_id, notes)
    select m.party_name, m.email, m.party_id, 'Made from a QuickBooks estimate' from m where m.n = 0
    returning 1)
  select (select count(*) from linked), (select count(*) from made) into n_link, n_made;

  return jsonb_build_object('linked', n_link, 'made', n_made);
end $$;

create or replace function public.estimates_qb_sync()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  n_new int := 0; n_upd int := 0; n_gone int := 0; c jsonb;
begin
  if coalesce(auth.role(), '') in ('anon', 'authenticated') then raise exception 'robot only'; end if;

  c := public.estimates_qb_contacts();

  -- New ones
  with ins as (
    insert into public.estimates (qb_estimate_id, qb_doc_number, estimate_number, version_number, customer_id, estimate_date, status,
                                  kind, label, line_items, extra_items, total_price, total_with_tax, tax_amount, freight_estimate,
                                  qb_total, qb_sync_status, created_by, notes, qb_created_at, qb_last_modified_at, emailed_at,
                                  emailed_to, qb_expires_on, last_activity_at, web_lead_id, order_id)
    select s.qb_id, s.doc_number, coalesce(s.doc_number, 'QB-' || s.qb_id), 1, s.cust_id, s.txn_date, s.st,
           'other', 'From QuickBooks: ' || coalesce(s.party_name, '?'), s.li, '[]'::jsonb, s.pre_tax, s.total,
           greatest(coalesce(s.total, 0) - s.pre_tax, 0), s.freight, s.total, 'synced', 'qb-sync',
           'Copied from QuickBooks, read-only. Change it in QuickBooks; the Hub refreshes every hour.',
           s.qb_created, s.qb_updated, s.sent_at, s.sent_to, s.expires, s.activity, s.lead_id, s.unit_id
      from public.estimates_qb_source_v2() s
     where not exists (select 1 from public.estimates e
                        where e.qb_estimate_id = s.qb_id
                           or (s.doc_number is not null and e.qb_doc_number = s.doc_number and e.created_by is distinct from 'qb-sync'))
    returning 1)
  select count(*) into n_new from ins;

  -- Changed in QuickBooks, a new link, or new call notes (only rows this job made)
  with x as (
    select e.id, s.*,
           greatest(s.activity, (select max((n->>'at')::timestamptz) from jsonb_array_elements(coalesce(e.call_notes, '[]'::jsonb)) n)) act,
           case when e.status in ('open', 'sent') and s.st in ('open', 'sent') then s.st else e.status end new_status,
           (e.archived_by = 'qb-sync: gone from QuickBooks'
            or (e.archived_at is not null and s.qb_updated > e.archived_at)) unarchive
      from public.estimates e join public.estimates_qb_source_v2() s on s.qb_id = e.qb_estimate_id
     where e.created_by = 'qb-sync'),
  upd as (
    update public.estimates e set
        qb_doc_number = x.doc_number, estimate_number = coalesce(x.doc_number, e.estimate_number), customer_id = x.cust_id,
        estimate_date = x.txn_date, label = 'From QuickBooks: ' || coalesce(x.party_name, '?'), line_items = x.li,
        total_price = x.pre_tax, total_with_tax = x.total, tax_amount = greatest(coalesce(x.total, 0) - x.pre_tax, 0),
        freight_estimate = x.freight, qb_total = x.total, status = x.new_status,
        qb_created_at = x.qb_created, qb_last_modified_at = x.qb_updated, emailed_at = x.sent_at, emailed_to = x.sent_to,
        qb_expires_on = x.expires, last_activity_at = x.act,
        web_lead_id = coalesce(x.lead_id, e.web_lead_id), order_id = coalesce(e.order_id, x.unit_id),
        archived_at = case when x.unarchive then null else e.archived_at end,
        archived_by = case when x.unarchive then null else e.archived_by end
      from x
     where e.id = x.id
       and ((e.qb_doc_number, e.customer_id, e.estimate_date, e.line_items, e.total_with_tax, e.label, e.status,
             e.qb_created_at, e.qb_last_modified_at, e.emailed_at, e.emailed_to, e.qb_expires_on, e.last_activity_at)
            is distinct from
            (x.doc_number, x.cust_id, x.txn_date, x.li, x.total, 'From QuickBooks: ' || coalesce(x.party_name, '?'), x.new_status,
             x.qb_created, x.qb_updated, x.sent_at, x.sent_to, x.expires, x.act)
            or (x.lead_id is not null and e.web_lead_id is distinct from x.lead_id)
            or (e.order_id is null and x.unit_id is not null)
            or x.unarchive)
    returning 1)
  select count(*) into n_upd from upd;
  -- The Hub's own "out of sync" triggers fire on any line change; these rows ARE QuickBooks, so put the mark back.
  update public.estimates set qb_sync_status = 'synced' where created_by = 'qb-sync' and qb_sync_status = 'out_of_sync';

  -- Gone from QuickBooks (only while the QuickBooks copy is fresh)
  if exists (select 1 from public.qb_docs where qb_type = 'Estimate' and fetched_at > now() - interval '3 hours') then
    with gone as (
      update public.estimates e set archived_at = now(), archived_by = 'qb-sync: gone from QuickBooks'
       where e.created_by = 'qb-sync' and e.archived_at is null
         and not exists (select 1 from public.qb_docs d where d.qb_type = 'Estimate' and d.qb_id = e.qb_estimate_id)
      returning 1)
    select count(*) into n_gone from gone;
  end if;

  insert into public.robot_heartbeats (check_key, label, ok, detail, how_to_fix, last_checked_at, last_ok_at, failing_since)
  values ('estimates-qb-sync', 'QuickBooks estimates copied to the Hub', true,
          n_new || ' new, ' || n_upd || ' changed, ' || n_gone || ' gone from QuickBooks; contacts linked ' || (c->>'linked')
            || ', made ' || (c->>'made'), null, now(), now(), null)
  on conflict (check_key) do update set ok = true, label = excluded.label, detail = excluded.detail, how_to_fix = null,
      last_checked_at = now(), last_ok_at = now(), failing_since = null;
  return jsonb_build_object('new', n_new, 'changed', n_upd, 'gone', n_gone, 'contacts', c);
exception when others then
  insert into public.robot_heartbeats (check_key, label, ok, detail, how_to_fix, last_checked_at, failing_since)
  values ('estimates-qb-sync', 'QuickBooks estimates copied to the Hub', false, 'BROKEN: ' || sqlerrm,
          'Run select estimates_qb_sync(); in the SQL editor to see the error.', now(), now())
  on conflict (check_key) do update set ok = false, detail = excluded.detail, how_to_fix = excluded.how_to_fix,
      last_checked_at = now(), failing_since = coalesce(public.robot_heartbeats.failing_since, now());
  return jsonb_build_object('ok', false, 'error', sqlerrm);
end $$;

revoke execute on function public.estimates_qb_sync() from public, anon, authenticated;
revoke execute on function public.estimates_qb_contacts() from public, anon, authenticated;
