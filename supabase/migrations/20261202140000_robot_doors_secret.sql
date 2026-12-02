-- TITLE: Robot doors, part 1: the robot secret, its check, and the schedules + lead trigger that send it (SEC-0 S3)
-- Applied 2 Dec 2026 BEFORE the robots with doors were deployed, so every schedule already sends the secret when the
-- doors start checking it. Robots without a door yet simply ignore the extra header.
--
-- The secret is made here, inside the database, from random bytes. It is never written in a file or shown to anyone:
-- schedules read it from Vault, and robots ask public.robot_secret_ok() whether a caller's secret matches.

-- 1. The secret (only once).
do $$
begin
  if not exists (select 1 from vault.secrets where name = 'robot_cron_secret') then
    perform vault.create_secret(
      encode(extensions.gen_random_bytes(32), 'hex'),
      'robot_cron_secret',
      'x-robot-secret header our schedules and database triggers send to robots (SEC-0 S3, 2 Dec 2026)'
    );
  end if;
end $$;

-- 2. The check robots call (with the service role). Anyone else always gets false, so it cannot be used to guess.
create or replace function public.robot_secret_ok(candidate text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(auth.role() = 'service_role', false)
     and coalesce(length(candidate) >= 32, false)
     and exists (
       select 1 from vault.decrypted_secrets
       where name = 'robot_cron_secret' and decrypted_secret = candidate
     );
$$;
comment on function public.robot_secret_ok(text) is
  'SEC-0 S3: true when candidate equals the Vault robot_cron_secret and the caller is the service role (robots only).';

-- 3. Every schedule that calls a robot sends the secret.
select cron.alter_job((select jobid from cron.job where jobname = 'drive-watch-memos-every-5min'), command := $c$
  select net.http_post(url := 'https://dubzwbfqlwhkpmpuejsy.supabase.co/functions/v1/drive-watch-memos',
    headers := jsonb_build_object('Content-Type','application/json',
      'x-robot-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'robot_cron_secret')),
    body := '{}'::jsonb);
$c$);
select cron.alter_job((select jobid from cron.job where jobname = 'gmail-scan-every-15min'), command := $c$
  select net.http_post(url := 'https://dubzwbfqlwhkpmpuejsy.supabase.co/functions/v1/gmail-scan',
    headers := jsonb_build_object('Content-Type','application/json',
      'x-robot-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'robot_cron_secret')),
    body := '{}'::jsonb);
$c$);
select cron.alter_job((select jobid from cron.job where jobname = 'robot-health-check-daily'), command := $c$
  select net.http_post(url := 'https://dubzwbfqlwhkpmpuejsy.supabase.co/functions/v1/robot-health-check',
    headers := jsonb_build_object('Content-Type','application/json',
      'x-robot-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'robot_cron_secret')),
    body := '{}'::jsonb);
$c$);
select cron.alter_job((select jobid from cron.job where jobname = 'qb-refresh-token-daily'), command := $c$
  select net.http_post(url := 'https://dubzwbfqlwhkpmpuejsy.supabase.co/functions/v1/qb-refresh-token',
    headers := jsonb_build_object('Content-Type','application/json',
      'x-robot-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'robot_cron_secret')),
    body := '{}'::jsonb);
$c$);
select cron.alter_job((select jobid from cron.job where jobname = 'gsc-pull-daily'), command := $c$
  select net.http_post(url := 'https://dubzwbfqlwhkpmpuejsy.supabase.co/functions/v1/gsc-pull',
    headers := jsonb_build_object('Content-Type','application/json',
      'x-robot-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'robot_cron_secret')),
    body := '{}'::jsonb, timeout_milliseconds := 120000);
$c$);
select cron.alter_job((select jobid from cron.job where jobname = 'notion-mirror-every-15min'), command := $c$
  select net.http_post(url := 'https://dubzwbfqlwhkpmpuejsy.supabase.co/functions/v1/notion-mirror',
    headers := jsonb_build_object('Content-Type','application/json',
      'x-robot-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'robot_cron_secret')),
    body := '{}'::jsonb, timeout_milliseconds := 120000);
$c$);
select cron.alter_job((select jobid from cron.job where jobname = 'qb-order-compare-hourly'), command := $c$
  select net.http_post(url := 'https://dubzwbfqlwhkpmpuejsy.supabase.co/functions/v1/qb-order-compare',
    headers := jsonb_build_object('Content-Type','application/json',
      'x-robot-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'robot_cron_secret')),
    body := '{}'::jsonb, timeout_milliseconds := 120000);
$c$);
-- Hub robots (source in catl-hub).
select cron.alter_job((select jobid from cron.job where jobname = 'qb-estimate-status-every-15min'), command := $c$
  select net.http_post(url := 'https://dubzwbfqlwhkpmpuejsy.supabase.co/functions/v1/qb-estimate-status',
    headers := jsonb_build_object('Content-Type','application/json',
      'x-robot-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'robot_cron_secret')),
    body := '{}'::jsonb, timeout_milliseconds := 120000);
$c$);
select cron.alter_job((select jobid from cron.job where jobname = 'catalog-qb-check-nightly'), command := $c$
  select net.http_post(url := 'https://dubzwbfqlwhkpmpuejsy.supabase.co/functions/v1/catalog-qb-check',
    headers := jsonb_build_object('Content-Type','application/json',
      'x-robot-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'robot_cron_secret')),
    body := '{"source":"nightly"}'::jsonb, timeout_milliseconds := 120000);
$c$);

-- 4. The website-lead trigger sends the secret too. Edited in place (it keeps everything else it already sends),
--    and only once.
do $$
declare
  def text := pg_get_functiondef('public.notify_web_lead'::regproc);
  fixed text;
begin
  if position('x-robot-secret' in def) = 0 then
    fixed := replace(def,
      $a$jsonb_build_object('Content-Type','application/json',$a$,
      $a$jsonb_build_object('Content-Type','application/json','x-robot-secret',(select decrypted_secret from vault.decrypted_secrets where name = 'robot_cron_secret'),$a$);
    if fixed = def then
      raise exception 'notify_web_lead: header list not found, nothing changed';
    end if;
    execute fixed;
  end if;
end $$;
