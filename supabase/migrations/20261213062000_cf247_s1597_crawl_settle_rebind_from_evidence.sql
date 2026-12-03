-- CF-247 s1597 (S1-Build, 4 Dec 2026; Platform Admin 07:15 item 4: overnight brief WP0.2b and WP0.6).
--   WP0.2b: an on-demand crawl reserves its page limit as Firecrawl spend when it starts. Its finish settled with the credits the edge reported,
--       and the edge reports none, so every crawl stayed reserved at its limit (usage rows 271925-271929: 200, 200, 200, 28, 496 against
--       550 pages stored). The finish now settles at the reported credits, or else at pages_stored (one credit a page), and records credits_used.
--       The finished crawls still unsettled are settled the same way here (through security.spend_settle_v1, which also corrects the usage row).
--   WP0.6: security.course_page_rebind_v1 cleared the page's identity and waited for the course-page read (coverage-read), which D22 retired, so a
--       rebind could never clear a held fee. It now settles identity from stored evidence: when a stored copy of the new address has a container
--       reading (fields_v1) that prints the course's own CRICOS code, the binding ends on identity cricos_code with that evidence (D29 rule).
--       Otherwise it says the identity waits for a container read of a stored copy, and nothing waits on coverage-read (next_read_at is left empty).
-- Replaces: public.svc_ondemand_crawl_finish_v1 (md5 71a367ad…) and security.course_page_rebind_v1 (md5 d83bb31d…), in place.
-- Retires: nothing.
-- No cron, job or switch. Nothing dropped or deleted. Consumer APIs untouched.

do $pre$
begin
  if md5(pg_get_functiondef('public.svc_ondemand_crawl_finish_v1(text,boolean,numeric,integer)'::regprocedure)) <> '71a367adbde3fe16fadd5197255203d6' then raise exception 's1597 pre-check: svc_ondemand_crawl_finish_v1'; end if;
  if md5(pg_get_functiondef('security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure)) <> 'd83bb31d74edd78bd933e555ed2ab87e' then raise exception 's1597 pre-check: course_page_rebind_v1'; end if;
end $pre$;

create or replace function public.svc_ondemand_crawl_finish_v1(p_job text, p_ok boolean, p_credits numeric, p_refused integer)
 returns jsonb language plpgsql security definer set search_path to '' as $function$
declare r pipeline.ondemand_crawls%rowtype; v_units numeric;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into r from pipeline.ondemand_crawls c where c.firecrawl_job_id = p_job and c.state = 'running' for update;
  if r.id is null then return jsonb_build_object('ok', false, 'code', 'UNKNOWN_CRAWL'); end if;
  -- s1597 (WP0.2b): the reported credits, else one credit for each page stored (the edge reports no credits for a crawl)
  v_units := coalesce(p_credits, r.pages_stored::numeric);
  perform security.spend_settle_v1(r.reservation_key, v_units,
                                   case when p_ok then 'crawl completed' else 'crawl failed' end || case when p_credits is null then ' (settled at pages stored)' else '' end);
  perform security.on_demand_close_v1(r.request_id);
  update pipeline.ondemand_crawls set state = case when p_ok then 'done' else 'failed' end, credits_used = v_units, pages_refused = pages_refused + coalesce(p_refused, 0), finished_at = now() where id = r.id;
  return jsonb_build_object('ok', true, 'credits', v_units);
end $function$;

-- the finished crawls still unsettled: settle at pages stored
do $back$
declare c record; v jsonb; n int := 0;
begin
  for c in select x.* from pipeline.ondemand_crawls x join pipeline.spend_reservations s on s.logical_key = x.reservation_key
            where x.state in ('done', 'failed') and x.credits_used is null and s.state <> 'settled' order by x.created_at loop
    v := security.spend_settle_v1(c.reservation_key, c.pages_stored::numeric, 's1597: crawl settled at pages stored (WP0.2b)');
    update pipeline.ondemand_crawls set credits_used = c.pages_stored where id = c.id;
    n := n + 1;
  end loop;
  raise notice 's1597: % finished crawls settled at pages stored', n;
end $back$;

create or replace function security.course_page_rebind_v1(p_course_id uuid, p_url text, p_basis text, p_reason text)
 returns text language plpgsql security definer set search_path to '' as $function$
declare v_old text; v_pid uuid; v_code text; v_ev uuid; v_out jsonb; v_res text;
begin
  select provider_id, upper(course_code) into v_pid, v_code from catalogue.courses where id = p_course_id;
  if v_pid is null then return 'unknown course'; end if;
  if exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = p_course_id and l.field in ('official_url', 'course_url')) then return 'locked'; end if;
  if exists (select 1 from pipeline.course_page_blocks b where b.course_id = p_course_id and b.url = p_url) then return 'blocked'; end if;
  select url into v_old from pipeline.coverage_course_pages where course_id = p_course_id;
  -- s1597 (WP0.6): no page read waits on coverage-read (retired by D22); next_read_at stays empty
  insert into pipeline.coverage_course_pages(course_id, provider_id, url, basis, status, bound_at, next_read_at, read_attempts)
  values (p_course_id, v_pid, p_url, p_basis, 'bound', now(), null, 0)
  on conflict (course_id) do update set url = excluded.url, basis = excluded.basis, status = 'bound', bound_at = now(),
         score = null, runner_up = null, read_status = null, read_at = null, http_status = null, fetched_via = null,
         identity_basis = null, evidence_id = null, candidates = null, leased_until = null, read_attempts = 0, next_read_at = null;
  -- identity from stored evidence: the latest stored copy of this address with a container reading that prints the course's own CRICOS code (D29)
  select e.id, r.output into v_ev, v_out
    from pipeline.evidence_artifacts e
    join lateral (select x.output from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'fields_v1' and x.status = 'ok'
                   order by x.recorded_at desc limit 1) r on true
   where e.source_url = p_url and e.storage_path is not null
     and (e.entity_id = p_course_id or e.entity_id is null and e.metadata->>'provider_id' = v_pid::text)
   order by e.created_at desc limit 1;
  if v_ev is not null and v_code ~ '^[0-9]{6}[A-Z]$'
     and (coalesce(v_out->'cricos_codes', '[]'::jsonb) ? v_code or upper(coalesce(v_out->>'cricos', '')) = v_code) then
    update pipeline.coverage_course_pages set identity_basis = 'cricos_code', evidence_id = v_ev, read_status = 'read', read_at = now()
     where course_id = p_course_id;
    v_res := 'identity cricos_code from stored evidence';
  elsif v_ev is not null then
    v_res := 'identity not proven: the stored copy (' || v_ev || ') does not print the course''s own code; identity left empty';
  else
    v_res := 'identity waits for a container read of a stored copy of this address';
  end if;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('coverage', 'rebind', 'course: ' || p_course_id, jsonb_build_object('course_id', p_course_id, 'old_url', v_old, 'new_url', p_url, 'basis', p_basis,
          'reason', p_reason, 'identity', v_res, 'evidence_id', v_ev), null);
  return case when v_old is not distinct from p_url then 'read again: ' else 'relinked: ' end || v_res;
end $function$;

do $post$
begin
  if position('pages_stored' in pg_get_functiondef('public.svc_ondemand_crawl_finish_v1(text,boolean,numeric,integer)'::regprocedure)) = 0
     or position('identity cricos_code from stored evidence' in pg_get_functiondef('security.course_page_rebind_v1(uuid,text,text,text)'::regprocedure)) = 0 then
    raise exception 's1597 post-check'; end if;
end $post$;
