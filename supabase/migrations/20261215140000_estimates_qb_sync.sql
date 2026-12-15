-- TITLE: QuickBooks estimates show up in the Hub (Chandy, 15 Dec 2026)
-- The Hub's Estimates screen only listed estimates built in the Hub (3). Tim makes most estimates in QuickBooks (441 in 2026).
-- Every hour (:47, after qb-order-compare at :23 refreshes qb_docs / qb_doc_lines) this copies each 2026 QuickBooks estimate
-- into public.estimates as a READ-ONLY row (created_by 'qb-sync', build_state null, so the Hub opens it read-only), and keeps
-- it matching QuickBooks. Read-only on QuickBooks; nothing is sent to anyone.
-- Status: set when the row is first copied. After that the 15-minute robot qb-estimate-status (catl-hub) moves Open/Sent to
-- approved / declined / expired and raises the "Estimate accepted" alert, exactly as for Hub-made estimates; this job only
-- moves open <-> sent (QuickBooks emailed it).
-- An estimate gone from QuickBooks is archived (archived_by 'qb-sync: gone from QuickBooks'), never removed, and only while
-- the QuickBooks copy is fresh (fetched in the last 3 hours), so a broken pull cannot archive everything.
-- Estimates made in the Hub are never touched (a QuickBooks estimate the Hub already holds is skipped).

create or replace function public.estimates_qb_source()
returns table (qb_id text, doc_number text, party_name text, cust_id uuid, txn_date date, st text, li jsonb, pre_tax numeric,
               total numeric, freight numeric)
language sql stable set search_path = public as $$
  select d.qb_id, d.doc_number, d.party_name, c.id, d.txn_date,
         case d.txn_status when 'Accepted' then 'approved' when 'Converted' then 'approved' when 'Rejected' then 'declined'
                           when 'Closed' then 'expired' else case when d.email_status = 'EmailSent' then 'sent' else 'open' end end,
         coalesce((select jsonb_agg(jsonb_build_object('qty', coalesce(l.qty, 1), 'item', regexp_replace(coalesce(l.item_name, ''), '^.*:', ''),
                                                       'detail', nullif(trim(l.description), ''), 'price', coalesce(l.amount, 0),
                                                       'code', null, 'qb_item_id', l.item_id) order by l.line_no)
                     from public.qb_doc_lines l where l.qb_type = 'Estimate' and l.qb_id = d.qb_id and l.item_id is not null), '[]'::jsonb),
         coalesce((select sum(l.amount) from public.qb_doc_lines l where l.qb_type = 'Estimate' and l.qb_id = d.qb_id and l.item_id is not null), 0),
         d.total,
         coalesce((select sum(l.amount) from public.qb_doc_lines l where l.qb_type = 'Estimate' and l.qb_id = d.qb_id
                    and l.item_name ~* '^Equipment Service:Freight'), 0)
    from public.qb_docs d
    left join lateral (select c.id from public.customers c where c.qb_customer_id = d.party_id and c.archived_at is null
                        order by c.created_at limit 1) c on true
   where d.qb_type = 'Estimate' and d.txn_date >= date '2026-01-01'
$$;

