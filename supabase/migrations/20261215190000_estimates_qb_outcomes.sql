-- TITLE: Estimates the customer already bought on, or replaced, are marked and archived (Chandy, 15 Dec 2026)
-- Chandy: "a bunch of them have actually bought a chute ... is there a way to mark it like that?"
-- For every QuickBooks copy (created_by 'qb-sync') still Open or Sent in QuickBooks, from what QuickBooks already holds:
--   bought       = an invoice or sales receipt to the same QuickBooks customer, entered after the estimate, carrying the
--                  estimate's main (most expensive) item.                          -> marked and archived once
--   replaced     = another estimate to the same customer, entered after this one, was Accepted or Converted. -> marked and archived once
--   bought_other = the customer was invoiced $5,000+ after this estimate for something else (a different chute, maybe).
--                  Marked "check", NOT archived: a person decides.
-- "Entered" uses the QuickBooks entry time (qb_created_at), not the hand-typed dates.
-- Archive happens only when the mark first appears (archived_by 'qb-sync: bought' / 'qb-sync: replaced'), so a person who
-- unarchives one keeps it. Nothing is deleted; QuickBooks is only read; the QuickBooks status is left as QuickBooks has it.
-- Runs hourly at :50 (after estimates_qb_sync at :47). Heartbeat 'estimates-qb-outcomes', watched by hub_robot_problems().

alter table public.estimates add column if not exists outcome text;
alter table public.estimates add column if not exists outcome_note text;
alter table public.estimates add column if not exists outcome_at timestamptz;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'estimates_outcome_check') then
    alter table public.estimates add constraint estimates_outcome_check check (outcome is null or outcome in ('bought', 'replaced', 'bought_other'));
  end if;
end $$;

create or replace function public.estimates_qb_outcome_source()
returns table (estimate_id uuid, outcome text, note text)
language sql stable set search_path = public as $$
  with e as (
    select e.id, d.qb_id, d.party_id, coalesce(d.qb_created_at, d.txn_date::timestamptz) entered,
           (select l.item_id from public.qb_doc_lines l where l.qb_type = 'Estimate' and l.qb_id = d.qb_id and l.item_id is not null
             order by l.amount desc nulls last limit 1) main_item
      from public.estimates e join public.qb_docs d on d.qb_type = 'Estimate' and d.qb_id = e.qb_estimate_id
     where e.created_by = 'qb-sync' and coalesce(d.txn_status, 'Pending') = 'Pending' and d.party_id is not null),
  f as (
    select e.id,
      (select i.qb_type || ' ' || coalesce(i.doc_number, i.qb_id) || ', ' || to_char(i.txn_date, 'Mon DD, YYYY')
         from public.qb_docs i
        where i.qb_type in ('Invoice', 'SalesReceipt') and i.party_id = e.party_id
          and coalesce(i.qb_created_at, i.txn_date::timestamptz) >= e.entered
          and e.main_item is not null
          and exists (select 1 from public.qb_doc_lines l where l.qb_type = i.qb_type and l.qb_id = i.qb_id and l.item_id = e.main_item)
        order by i.txn_date limit 1) bought,
      (select coalesce(o.doc_number, o.qb_id) || ' (' || lower(o.txn_status) || ', ' || to_char(o.txn_date, 'Mon DD, YYYY') || ')'
         from public.qb_docs o
        where o.qb_type = 'Estimate' and o.party_id = e.party_id and o.qb_id <> e.qb_id
          and o.txn_status in ('Accepted', 'Converted')
          and coalesce(o.qb_created_at, o.txn_date::timestamptz) > e.entered
        order by o.qb_created_at limit 1) replaced,
      (select i.qb_type || ' ' || coalesce(i.doc_number, i.qb_id) || ' for $' || to_char(i.total, 'FM999,999,990') || ', '
              || to_char(i.txn_date, 'Mon DD, YYYY')
         from public.qb_docs i
        where i.qb_type in ('Invoice', 'SalesReceipt') and i.party_id = e.party_id
          and coalesce(i.qb_created_at, i.txn_date::timestamptz) >= e.entered and i.total >= 5000
        order by i.total desc limit 1) other
      from e)
  select f.id,
         case when f.bought is not null then 'bought' when f.replaced is not null then 'replaced' when f.other is not null then 'bought_other' end,
         case when f.bought is not null then 'Bought: ' || f.bought
              when f.replaced is not null then 'Replaced by estimate ' || f.replaced
              when f.other is not null then 'Customer bought something else (' || f.other || '): check' end
    from f
$$;

