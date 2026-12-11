-- CF-247 s1908: the course page cycle gives re-pointing only part of its time, so captures are not starved (fix to s1905); and the contract check's
-- course_bound breach is appended as text (fix to s1904: it raised 'malformed array literal', so the gap-request follow-up of that ledger write was lost;
-- 4 such errors in pipeline.field_check_ledger_errors by 23:40).
-- Under the approvals by name of the Platform Admin, 11 Dec 2026 22:56 (the no-chat flow: re-point, UniScout, capture, read) and 23:06/23:07 (COORD-S1
-- brief items 1 to 3). A reported fix that ships live at once (Standing Mandate: Immediate Live Activation). Generic engine work.
--
-- Measured on the cycle's first live tick (11 Dec 23:37 AEDT): 100 re-points (fetch.batch_per_tick is 100) used the whole 45-second budget
-- (outcomes: no_proven_page 58, ambiguous 22, current_page_proven 19, conflict 1) and only 1 capture was requested, with 7,533 unproven links and
-- 14,241 proven links waiting for a capture. Re-pointing now stops at course_cycle.repoint_share_percent of the tick's time (50), so the capture,
-- UniScout and read steps always get the rest. The live tick body is md5-checked and each edit found once.
-- Replaces: the cycle's re-point step running until the whole tick budget is spent; the course_bound append in security.field_contract_check_v1
-- Retires: nothing
-- G1: no new job. G2: course_cycle.repoint_share_percent. G3: no consumer object. Nothing dropped or deleted.

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values ('pipeline', 'course_cycle.repoint_share_percent', 'Course page cycle: share of a tick for re-pointing',
        'Re-pointing links stops once this share of the tick''s time (gap.run_seconds) is used, so capture, UniScout and read always run.',
        'number', to_jsonb(50), 5, 95, 'percent', 'Course page cycle', 'security.course_page_cycle_tick_v1', 3932, 'CF-247 s1908 (fix to s1905)')
on conflict do nothing;

do $$
declare v_def text; v_n integer;
  a1 text := E'  v_text_ids uuid[]; v_prov uuid[]; v_rk bigint[]; v_open boolean[];\n';
  b1 text := E'  v_text_ids uuid[]; v_prov uuid[]; v_rk bigint[]; v_open boolean[];\n'
          || E'  v_cut_repoint timestamptz := clock_timestamp() + make_interval(secs => security.pipeline_num_v1(''gap.run_seconds'', 45)\n'
          || E'                              * greatest(5, least(95, security.pipeline_num_v1(''course_cycle.repoint_share_percent'', 50))) / 100.0);  -- CF-247 s1908 (fixed: the setting''s own range)\n';
  a2 text := E'    exit when clock_timestamp() >= v_cut;\n    begin\n      v_res := security.course_page_refind_v1';
  b2 text := E'    exit when clock_timestamp() >= v_cut_repoint;  -- CF-247 s1908: re-pointing has its share of the tick\n    begin\n      v_res := security.course_page_refind_v1';
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure) <> '55364708a1918aa43c44e2565c5f0c14' then
    raise exception 's1908: security.course_page_cycle_tick_v1 is not the expected live body (CF-247 s1905)';
  end if;
  v_def := pg_get_functiondef('security.course_page_cycle_tick_v1()'::regprocedure);
  v_n := (length(v_def) - length(replace(v_def, a1, ''))) / length(a1);
  if v_n <> 1 then raise exception 's1908: the declaration is found % time(s)', v_n; end if;
  v_n := (length(v_def) - length(replace(v_def, a2, ''))) / length(a2);
  if v_n <> 1 then raise exception 's1908: the re-point loop is found % time(s)', v_n; end if;
  execute replace(replace(v_def, a1, b1), a2, b2);
  if position('CF-247 s1908' in (select prosrc from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure)) = 0 then
    raise exception 's1908: the tick did not take the edit';
  end if;
end
$$;

do $$
declare v_def text; v_n integer;
  a text := 'out := out || (''CONTRACT_COURSE_BOUND'');';
  b text := 'out := out || ''CONTRACT_COURSE_BOUND''::text;  -- CF-247 s1908: a text element, not an array literal';
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.field_contract_check_v1(text,jsonb,integer,uuid)'::regprocedure) <> 'b1390ac68a575d04773d924e62096fda' then
    raise exception 's1908: security.field_contract_check_v1 is not the expected live body (CF-247 s1904)';
  end if;
  v_def := pg_get_functiondef('security.field_contract_check_v1(text,jsonb,integer,uuid)'::regprocedure);
  v_n := (length(v_def) - length(replace(v_def, a, ''))) / length(a);
  if v_n <> 1 then raise exception 's1908: the course_bound append is found % time(s)', v_n; end if;
  execute replace(v_def, a, b);
  -- self-test: a course that is not bound gives the breach (a fresh random id is never bound)
  if not (security.field_contract_check_v1('fees', jsonb_build_object('amount', 1), security.d74_reporting_year_v1(), gen_random_uuid()) @> array['CONTRACT_COURSE_BOUND']) then
    raise exception 's1908: the course_bound breach is not returned';
  end if;
end
$$;