create or replace function public.estimates_qb_sync()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  n_new int := 0; n_upd int := 0; n_gone int := 0;
begin
  if coalesce(auth.role(), '') in ('anon', 'authenticated') then raise exception 'robot only'; end if;

  -- New ones
  with ins as (
    insert into public.estimates (qb_estimate_id, qb_doc_number, estimate_number, version_number, customer_id, estimate_date, status,
                                  kind, label, line_items, extra_items, total_price, total_with_tax, tax_amount, freight_estimate,
                                  qb_total, qb_sync_status, created_by, notes)
    select s.qb_id, s.doc_number, coalesce(s.doc_number, 'QB-' || s.qb_id), 1, s.cust_id, s.txn_date, s.st,
           'other', 'From QuickBooks: ' || coalesce(s.party_name, '?'), s.li, '[]'::jsonb, s.pre_tax, s.total,
           greatest(coalesce(s.total, 0) - s.pre_tax, 0), s.freight, s.total, 'synced', 'qb-sync',
           'Copied from QuickBooks, read-only. Change it in QuickBooks; the Hub refreshes every hour.'
      from public.estimates_qb_source() s
     where not exists (select 1 from public.estimates e
                        where e.qb_estimate_id = s.qb_id
                           or (s.doc_number is not null and e.qb_doc_number = s.doc_number and e.created_by is distinct from 'qb-sync'))
    returning 1)
  select count(*) into n_new from ins;

  -- Changed in QuickBooks (only rows this job made)
  with upd as (
    update public.estimates e set
        qb_doc_number = s.doc_number, estimate_number = coalesce(s.doc_number, e.estimate_number), customer_id = s.cust_id,
        estimate_date = s.txn_date, label = 'From QuickBooks: ' || coalesce(s.party_name, '?'), line_items = s.li,
        total_price = s.pre_tax, total_with_tax = s.total, tax_amount = greatest(coalesce(s.total, 0) - s.pre_tax, 0),
        freight_estimate = s.freight, qb_total = s.total,
        status = case when e.status in ('open', 'sent') and s.st in ('open', 'sent') then s.st else e.status end,
        archived_at = case when e.archived_by = 'qb-sync: gone from QuickBooks' then null else e.archived_at end,
        archived_by = case when e.archived_by = 'qb-sync: gone from QuickBooks' then null else e.archived_by end
      from public.estimates_qb_source() s
     where e.qb_estimate_id = s.qb_id and e.created_by = 'qb-sync'
       and (e.qb_doc_number, e.customer_id, e.estimate_date, e.line_items, e.total_with_tax, e.label,
            case when e.status in ('open', 'sent') and s.st in ('open', 'sent') then s.st else e.status end,
            coalesce(e.archived_by, '') = 'qb-sync: gone from QuickBooks')
           is distinct from
           (s.doc_number, s.cust_id, s.txn_date, s.li, s.total, 'From QuickBooks: ' || coalesce(s.party_name, '?'), e.status, false)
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
          n_new || ' new, ' || n_upd || ' changed, ' || n_gone || ' gone from QuickBooks', null, now(), now(), null)
  on conflict (check_key) do update set ok = true, label = excluded.label, detail = excluded.detail, how_to_fix = null,
      last_checked_at = now(), last_ok_at = now(), failing_since = null;
  return jsonb_build_object('new', n_new, 'changed', n_upd, 'gone', n_gone);
exception when others then
  insert into public.robot_heartbeats (check_key, label, ok, detail, how_to_fix, last_checked_at, failing_since)
  values ('estimates-qb-sync', 'QuickBooks estimates copied to the Hub', false, 'BROKEN: ' || sqlerrm,
          'Run select estimates_qb_sync(); in the SQL editor to see the error.', now(), now())
  on conflict (check_key) do update set ok = false, detail = excluded.detail, how_to_fix = excluded.how_to_fix,
      last_checked_at = now(), failing_since = coalesce(public.robot_heartbeats.failing_since, now());
  return jsonb_build_object('ok', false, 'error', sqlerrm);
end $$;

do $$ begin
  if not exists (select 1 from cron.job where jobname = 'estimates-qb-sync-hourly') then
    perform cron.schedule('estimates-qb-sync-hourly', '47 * * * *', 'select public.estimates_qb_sync()');
  end if;
end $$;

create or replace function public.hub_robot_problems()
returns setof text language sql stable security definer set search_path to 'public' as $function$
  select b.label || ': ' || case when not b.ok then b.detail else 'last ran ' || to_char(b.last_checked_at at time zone 'America/Denver', 'Mon DD, HH12:MI AM') end
    from public.robot_heartbeats b
    join (values ('lead-auto-status', interval '45 minutes'), ('qb-estimate-status', interval '45 minutes'),
                 ('catalog-qb-check', interval '36 hours'), ('doc-chain-qb', interval '90 minutes'),
                 ('estimates-qb-sync', interval '90 minutes')) w(k, late)
      on w.k = b.check_key
   where not b.ok or b.last_checked_at < now() - w.late
  union all
  select k || ': no heartbeat at all'
    from (values ('lead-auto-status'), ('qb-estimate-status'), ('catalog-qb-check'), ('doc-chain-qb'), ('estimates-qb-sync')) w(k)
   where not exists (select 1 from public.robot_heartbeats b where b.check_key = w.k)
$function$;

revoke execute on function public.estimates_qb_sync() from public, anon, authenticated;
