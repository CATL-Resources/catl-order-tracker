-- TITLE: Estimates copied from QuickBooks are read-only for staff (15 Dec 2026)
-- Rows made by estimates_qb_sync() (created_by 'qb-sync') mirror QuickBooks. A staff login may only archive or
-- unarchive one and add call notes; any other change is refused here, whatever the screen does. The sync job and
-- the robots (service role) are not limited, so qb-estimate-status can still set Accepted / Declined.

create or replace function public.estimates_qb_copy_guard()
returns trigger language plpgsql set search_path = public as $$
declare
  free text[] := array['archived_at', 'archived_by', 'call_notes', 'updated_at', 'qb_sync_status'];
begin
  if old.created_by = 'qb-sync' and coalesce(auth.role(), '') = 'authenticated'
     and (to_jsonb(new) - free) is distinct from (to_jsonb(old) - free) then
    raise exception 'This estimate was made in QuickBooks. Change it in QuickBooks; the Hub copies it every hour.';
  end if;
  return new;
end $$;

do $$ begin
  if not exists (select 1 from pg_trigger where tgname = 'estimates_qb_copy_guard' and tgrelid = 'public.estimates'::regclass) then
    create trigger estimates_qb_copy_guard before update on public.estimates
      for each row execute function public.estimates_qb_copy_guard();
  end if;
end $$;
