-- CF-247 v7.2 "UniFinder run engine" (generic engine work: the university run's fetch, read and qualification stages).
-- APPROVED BY NAME: Platform Admin, 11 Dec 2026 about 11:19 AEDT (RULE 0.1), relayed by COORD-S1 11:20: "Approve: UniFinder run engine PR".
-- The Platform Admin's intent: "can this be done by engine with unifinder. Its just request to firecrawl for expected scrape and extracted outcome,
-- uni pages showcase same design and firecrawl needs to be guided what to find and scrapped agent should only help in vetting few and handover".
-- Built on the v7.2 UniFinder writers (approved by name 07:15; restart 10:46: "Make sure its aligned with v7.2 flow no old jobs, need converted if
-- required"). E8 (page text first) and E9 (the read stage reads what it can) shipped in part 1 (Pilot #2191, 20261215040000).
--
-- The end state: an agent declares a university's view and fields and vets a few pages; the engine maps, captures, reads, proves and admits.
-- What this changes, with no university value (RULE 0.5, 0.7):
--   E19  The run's fetch stage captured with a plain scrape and ignored the mapping's page_view. A course page is now captured through the
--        university's declared view (security.declared_view_url_v1: the active mapping, or a qualified one for a first run): its query, data path,
--        international address or declared steps (security.ondemand_page_capture_v3). A page with no buildable view is captured as before.
--   Pace At most fetch.max_in_flight_per_university captures of one university are in flight at once (the 10 Dec run sent 397 at once and Firecrawl
--        answered 500 and nothing). A capture refused by a transient fault (Firecrawl 500 or no answer, not recorded, a time-out) is planned again
--        once, after fetch.transient_retry_minutes; a second fault fails the page.
--   Why  Every failed or retried page keeps its reason on its fetch plan (university_fetch_plans.fetch_refusal). A page read through the declared
--        view whose page text lacks the view's marker records INTL_MARKER_MISSING. The capture worker (ondemand-crawl) keeps the database's own
--        answer when it cannot record a stored page, instead of a bare NOT_RECORDED.
--   Qual The qualification baseline 'admitted' compared only pages that admitted values were written from, so a run's new captures were never
--        compared. A page with no admitted value of its own is now bound through the run's fetch plan (plan, course, evidence) and compared with
--        that course's admitted value (security.uni_adapter_mapping_qualify_v2, md5-guarded edit). D74 already sees a capture at the course's
--        own link address (security.d74_same_course_page_v1), and the link writer binds the latest copy with page text (E5).
--
-- Replaces: security.workflow_stage_v1 (md5 dbbbe41bafe5f61247dabf9259dc25c9, the live body after 20261215040000: five exact edits in place),
--   security.uni_adapter_mapping_qualify_v2 (md5 b1b47fb742386361eb0d9c1dd686cce7: two exact edits in place)
-- Retires: the plain scrape of course pages in a university run; unbounded captures in flight; failures with no recorded reason; the admitted
--   baseline that could not see a run's new captures
-- G1: no job (the existing workflow dispatch runs the stages). G2: fetch.max_in_flight_per_university, fetch.transient_retry_minutes.
-- G3: no consumer object. No catalogue value. Locks and cron untouched. Nothing dropped or deleted. The write validator md5 covers neither function.
set local lock_timeout = '5s';  -- fixed: lock wait for the function edits

do $pre$
declare x record;
begin
  for x in select * from (values
    ('security.workflow_stage_v1(uuid,text,jsonb)', 'dbbbe41bafe5f61247dabf9259dc25c9'),
    ('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)', 'b1b47fb742386361eb0d9c1dd686cce7')) v(sig, m)
  loop
    if md5(pg_get_functiondef(x.sig::regprocedure)) <> x.m then raise exception 'UniFinder run engine pre-check: % is not the expected live body', x.sig; end if;
  end loop;
end $pre$;

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values
 ('pipeline', 'fetch.max_in_flight_per_university', 'University run: captures in flight a university', 'A university run sends no new capture while this many of its captures are still starting or running (E19 pacing: Firecrawl answered 500 and nothing when 397 were sent at once).',
  'number', to_jsonb(15), 1, 100, 'captures', 'Fetch', 'security.workflow_stage_v1', 615, 'v7.2 UniFinder run engine (Platform Admin approval 11 Dec 2026 11:19)'),
 ('pipeline', 'fetch.transient_retry_minutes', 'University run: minutes before a transient capture fault is tried again', 'A page refused by a transient fault (Firecrawl 500 or no answer, not recorded, a time-out) is planned again once, after this many minutes; a second fault fails it with its reason.',
  'number', to_jsonb(20), 1, 1440, 'minutes', 'Fetch', 'security.workflow_stage_v1', 616, 'v7.2 UniFinder run engine (Platform Admin approval 11 Dec 2026 11:19)')
on conflict (toolset_key, key) do nothing;

create or replace function pg_temp.v72r_edit(p_sig text, p_old text, p_new text, p_times int) returns void language plpgsql as $f$
declare v_def text := pg_get_functiondef(p_sig::regprocedure);
begin
  if (length(v_def) - length(replace(v_def, p_old, ''))) / length(p_old) <> p_times then
    raise exception 'UniFinder run engine: an edit of % is not found exactly % time(s)', p_sig, p_times;
  end if;
  execute replace(v_def, p_old, p_new);
end $f$;

-- 1. the variables the fetch stage needs
select pg_temp.v72r_edit('security.workflow_stage_v1(uuid,text,jsonb)',
  $a$        v_cap int; v_credits numeric; q record; v_res jsonb; v_why jsonb := '{}'::jsonb;$a$,
  $a$        v_cap int; v_credits numeric; q record; v_res jsonb; v_why jsonb := '{}'::jsonb;
        v_view jsonb; v_flight int;  -- v7.2 UniFinder run engine (E19)$a$, 1);

-- 2. settling a capture: the reason is kept; a transient fault is planned again once
select pg_temp.v72r_edit('security.workflow_stage_v1(uuid,text,jsonb)',
  $a$    for q in select f.id, c.state, c.refused, c.pages_stored, p.evidence_id, p.sha256, f.last_sha256 from pipeline.university_fetch_plans f$a$,
  $a$    for q in select f.id, c.state, c.refused, c.pages_stored, p.evidence_id, p.sha256, f.last_sha256, f.fetch_refusal from pipeline.university_fetch_plans f$a$, 1);
select pg_temp.v72r_edit('security.workflow_stage_v1(uuid,text,jsonb)',
  $a$        update pipeline.university_fetch_plans set state = 'failed', updated_at = now() where id = q.id;$a$,
  $a$        -- v7.2 UniFinder run engine: a transient capture fault is planned again once, after fetch.transient_retry_minutes; every other failure
        -- keeps its reason on the plan
        if coalesce(q.refused, 'NOT_RECORDED') ~ '^(FIRECRAWL_NOT_ACCEPTED_500|FIRECRAWL_NOT_ACCEPTED_NO_ANSWER|NOT_RECORDED|Signal timed out|STORE_FAILED)'  -- fixed: the capture worker's own transient codes
           and coalesce(q.fetch_refusal, '') not like 'RETRY:%' then
          update pipeline.university_fetch_plans set crawl_id = null, fetch_refusal = left('RETRY: ' || coalesce(q.refused, 'NOT_RECORDED'), 300), updated_at = now() where id = q.id;
          continue;
        end if;
        update pipeline.university_fetch_plans set state = 'failed', fetch_refusal = left(coalesce(q.refused, 'NOT_RECORDED'), 300), updated_at = now() where id = q.id;$a$, 1);

-- 3. sending captures: paced by the university's captures in flight, transient retries after their wait, course pages through the declared view
select pg_temp.v72r_edit('security.workflow_stage_v1(uuid,text,jsonb)',
  $a$    for q in select f.id, f.url from pipeline.university_fetch_plans f
              where f.provider_id = r.provider_id and f.state = 'planned' and f.crawl_id is null order by f.kind, f.id limit v_cap loop$a$,
  $a$    -- v7.2 UniFinder run engine (pacing): no more than fetch.max_in_flight_per_university captures of the university in flight at once
    select count(*) into v_flight from pipeline.university_fetch_plans f join pipeline.ondemand_crawls c on c.id = f.crawl_id
     where f.provider_id = r.provider_id and f.state = 'planned' and c.state in ('starting', 'running');
    v_cap := least(v_cap, greatest(0, security.pipeline_num_v1('fetch.max_in_flight_per_university', 15)::int - v_flight));
    for q in select f.id, f.url, f.kind from pipeline.university_fetch_plans f
              where f.provider_id = r.provider_id and f.state = 'planned' and f.crawl_id is null
                and (coalesce(f.fetch_refusal, '') not like 'RETRY:%'
                     or f.updated_at < now() - make_interval(mins => security.pipeline_num_v1('fetch.transient_retry_minutes', 20)::int))
              order by (coalesce(f.fetch_refusal, '') like 'RETRY:%'), f.kind, f.id limit v_cap loop$a$, 1);
select pg_temp.v72r_edit('security.workflow_stage_v1(uuid,text,jsonb)',
  $a$        v_res := security.ondemand_page_capture_v2(r.provider_id, q.url, 'workflow run ' || p_run || ' fetch', 'claude_session', coalesce(p_config->>'read', 'direct_first'), null);$a$,
  $a$        -- v7.2 UniFinder run engine (E19): a course page is captured through the university's declared view (query, data path, international
        -- address or declared steps) of its active mapping, or a qualified one for a first run; with no buildable view, as before
        v_view := case when q.kind = 'course' then security.declared_view_url_v1(r.provider_id, q.url, security.d74_reporting_year_v1()) end;
        if v_view is not null then
          v_res := security.ondemand_page_capture_v3(r.provider_id, v_view->>'url',
                     'workflow run ' || p_run || ' fetch through the declared ' || coalesce(v_view->>'type', 'steps') || ' view (v7.2 E19)', 'claude_session',
                     case when jsonb_typeof(v_view->'actions') = 'array' then 'firecrawl' else coalesce(p_config->>'read', 'direct_first') end,
                     null, case when jsonb_typeof(v_view->'actions') = 'array' then v_view->'actions' end);
        else
          v_res := security.ondemand_page_capture_v2(r.provider_id, q.url, 'workflow run ' || p_run || ' fetch', 'claude_session', coalesce(p_config->>'read', 'direct_first'), null);
        end if;$a$, 1);

-- 4. the read stage: once the page text of the run's captures is in, a page whose text lacks the declared view's marker keeps that reason
select pg_temp.v72r_edit('security.workflow_stage_v1(uuid,text,jsonb)',
  $a$    -- v7.2 writers E9: no runnable field module is no reason to refuse the university; its page text is read (above) and the stage ends$a$,
  $a$    -- v7.2 UniFinder run engine: a course page of this run whose page text lacks the declared view's marker records why (the values on it are
    -- refused by D74 as INTERNATIONAL_VIEW_UNPROVED; the plan says so)
    update pipeline.university_fetch_plans f set fetch_refusal = 'INTL_MARKER_MISSING', updated_at = now()
      from (select v.mapping #>> '{page_view,marker}' mk from pipeline.uni_adapter_mapping_versions v
             where v.provider_id = r.provider_id and jsonb_typeof(v.mapping->'page_view') = 'object'
               and (v.state in ('active', 'qualified') or exists (select 1 from pipeline.mapping_module_state s where s.provider_id = v.provider_id and s.active_version = v.version))
             order by (v.state = 'active') desc, v.version desc limit 1) m
     where f.provider_id = r.provider_id and f.kind = 'course' and f.evidence_id is not null and f.last_fetched_at >= r.started_at
       and f.fetch_refusal is distinct from 'INTL_MARKER_MISSING'
       and nullif(btrim(coalesce(m.mk, '')), '') is not null and security.regex_ok_v1(m.mk)
       and exists (select 1 from pipeline.evidence_artifacts e join pipeline.reader_job_results t on t.evidence_id = e.id and t.route = 'page_text_v1' and t.status = 'ok'
                                                                and t.evidence_sha256 is not distinct from e.content_hash
                    where e.id = f.evidence_id and coalesce(t.output->>'text', '') !~* m.mk);
    -- v7.2 writers E9: no runnable field module is no reason to refuse the university; its page text is read (above) and the stage ends$a$, 1);

