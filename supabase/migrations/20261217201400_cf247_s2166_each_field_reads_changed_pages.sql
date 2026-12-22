-- CF-247 s2166 Engine-Dispatch: in a cycle that reads fees and intakes at different mapping versions, a changed page is read by each field's job,
-- not only by the job built first; Admit now shows per field how many of the changed pages its jobs read (COORD-S1 release 146, 23 Dec 2026 03:50).
--   * Fault (live, 23 Dec 2026 02:25-02:54 AEDT). A new intakes version was switched on and 11 courses were rebound to new stored copies. An
--     Admit now unit (scope fees, intakes) started a cycle in which each of the 22 keys routed READY, the two fields at different mapping
--     versions, so one reader job a field. security.mdg_cycle_start_v1 submits the fees job first; public.svc_ondemand_submit_v1's in-flight
--     guard (s1881) then counts every page already in an open job on the same route and reader version as queued, whatever settings that job
--     carries, so the intakes submission dropped the 11 pages as "already queued" in the fees job, and the cycle recorded that job only as fees.
--     Intakes filled 0; the governed intakes admit on read later wrote 19 rows for the same courses.
--   * Fix (generic dispatch; nothing about a university, course or field value):
--     (1) public.svc_ondemand_submit_v1: a page counts as already queued only when the open job holding it recorded the same item inputs for it
--         (pipeline.reader_item_inputs.input_sha256: the same stored bytes and the same settings, including that university's mapping). A page in
--         an open job with other item inputs (another field's mapping version) is read again in this submission. A job with no recorded inputs
--         for the page keeps today's answer (queued). Identical repeat submissions are still held (s1881 unchanged).
--     (2) security.mdg_cycle_start_v1 records in the cycle report, per field, the stored pages the cycle routed to that field's reading
--         (report.pages_by_field).
--     (3) security.admit_now_read_v1 adds to each field's counts changed_pages (those pages, the unit's own courses' pages when it has chosen
--         courses) and changed_pages_read (of those, the pages a job of that field, or of both fields, read ok), so a 0 is visible. A cycle
--         started before this change has no record and shows neither count.
--   * Each live body is edited only from the definition md5 read live on 23 Dec 2026 (each equal to its last migration); the migration stops
--     otherwise, and each fragment must occur exactly once.
-- No catalogue value. G3 untouched (no consumer function). Nothing dropped or deleted. No setting, no job, no schedule, no temporary table.
-- Replaces: the evidence-only in-flight guard of public.svc_ondemand_submit_v1 (s1881)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2166-each-field-reads-changed-pages-contract.spec.mjs; supabase/tests/s2166_each_field_reads_changed_pages.sql (rolled back)

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

-- (1) the in-flight guard compares the item inputs
do $s1$
declare v_sig regprocedure := 'public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure;
        v_def text := replace(pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure), chr(13), '');
        v_old text := $oa$     where x->>'evidence_id' = any (select f::text from unnest(coalesce(v_fresh, '{}'::uuid[])) f))
  select array_agg(distinct h.ev), coalesce(jsonb_agg(distinct h.job_id), '[]'::jsonb) into v_queued, v_queued_jobs from held h;$oa$;
        v_new text := $na$     where x->>'evidence_id' = any (select f::text from unnest(coalesce(v_fresh, '{}'::uuid[])) f)
       -- CF-247 s2166 (COORD-S1 release 146): queued only when the open job reads the page with the same item inputs (bytes and settings,
       -- including the university's mapping); a page another field's job reads at another mapping version is read again here
       and not exists (select 1 from pipeline.reader_item_inputs pi
                        where pi.job_id = o.job_id and pi.evidence_id::text = x->>'evidence_id' and pi.route = p_route
                          and pi.input_sha256 is distinct from v_inputs->(x->>'evidence_id')->>'input'))
  select array_agg(distinct h.ev), coalesce(jsonb_agg(distinct h.job_id), '[]'::jsonb) into v_queued, v_queued_jobs from held h;$na$;
begin
  if md5(v_def) <> 'dce2d864da70850a172c3b204dc39e4d' then raise exception 's2166 pre-check: % changed since it was read (definition md5 %)', v_sig, md5(v_def); end if;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's2166 pre-check: % fragment not found exactly once', v_sig; end if;
  execute replace(v_def, v_old, v_new);
end $s1$;