create or replace function public.estimates_qb_outcomes()
returns jsonb language plpgsql security definer set search_path = public as $$
declare n_set int := 0; n_arch int := 0; n_clear int := 0;
begin
  if coalesce(auth.role(), '') in ('anon', 'authenticated') then raise exception 'robot only'; end if;

  -- New or changed marks. A first 'bought' / 'replaced' mark also archives the estimate (once).
  with s as (select * from public.estimates_qb_outcome_source() where outcome is not null),
  upd as (
    update public.estimates e set
        outcome = s.outcome, outcome_note = s.note, outcome_at = coalesce(e.outcome_at, now()),
        archived_at = case when e.outcome is null and s.outcome in ('bought', 'replaced') and e.archived_at is null then now() else e.archived_at end,
        archived_by = case when e.outcome is null and s.outcome in ('bought', 'replaced') and e.archived_at is null
                           then 'qb-sync: ' || s.outcome else e.archived_by end
      from s
     where e.id = s.estimate_id and e.created_by = 'qb-sync'
       and (e.outcome, e.outcome_note) is distinct from (s.outcome, s.note)
    returning (e.archived_by in ('qb-sync: bought', 'qb-sync: replaced') and e.archived_at = now()) arch)
  select count(*), count(*) filter (where arch) into n_set, n_arch from upd;

  -- Marks that no longer hold (QuickBooks changed): clear the mark; a job archive is undone, a person's archive stays.
  with gone as (
    update public.estimates e set outcome = null, outcome_note = null, outcome_at = null,
        archived_at = case when e.archived_by in ('qb-sync: bought', 'qb-sync: replaced') then null else e.archived_at end,
        archived_by = case when e.archived_by in ('qb-sync: bought', 'qb-sync: replaced') then null else e.archived_by end
     where e.created_by = 'qb-sync' and e.outcome is not null
       and not exists (select 1 from public.estimates_qb_outcome_source() s where s.estimate_id = e.id and s.outcome is not null)
    returning 1)
  select count(*) into n_clear from gone;

  insert into public.robot_heartbeats (check_key, label, ok, detail, how_to_fix, last_checked_at, last_ok_at, failing_since)
  values ('estimates-qb-outcomes', 'Estimates marked bought / replaced', true,
          n_set || ' marked or changed, ' || n_arch || ' archived, ' || n_clear || ' marks cleared', null, now(), now(), null)
  on conflict (check_key) do update set ok = true, label = excluded.label, detail = excluded.detail, how_to_fix = null,
      last_checked_at = now(), last_ok_at = now(), failing_since = null;
  return jsonb_build_object('marked', n_set, 'archived', n_arch, 'cleared', n_clear);
exception when others then
  insert into public.robot_heartbeats (check_key, label, ok, detail, how_to_fix, last_checked_at, failing_since)
  values ('estimates-qb-outcomes', 'Estimates marked bought / replaced', false, 'BROKEN: ' || sqlerrm,
          'Run select estimates_qb_outcomes(); in the SQL editor to see the error.', now(), now())
  on conflict (check_key) do update set ok = false, detail = excluded.detail, how_to_fix = excluded.how_to_fix,
      last_checked_at = now(), failing_since = coalesce(public.robot_heartbeats.failing_since, now());
  return jsonb_build_object('ok', false, 'error', sqlerrm);
end $$;

revoke execute on function public.estimates_qb_outcomes() from public, anon, authenticated;

do $$ begin
  if not exists (select 1 from cron.job where jobname = 'estimates-qb-outcomes-hourly') then
    perform cron.schedule('estimates-qb-outcomes-hourly', '50 * * * *', 'select public.estimates_qb_outcomes()');
  end if;
end $$;

create or replace function public.hub_robot_problems()
returns setof text language sql stable security definer set search_path to 'public' as $function$
  select b.label || ': ' || case when not b.ok then b.detail else 'last ran ' || to_char(b.last_checked_at at time zone 'America/Denver', 'Mon DD, HH12:MI AM') end
    from public.robot_heartbeats b
    join (values ('lead-auto-status', interval '45 minutes'), ('qb-estimate-status', interval '45 minutes'),
                 ('catalog-qb-check', interval '36 hours'), ('doc-chain-qb', interval '90 minutes'),
                 ('estimates-qb-sync', interval '90 minutes'), ('estimates-qb-outcomes', interval '90 minutes')) w(k, late)
      on w.k = b.check_key
   where not b.ok or b.last_checked_at < now() - w.late
  union all
  select k || ': no heartbeat at all'
    from (values ('lead-auto-status'), ('qb-estimate-status'), ('catalog-qb-check'), ('doc-chain-qb'), ('estimates-qb-sync'),
                 ('estimates-qb-outcomes')) w(k)
   where not exists (select 1 from public.robot_heartbeats b where b.check_key = w.k)
$function$;
