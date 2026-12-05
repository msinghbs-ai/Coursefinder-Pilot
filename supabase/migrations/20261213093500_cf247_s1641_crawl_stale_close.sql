-- CF-247 s1641 (S2-Build, 5 Dec 2026; COORD-20261205-121 (3)): a discovery crawl whose completion never arrives is closed.
--   Issue: nine crawls (f069b88c, 08a424a8, d59f5551, 71515155, 5af5e17c, 8be53541, 08a9c52f, 1fde8371, de022e0c) stopped storing pages between 13:09 and
--   13:11 on 5 Dec, short of their page limits, and no completion reached public.svc_ondemand_crawl_finish_v1. They stayed "running", holding their
--   on-demand requests and spend reservations, for hours.
--   (a) New security.ondemand_crawl_stale_close_v1(): every running crawl whose newest stored page (or its start, if none) is older than the setting
--       ondemand.crawl_stale_minutes is closed through its own finish path, public.svc_ondemand_crawl_finish_v1(firecrawl job, false, null, 0): the
--       reservation is settled at the pages stored, the on-demand request is closed, and the crawl is marked failed (incomplete). The reason is kept
--       in the crawl's refused column ("STALE: no new page for N minutes"). Its stored pages stay as they are.
--   (b) New job ondemand-crawl-stale-close every 10 minutes (catalogued, G1); its only number is the setting (G2).
--   Effective on deploy: its first run closes the nine.
-- Replaces: nothing (public.svc_ondemand_crawl_finish_v1 is unchanged and is the one way a crawl closes).
-- Retires: a crawl left running for ever when its completion callback is lost.
-- New setting ondemand.crawl_stale_minutes; new job. No table, no edge function. Nothing dropped or deleted. Consumer APIs untouched.

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'ondemand.crawl_stale_minutes', 'OnDemand crawl: close a crawl with no new page after',
        'A running discovery crawl whose newest stored page is older than this is closed through its finish path (spend settled at the pages stored, request closed, marked failed as incomplete).',
        'number', to_jsonb(90), 30, 1440, 'minutes', 3476, 'Job sizes', 'security.ondemand_crawl_stale_close_v1, job ondemand-crawl-stale-close (s1641)', 'CF-247 s1641 (COORD-20261205-121 (3))')
on conflict do nothing;

create or replace function security.ondemand_crawl_stale_close_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_min int := security.pipeline_num_v1('ondemand.crawl_stale_minutes', 90)::int; r record; v_done jsonb := '[]'::jsonb; a jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  for r in select c.id, c.firecrawl_job_id from pipeline.ondemand_crawls c
            where c.state = 'running' and c.firecrawl_job_id is not null and c.created_at < now() - make_interval(mins => v_min)
              and coalesce((select max(e.created_at) from pipeline.evidence_artifacts e where e.created_at >= c.created_at and e.metadata->>'crawl_id' = c.id::text),
                           c.created_at) < now() - make_interval(mins => v_min)
            order by c.created_at loop
    a := public.svc_ondemand_crawl_finish_v1(r.firecrawl_job_id, false, null, 0);
    if coalesce((a->>'ok')::boolean, false) then
      update pipeline.ondemand_crawls set refused = coalesce(refused, 'STALE: no new page for ' || v_min || ' minutes') where id = r.id;
    end if;
    v_done := v_done || jsonb_build_array(jsonb_build_object('crawl_id', r.id, 'answer', a));
  end loop;
  return jsonb_build_object('ok', true, 'stale_minutes', v_min, 'closed', v_done);
end $function$;
comment on function security.ondemand_crawl_stale_close_v1() is
  'CF-247 s1641: closes running discovery crawls with no new page for ondemand.crawl_stale_minutes through svc_ondemand_crawl_finish_v1 (settled at pages stored)';
revoke all on function security.ondemand_crawl_stale_close_v1() from public, anon, authenticated;

insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('ondemand-crawl-stale-close', 'Platform upkeep', 15, 'OnDemand crawl stale close', 'Every 10 minutes: closes a running discovery crawl whose newest stored page is older than ondemand.crawl_stale_minutes, through its finish path (spend settled at the pages stored, request closed, marked failed as incomplete).', 6, false, null)
on conflict (jobname) do nothing;
select cron.schedule('ondemand-crawl-stale-close', '*/10 * * * *', $cmd$select security.ondemand_crawl_stale_close_v1();$cmd$);