-- 5. qualification: a run's new capture is bound through its fetch plan and compared with the course's admitted value
select pg_temp.v72r_edit('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)',
  $a$                            where p_baseline = 'admitted_subset' and i.evidence_id = res.evidence_id and c.provider_id = p_provider and i.status = 'active') u) k
      cross join lateral (select jsonb_build_object($a$,
  $a$                            where p_baseline = 'admitted_subset' and i.evidence_id = res.evidence_id and c.provider_id = p_provider and i.status = 'active') u) k0
      -- v7.2 UniFinder run engine: a page no admitted value was written from is bound through the run's fetch plan (plan, course, evidence)
      cross join lateral (select case when coalesce(cardinality(k0.cs), 0) > 0 then k0.cs
                                      else (select array_agg(distinct fp.course_id) from pipeline.university_fetch_plans fp
                                             join catalogue.courses c on c.id = fp.course_id and c.provider_id = p_provider
                                            where fp.provider_id = p_provider and fp.evidence_id = res.evidence_id and fp.course_id is not null) end cs,
                                 coalesce(cardinality(k0.cs), 0) = 0 via_plan) k
      cross join lateral (select jsonb_build_object($a$, 1);
select pg_temp.v72r_edit('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)',
  $a$                   where f.course_id = k.cs[1] and f.evidence_id = res.evidence_id and f.status = 'active' and f.audience = 'international'$a$,
  $a$                   where f.course_id = k.cs[1] and (f.evidence_id = res.evidence_id or k.via_plan) and f.status = 'active' and f.audience = 'international'$a$, 1);

-- read-back
do $chk$
declare d text;
begin
  d := pg_get_functiondef('security.workflow_stage_v1(uuid,text,jsonb)'::regprocedure);
  if position('security.ondemand_page_capture_v3(r.provider_id, v_view->>''url''' in d) = 0
     or position('fetch.max_in_flight_per_university' in d) = 0 or position('''RETRY: ''' in d) = 0
     or position('fetch_refusal = left(coalesce(q.refused, ''NOT_RECORDED''), 300)' in d) = 0
     or position('''INTL_MARKER_MISSING''' in d) = 0
     or position('security.page_text_ensure_v1(r.provider_id,' in d) = 0 then
    raise exception 'UniFinder run engine read-back failed: the fetch stage is not paced, does not capture through the declared view or does not keep reasons';
  end if;
  d := pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure);
  if position('(f.evidence_id = res.evidence_id or k.via_plan)' in d) = 0 or position('pipeline.university_fetch_plans fp' in d) = 0 then
    raise exception 'UniFinder run engine read-back failed: the admitted baseline does not see a run''s captures';
  end if;
end $chk$;
