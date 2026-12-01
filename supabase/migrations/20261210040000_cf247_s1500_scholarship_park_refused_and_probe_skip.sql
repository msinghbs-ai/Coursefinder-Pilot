-- CF-247 s1500 (1 Dec 2026, S1-Build single engineering channel; Platform Admin 10:45 AEDT, BL-7 and BL-8).
-- BL-7: scholarship provider discovery stopped ("30 waiting, nothing processed"). Each 10-minute run took the same unread candidates first. Their paid
--   read is refused by svc_fc_spend as not_eligible (DR-15, s1199: a provider outside the scholarship spend rule may not spend a scrape on a new candidate
--   page). The worker hands them back as "deferred", and they come round again within the hour, ahead of the pages it could read (182 refusals on 1 Dec;
--   168 unread candidates match the rule).
--   Change: svc_scholarship_candidate_record parks such a page instead of re-queueing it (read_status and admit_status "skipped", with the reason). A page
--   of an eligible provider, or one already admitted, is re-queued as before. The 168 waiting now are parked once. Nothing is deleted; a parked page
--   keeps its address and can be opened again if the spend rule changes.
-- BL-8: the consumer API alert "search_master_page2 failing" was never a failure. The probe was skipped for its time budget (admit.consumer_snapshot_budget_ms)
--   while earlier probes ran slowly in busy minutes. security.platform_health_check_v1 counted "ok is not true", which includes a skip, as failing.
--   Change: only "ok = false" is failing; a skip stays in the snapshot as skipped. The job platform-health moves from :x8 to :x9 (9-59/10). Cron jobs
--   started in the last 3 hours, by minute of ten: :x9 2,468 busy seconds against 3,146 at :x8, and the heavy :x3, :x4 and :x6 run before it.
-- Both functions are changed by replacing one checked fragment of their live definition (md5 read 1 Dec 2026 11:20 AEDT).
-- G1: the job is unchanged (schedule only). G2: no new value. G3: no consumer object (checked). Locks unchanged; active cron count unchanged by this.
-- Replaces: public.svc_scholarship_candidate_record and security.platform_health_check_v1 as they were (one fragment each)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $g$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then
    raise exception 'guard: consumer API baseline is not 75/48 with no drift: %', v;
  end if;
  if md5(pg_get_functiondef('public.svc_scholarship_candidate_record(bigint,text,integer,text,text,text,text,jsonb)'::regprocedure)) <> 'e25eedc4b40060dd7116903f9fbf0d14' then
    raise exception 'pre-check: svc_scholarship_candidate_record changed since it was read';
  end if;
  if md5(pg_get_functiondef('security.platform_health_check_v1(boolean)'::regprocedure)) <> '017f4d29908217a9c5c884c8b027dde5' then
    raise exception 'pre-check: platform_health_check_v1 changed since it was read';
  end if;
end $g$;

create temp table s1500_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job where active) cron,
       (select count(*) from pipeline.scholarship_page_candidates) cands,
       (select count(*) from pipeline.scholarship_page_candidates c where c.read_status is null and not security.fc_sch_eligible_v1(c.provider_id)
           and not exists (select 1 from pipeline.scholarship_pages sp join scholarship.scholarships s on s.id = sp.scholarship_id where s.provider_id = c.provider_id and sp.url = c.url)) to_park;

-- BL-7: park a page whose paid read the spend rule refuses
do $r$
declare d text := pg_get_functiondef('public.svc_scholarship_candidate_record(bigint,text,integer,text,text,text,text,jsonb)'::regprocedure);
        o text := '  if p_read_status=''deferred'' then -- out of time in this run: back to the queue unchanged';
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'pre-check: the deferred branch is not where it was read'; end if;
  execute replace(d, o,
'  -- s1500 (BL-7): a page whose paid read the spend rule refuses (DR-15: provider outside the scholarship spend rule, page not admitted) is parked, not re-queued
  if p_read_status=''deferred'' and exists (select 1 from pipeline.scholarship_page_candidates c where c.id=p_candidate_id and not security.fc_sch_eligible_v1(c.provider_id)
       and not exists (select 1 from pipeline.scholarship_pages sp join scholarship.scholarships s on s.id=sp.scholarship_id where s.provider_id=c.provider_id and sp.url=c.url)) then
    update pipeline.scholarship_page_candidates set read_status=''skipped'', admit_status=''skipped'', leased_until=null, read_at=now(),
           admit_reasons=array[''skipped: paid read refused, provider outside the scholarship spend rule (DR-15)'']
     where id=p_candidate_id;
    return jsonb_build_object(''admitted'',false,''parked'',true);
  end if;
' || o);
end $r$;

update pipeline.scholarship_page_candidates c
   set read_status = 'skipped', admit_status = 'skipped', leased_until = null, read_at = now(),
       admit_reasons = array['skipped: paid read refused, provider outside the scholarship spend rule (DR-15)']
 where c.read_status is null and not security.fc_sch_eligible_v1(c.provider_id)
   and not exists (select 1 from pipeline.scholarship_pages sp join scholarship.scholarships s on s.id = sp.scholarship_id where s.provider_id = c.provider_id and sp.url = c.url);

-- BL-8: a probe skipped for its time budget is not a failing probe
do $h$
declare d text := pg_get_functiondef('security.platform_health_check_v1(boolean)'::regprocedure);
        o text := 'and (e.v->>''ok'')::boolean is not true;';
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 'pre-check: the failing-probe test is not where it was read'; end if;
  execute replace(d, o, 'and (e.v->>''ok'')::boolean is false;  -- s1500 (BL-8): a probe skipped for its time budget (ok null) is skipped, not failing');
end $h$;

select cron.alter_job((select j.jobid from cron.job j where j.jobname = 'platform-health'), schedule => '9-59/10 * * * *');

do $post$
declare b record; v jsonb := security.consumer_api_check_v1();
begin
  select * into b from s1500_before;
  if (select count(*) from pipeline.scholarship_page_candidates) <> b.cands then raise exception 'post-check: candidates added or removed'; end if;
  if exists (select 1 from pipeline.scholarship_page_candidates c where c.read_status is null and not security.fc_sch_eligible_v1(c.provider_id)
              and not exists (select 1 from pipeline.scholarship_pages sp join scholarship.scholarships s on s.id = sp.scholarship_id where s.provider_id = c.provider_id and sp.url = c.url)) then
    raise exception 'post-check: a refused page is still waiting';
  end if;
  if pg_get_functiondef('public.svc_scholarship_candidate_record(bigint,text,integer,text,text,text,text,jsonb)'::regprocedure) !~ 's1500 \(BL-7\)' then raise exception 'post-check: the park branch is missing'; end if;
  if pg_get_functiondef('security.platform_health_check_v1(boolean)'::regprocedure) ~ 'boolean is not true;' then raise exception 'post-check: a skip still counts as failing'; end if;
  if (select schedule from cron.job where jobname = 'platform-health') <> '9-59/10 * * * *' then raise exception 'post-check: platform-health not moved'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job where active) <> b.cron then raise exception 'post-check: locks or cron changed'; end if;
  raise notice 'CF-247 s1500: % refused scholarship page(s) parked; probe skips are not failures; platform-health at :x9', b.to_park;
end $post$;
