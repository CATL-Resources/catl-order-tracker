-- TITLE: Morning robot email also watches the Hub's own robots (2026-12-01)
-- Plain English: three Hub jobs write a heartbeat row in robot_heartbeats but were never in robot_health_run, so the
-- morning email (robot-health-check) could not see them stop:
--   lead-auto-status   (every 15 min, moves leads to Working it / Quoted; repo catl-hub)
--   qb-estimate-status (every 15 min, customer answers on QuickBooks estimates)
--   catalog-qb-check   (nightly, catalog vs QuickBooks prices)
-- This adds ONE check, 'hub_robots', that fails when any of them reports a failure or has not run on time.
-- Done as an in-place insert into the live function text so the other 11 checks stay word for word; it stops with an
-- error if the function no longer looks as expected (nothing is changed then).
create or replace function public.hub_robot_problems()
returns setof text language sql stable security definer set search_path = public as $$
  select b.label || ': ' || case when not b.ok then b.detail else 'last ran ' || to_char(b.last_checked_at at time zone 'America/Denver', 'Mon DD, HH12:MI AM') end
    from public.robot_heartbeats b
    join (values ('lead-auto-status', interval '45 minutes'), ('qb-estimate-status', interval '45 minutes'), ('catalog-qb-check', interval '36 hours')) w(k, late)
      on w.k = b.check_key
   where not b.ok or b.last_checked_at < now() - w.late
  union all
  select k || ': no heartbeat at all'
    from (values ('lead-auto-status'), ('qb-estimate-status'), ('catalog-qb-check')) w(k)
   where not exists (select 1 from public.robot_heartbeats b where b.check_key = w.k)
$$;
revoke all on function public.hub_robot_problems() from public, anon;

do $mig$
declare
  src text := pg_get_functiondef('public.robot_health_run'::regproc);
  anchor text := E'or assets/track.js broke.'')\n  )';
  add text := E'or assets/track.js broke.''),\n'
    || E'    (''hub_robots'', ''Hub Robots (Lead Statuses, Estimate Answers, Catalog Check)'',\n'
    || E'      not exists (select 1 from public.hub_robot_problems()),\n'
    || E'      coalesce((select string_agg(p, ''; '') from public.hub_robot_problems() p), ''All three ran on time''),\n'
    || E'      ''A Hub robot failed or stopped running. Open catlapp.com > Equipment > Leads (a red bar names the lead job) or ask Claude to check robot_heartbeats.'')\n  )';
begin
  if position('hub_robots' in src) > 0 then return; end if;                 -- already added
  if position(anchor in src) = 0 then raise exception 'robot_health_run changed: anchor not found, nothing done'; end if;
  execute replace(src, anchor, add);
end $mig$;
-- Rollback: re-create robot_health_run from 20261121* without the hub_robots row, then delete from robot_heartbeats where check_key = 'hub_robots'.
