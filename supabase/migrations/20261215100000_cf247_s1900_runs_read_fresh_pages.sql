-- CF-247 s1900 "Build UniScout into the platform" part 1: university runs read their fresh pages themselves (lapse E25).
-- APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 at 18:40 AEDT in the COORD-S1 chat (RULE 0.1), answering "which changes do
-- you approve?": "Build UniScout into the platform" (a UniScout stage first in every university workflow, plus runs that read fresh pages
-- themselves, lapse E25). Lane S1-Build-Admission. Generic engine work: no university, course, address, pattern, amount, date or period wording.
--
-- Lapse E25. The university.standard read stage starts a controller cycle that reads each course's bound stored page
-- (pipeline.coverage_course_pages). A run's own fresh captures (pipeline.university_fetch_plans, fetched in this run) are not bound there, so a
-- whole-university run admitted nothing from them (28 minutes of read and admit steps per run, plus a 20-minute retry tail), and lanes submitted
-- fields_v1 on the fresh captures by hand.
--
-- 1. security.workflow_stage_v1, read stage: once the run's fresh captures have their page_text_v1 reading (unchanged, v7.2 E8) and the marker check
--    has run (unchanged: a capture whose text lacks the declared view's marker records INTL_MARKER_MISSING on its plan and is not presented), the
--    run's fresh course captures (kind course, fetched in this run, with a course on the plan) are submitted to fields_v1 through the governed
--    route lanes use (public.svc_ondemand_submit_v1, with its existing skips for pages already queued or already filled), with the mapping the run
--    captured with (an active module's version, else the newest active or qualified version), the D74 reporting year and the run's reader build.
--    D74's existing ticks judge the job in this run. Each page is its plan's course page; D74 binds it to that course through the course's own
--    official link and its identity checks (GOLD2), so no new identity path is added. Once per run (found again by the job's reason).
-- 2. The bound-page cycle that follows is unchanged; the stage's answer carries what was submitted (detail.fresh_fields).
-- G1: no job (the existing workflow dispatch runs the stage). G2: no new value. G3: no consumer object. Nothing dropped or deleted.
-- Guard: the live body is md5-checked first (prosrc 291e9e3557e7a2982b35d5e41e6eadcc, read 11 Dec 2026 19:25 AEDT) and each edit is found once.
-- Replaces: security.workflow_stage_v1 (read stage: fresh captures presented); in place
-- Retires: lanes submitting a run's fresh captures by hand (lane prompt step "PRESENT"), once this is live
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $do$
declare
  v_def text; v_n int; ed jsonb; pr jsonb;
  edits jsonb := jsonb_build_array(
    jsonb_build_object('fn', 'security.workflow_stage_v1(uuid,text,jsonb)', 'md5', '291e9e3557e7a2982b35d5e41e6eadcc', 'pairs', jsonb_build_array(
      jsonb_build_array($a$        v_view jsonb; v_flight int;  -- v7.2 UniFinder run engine (E19)
$a$,
                        $b$        v_view jsonb; v_flight int;  -- v7.2 UniFinder run engine (E19)
        v_ids uuid[]; v_map jsonb; v_fresh jsonb;  -- CF-247 s1900 (E25)
$b$),
      jsonb_build_array($a$    -- v7.2 writers E9: no runnable field module is no reason to refuse the university; its page text is read (above) and the stage ends
    a := security.mdg_cycle_module_plan_v1(r.provider_id, substring(('fields-v1@' || r.build) from '@([0-9a-f]{12})$'));
$a$,
                        $b$    -- CF-247 s1900 (E25): the run's own fresh course captures are presented to fields_v1 as soon as their page text is in, so D74 judges them in this
    -- run, as a lane would; a capture whose text lacks the declared view's marker (INTL_MARKER_MISSING, above) is not presented. Each is the capture
    -- of its plan's course page (the plan's course_id); D74 binds it to that course through the course's own official link and its identity checks.
    -- Once per run: a later entry of this stage finds the job by its reason; the submit itself skips pages already queued or already filled.
    if not exists (select 1 from pipeline.reader_jobs j where j.route = 'fields_v1' and j.reason like 'workflow run ' || p_run || ' read: fields_v1 of fresh captures%') then
      v_ids := array(select distinct f.evidence_id from pipeline.university_fetch_plans f
                      where f.provider_id = r.provider_id and f.kind = 'course' and f.course_id is not null and f.evidence_id is not null
                        and f.state = 'fetched' and f.last_fetched_at >= r.started_at and f.fetch_refusal is distinct from 'INTL_MARKER_MISSING');
      -- the mapping the run captured with: an active module's version, else the newest active or qualified version (as the declared view)
      select v.mapping into v_map from pipeline.uni_adapter_mapping_versions v
       where v.provider_id = r.provider_id
         and (v.state in ('active', 'qualified') or exists (select 1 from pipeline.mapping_module_state s where s.provider_id = v.provider_id and s.active_version = v.version))
       order by exists (select 1 from pipeline.mapping_module_state s where s.provider_id = v.provider_id and s.active_version = v.version) desc,
                (v.state = 'active') desc, v.version desc limit 1;
      if coalesce(cardinality(v_ids), 0) > 0 and v_map is not null then
        begin
          v_fresh := public.svc_ondemand_submit_v1(r.provider_id, 'fields_v1', v_ids, null, jsonb_build_object('by_provider', jsonb_build_object(r.provider_id::text, v_map)),
                       security.d74_reporting_year_v1(), 'workflow run ' || p_run || ' read: fields_v1 of fresh captures (CF-247 s1900, E25)', r.build, null);
          v_fresh := jsonb_build_object('pages', cardinality(v_ids), 'jobs', v_fresh->'jobs', 'already_filled_skip', v_fresh->'already_filled_skip', 'already_queued', v_fresh->'already_queued');
        exception when others then
          v_fresh := jsonb_build_object('pages', cardinality(v_ids), 'refused', left(sqlerrm, 200));  -- the bound-page read below still runs
        end;
      else
        v_fresh := jsonb_build_object('pages', coalesce(cardinality(v_ids), 0), 'mapping', v_map is not null);
      end if;
    end if;
    -- v7.2 writers E9: no runnable field module is no reason to refuse the university; its page text is read (above) and the stage ends
    a := security.mdg_cycle_module_plan_v1(r.provider_id, substring(('fields-v1@' || r.build) from '@([0-9a-f]{12})$'));
$b$),
      jsonb_build_array($a$                                'state', jsonb_build_object('cycle', null, 'read', 'page_text_only', 'skipped', a->'skipped'), 'detail', a);$a$,
                        $b$                                'state', jsonb_build_object('cycle', null, 'read', 'page_text_only', 'skipped', a->'skipped'), 'detail', a || jsonb_build_object('fresh_fields', v_fresh));$b$),
      jsonb_build_array($a$    return jsonb_build_object('status', 'done', 'state', jsonb_build_object('cycle', v_cycle), 'detail', a);$a$,
                        $b$    return jsonb_build_object('status', 'done', 'state', jsonb_build_object('cycle', v_cycle), 'detail', a || jsonb_build_object('fresh_fields', v_fresh));$b$)))
  );
begin
  for ed in select * from jsonb_array_elements(edits) loop
    if (select md5(prosrc) from pg_proc where oid = (ed->>'fn')::regprocedure) <> ed->>'md5' then
      raise exception 's1900: % is not the expected live body', ed->>'fn';
    end if;
    v_def := pg_get_functiondef((ed->>'fn')::regprocedure);
    for pr in select * from jsonb_array_elements(ed->'pairs') loop
      v_n := (length(v_def) - length(replace(v_def, pr->>0, ''))) / length(pr->>0);
      if v_n <> 1 then raise exception 's1900: an edit of % is not found exactly once (% time(s))', ed->>'fn', v_n; end if;
      v_def := replace(v_def, pr->>0, pr->>1);
    end loop;
    execute v_def;
    if position('CF-247 s1900' in (select prosrc from pg_proc where oid = (ed->>'fn')::regprocedure)) = 0 then
      raise exception 's1900: % did not take the edit', ed->>'fn';
    end if;
  end loop;
end
$do$;
