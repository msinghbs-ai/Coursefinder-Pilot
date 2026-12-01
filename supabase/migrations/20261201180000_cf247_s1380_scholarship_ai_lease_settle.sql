-- CF-247 s1380 (S1-Build; PC-20261129-PARALLEL-RESET and PC-20261129-1224-ACCELERATED-QA; Platform Admin 29 Nov 2026 13:4x AEDT chose "New settle
-- function"): a scholarship AI queue item whose lease expired on its last attempt is never claimed again (public.svc_scholarship_ai_next takes an
-- expired lease only while attempts < 3) and no job closes it, so it stays 'leased' for ever (live 29 Nov 2026: 90190, Manitoba, since 24 Nov, and
-- 95571, UQ Morris W Gunn, since 28 Nov; the only two).
-- Fix: security.scholarship_ai_lease_settle_v1() closes such items as failed with the reason 'lease expired after the last attempt' (the terminal
-- state the claim already uses for items it closes), and the existing job scholarship-ai-extract calls it before it fires. Nothing is asked again
-- (no paid call), no table, column, setting, route or job is added. public.svc_scholarship_ai_next is not changed: its live definition has no
-- checked-in migration (governance gap, recorded in the admin repository).
-- G3: not the consumer API (75/48 asserted). Manual locks and the active cron count are asserted unchanged.
-- Replaces: nothing (an expired lease on its last attempt had no settlement).
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the function and job edit

create or replace function security.scholarship_ai_lease_settle_v1() returns integer
language plpgsql security definer set search_path to '' as $f$
declare v_n int;
begin
  update pipeline.scholarship_ai_queue q
     set state = 'failed', done_at = now(), leased_until = null, skip_reason = 'lease expired after the last attempt'
   where q.state = 'leased' and q.leased_until < now()
     and q.attempts >= 3;  -- fixed: the claim's own attempt limit (public.svc_scholarship_ai_next takes an expired lease only while attempts < 3)
  get diagnostics v_n = row_count;
  if v_n > 0 then
    insert into pipeline.admin_control_events(area, action, target, detail, actor)
    values ('scholarships', 'ai_lease_settle', 'Scholarship AI queue', jsonb_build_object('settled', v_n, 'change', 's1380'), null);
  end if;
  return v_n;
end $f$;
comment on function security.scholarship_ai_lease_settle_v1() is
  'CF-247 s1380: closes a scholarship AI queue item whose lease expired on its last attempt (failed, ''lease expired after the last attempt''); called by job scholarship-ai-extract before it fires.';
revoke all on function security.scholarship_ai_lease_settle_v1() from public, anon, authenticated;

do $t$
declare v_id bigint; v_cmd text; v jsonb;
  v_old constant text := $c$select security.scholarship_ai_fire_v1() where security.quiet_hours_open_v1('scholarship-ai-extract')$c$;
  v_new constant text := $c$select security.scholarship_ai_lease_settle_v1(), security.scholarship_ai_fire_v1() where security.quiet_hours_open_v1('scholarship-ai-extract')$c$;
  v_locks bigint := (select count(*) from pipeline.manual_locks); v_jobs bigint := (select count(*) from cron.job where active);
begin
  select jobid, command into v_id, v_cmd from cron.job where jobname = 'scholarship-ai-extract';
  if v_id is null then raise exception 'guard: job scholarship-ai-extract not found'; end if;
  if v_cmd = v_new then raise notice 's1380 job command: already applied';
  elsif v_cmd <> v_old then raise exception 'guard: job scholarship-ai-extract command is not the expected one: %', v_cmd;
  else perform cron.alter_job(v_id, command => v_new);
  end if;
  update pipeline.automation_catalogue
     set description = description || ' Before it fires it closes any item whose lease expired on its last attempt (s1380).'
   where jobname = 'scholarship-ai-extract' and position('(s1380)' in description) = 0;
  v := security.consumer_api_check_v1();
  if jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 or (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 then
    raise exception 'post-check: the consumer API moved: %', v;
  end if;
  if (select count(*) from pipeline.manual_locks) <> v_locks then raise exception 'post-check: manual locks changed'; end if;
  if (select count(*) from cron.job where active) <> v_jobs then raise exception 'post-check: active job count changed'; end if;
end $t$;