-- (2) the cycle records the pages it routed to each field
do $s2$
declare v_def text := replace(pg_get_functiondef('security.mdg_cycle_start_v1(uuid[],text,text,uuid)'::regprocedure), chr(13), '');
        v_old text := $ob$v_jobs, v_jobdom, jsonb_build_object('modules', v_plans),$ob$;
        v_new text := $nb$v_jobs, v_jobdom,
          -- CF-247 s2166 (COORD-S1 release 146): the stored pages routed to each field's reading, for the unit's per-field read count
          jsonb_build_object('modules', v_plans,
                             'pages_by_field', coalesce((select jsonb_object_agg(z.d, z.evs)
                                                           from (select r->>'d' d, jsonb_agg(distinct r->'e') evs from jsonb_array_elements(v_ready) r group by r->>'d') z),
                                                        '{}'::jsonb)),$nb$;
begin
  if md5(v_def) <> '453d2cf03641d773981aa8c7f82bfb51' then raise exception 's2166 pre-check: security.mdg_cycle_start_v1 changed since it was read (definition md5 %)', md5(v_def); end if;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's2166 pre-check: mdg_cycle_start_v1 fragment not found exactly once'; end if;
  execute replace(v_def, v_old, v_new);
end $s2$;

-- (3) Admit now shows per field how many of the changed pages its jobs read
do $s3$
declare v_def text := replace(pg_get_functiondef('security.admit_now_read_v1(uuid)'::regprocedure), chr(13), '');
        v_old1 text := $oc$v_refused text; v_rep int := 0;$oc$;
        v_new1 text := $nc$v_refused text; v_rep int := 0; v_chg bigint; v_chg_read bigint;$nc$;
        v_old2 text := $od$    v_counts := v_counts || jsonb_build_object(f, x);$od$;
        v_new2 text := $nd$    -- CF-247 s2166 (COORD-S1 release 146): the changed pages the cycle routed to this field (the unit's own courses' pages when it has chosen
    -- courses) and how many of them a job of this field, or of both fields, read ok; a cycle started before s2166 has no record and shows neither
    if jsonb_typeof((select y.report->'pages_by_field' from pipeline.mdg_cycles y where y.id = v_cycle)) = 'object' then
      select count(distinct pe.ev),
             count(distinct pe.ev) filter (where exists (
               select 1 from pipeline.mdg_cycles y2 cross join lateral jsonb_array_elements_text(coalesce(y2.jobs, '[]'::jsonb)) j2(job)
                 join pipeline.reader_job_items ri on ri.job_id::text = j2.job and ri.evidence_id = pe.ev and ri.status = 'ok'
                where y2.id = v_cycle and coalesce(y2.job_domains->>j2.job, 'both') in (f, 'both')))
        into v_chg, v_chg_read
        from (select (t #>> '{}')::uuid ev from pipeline.mdg_cycles y
                cross join lateral jsonb_array_elements(case when jsonb_typeof(y.report->'pages_by_field'->f) = 'array' then y.report->'pages_by_field'->f else '[]'::jsonb end) t
               where y.id = v_cycle) pe
       where u.course_ids is null
          or exists (select 1 from pipeline.coverage_course_pages g where g.evidence_id = pe.ev and g.status = 'bound' and g.course_id = any (u.course_ids));
      x := x || jsonb_build_object('changed_pages', v_chg, 'changed_pages_read', v_chg_read);
    end if;
    v_counts := v_counts || jsonb_build_object(f, x);$nd$;
begin
  if md5(v_def) <> '53d625a22503c0b784fa6804f216b231' then raise exception 's2166 pre-check: security.admit_now_read_v1 changed since it was read (definition md5 %)', md5(v_def); end if;
  if (length(v_def) - length(replace(v_def, v_old1, ''))) / length(v_old1) <> 1 or (length(v_def) - length(replace(v_def, v_old2, ''))) / length(v_old2) <> 1 then
    raise exception 's2166 pre-check: admit_now_read_v1 fragment not found exactly once'; end if;
  execute replace(replace(v_def, v_old1, v_new1), v_old2, v_new2);
end $s3$;

-- read-back
do $rb$
begin
  if strpos(pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure),
            'pi.input_sha256 is distinct from v_inputs->(x->>''evidence_id'')->>''input''') = 0 then
    raise exception 's2166 read-back: the in-flight guard does not compare item inputs'; end if;
  if strpos(pg_get_functiondef('security.mdg_cycle_start_v1(uuid[],text,text,uuid)'::regprocedure), '''pages_by_field''') = 0 then
    raise exception 's2166 read-back: the cycle does not record pages_by_field'; end if;
  if strpos(pg_get_functiondef('security.admit_now_read_v1(uuid)'::regprocedure), '''changed_pages_read''') = 0 then
    raise exception 's2166 read-back: Admit now does not count changed_pages_read'; end if;
end $rb$;
