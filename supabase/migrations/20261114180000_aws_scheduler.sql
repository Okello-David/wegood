-- Phase 6: the four background jobs can be triggered from AWS instead of
-- pg_cron. A switch (feature flag) decides which scheduler is in charge:
--
--   select private.set_scheduler('aws');      -- removes the 4 pg_cron jobs
--   select private.set_scheduler('pg_cron');  -- puts them back
--
-- Only the database owner can run those (SQL editor / psql). The default is
-- 'pg_cron', so local development and CI behave exactly as before.
--
-- AWS path: EventBridge Scheduler -> Lambda -> Edge Function `jobs`
-- (shared secret) -> public.run_scheduled_job() (service role only) -> the
-- same private.* functions pg_cron calls. Nothing about the jobs changes,
-- only who presses the button.

-- ---------------------------------------------------------------------------
-- Settings: a tiny key/value table for switches like this one
-- ---------------------------------------------------------------------------
create table private.settings (
  key text primary key,
  value text not null
);
-- RLS on with no policies or grants: invisible to the app. (The private
-- schema isn't exposed over the API anyway; this is belt and braces.)
alter table private.settings enable row level security;
revoke all on private.settings from public, anon, authenticated;

insert into private.settings (key, value) values ('scheduler', 'pg_cron');

-- ---------------------------------------------------------------------------
-- The switch
-- ---------------------------------------------------------------------------
create function private.set_scheduler(p_scheduler text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_scheduler not in ('pg_cron', 'aws') then
    raise exception 'scheduler must be pg_cron or aws, got %', p_scheduler;
  end if;

  update private.settings set value = p_scheduler where key = 'scheduler';

  if p_scheduler = 'aws' then
    -- Remove the pg_cron jobs, so nothing runs twice. Ignores ones already gone.
    perform cron.unschedule(jobid)
    from cron.job
    where jobname in ('wegood-escalate-urgent', 'wegood-clear-expired-statuses',
                      'wegood-auto-messages', 'wegood-weekly-mvp');
  else
    -- Same names and timings as the Phase 3 and Phase 5 migrations.
    -- cron.schedule replaces a job with the same name, so this is re-runnable.
    perform cron.schedule('wegood-escalate-urgent', '*/5 * * * *',
      $job$select private.escalate_urgent_requests()$job$);
    perform cron.schedule('wegood-clear-expired-statuses', '*/15 * * * *',
      $job$select private.clear_expired_statuses()$job$);
    perform cron.schedule('wegood-auto-messages', '*/30 * * * *',
      $job$select private.run_auto_messages()$job$);
    perform cron.schedule('wegood-weekly-mvp', '5 * * * *',
      $job$select private.weekly_mvp_job()$job$);
  end if;

  return p_scheduler;
end;
$$;

-- ---------------------------------------------------------------------------
-- The job runner the Edge Function calls
-- ---------------------------------------------------------------------------
-- Only these four names are accepted, so the endpoint can't be used to run
-- anything else. While pg_cron is in charge it does nothing and says so: if
-- someone forgets to switch, a job can never run twice.
create function public.run_scheduled_job(p_job text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_scheduler text;
  v_result integer;
begin
  select value into v_scheduler from private.settings where key = 'scheduler';
  if v_scheduler is distinct from 'aws' then
    return jsonb_build_object('job', p_job, 'skipped', true,
      'reason', 'scheduler is ' || coalesce(v_scheduler, 'unset'));
  end if;

  case p_job
    when 'escalate_requests' then v_result := private.escalate_urgent_requests();
    when 'expire_statuses' then v_result := private.clear_expired_statuses();
    when 'auto_messages' then v_result := private.run_auto_messages();
    when 'weekly_mvp' then v_result := private.weekly_mvp_job();
    else raise exception 'unknown_job: %', p_job;
  end case;

  return jsonb_build_object('job', p_job, 'skipped', false, 'result', v_result);
end;
$$;

-- ---------------------------------------------------------------------------
-- Permissions
-- ---------------------------------------------------------------------------
-- Functions are executable by everyone by default, so take that away first.
revoke all on function private.set_scheduler(text) from public, anon, authenticated, service_role;
revoke all on function public.run_scheduled_job(text) from public, anon, authenticated;
-- The Edge Function uses the service role key, which never leaves Supabase.
grant execute on function public.run_scheduled_job(text) to service_role;
