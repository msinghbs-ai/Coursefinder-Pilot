-- CF-247 s2096 AdmitNow-Field-Deadline: a request for chosen courses never writes or counts another course (COORD-S1 release 89 item 2;
-- SS-Programme-Control 01:14 on s2092; S1-Build standing order v7.4.3 §2, AdmitNow-Field-Deadline approved by name).
--   * Defect: the deadline step handed each job of the fresh read to security.d74_deadline_batch_v1, which takes every proved row of the job.
--     A request for course A could fill an eligible unchosen course B, and the step counted that fill. Its "receipts" were rows examined, not
--     receipts. "No readings" and "no structured rows" moved on silently, so a missing read looked like nothing to do.
--   * Fix:
--     1. The governed writer takes an optional course scope: security.d74_deadline_batch_v1(provider, job, year, limit, courses). A row of a
--        course outside the scope is not taken (it stays for a later batch); the four-argument form is the same writer with no scope, so every
--        other caller is unchanged. Admit now passes the unit's chosen courses (null for a whole university).
--     2. Admit now counts filled, replaced and receipts only for rows written in scope, each with its real receipt id (detail
--        deadline_receipt_ids); the unit's receipts count is those receipts.
--     3. A job whose chosen courses were all read with a complete receipt, and that gave no closing-date reading or no structured row, is a
--        proved "nothing applicable": its courses are held ABSENT_ON_PAGE or NO_STRUCTURED_DEADLINE_ROWS. A chosen course the job did not read
--        (no ok result, or an incomplete receipt) fails the required work (counted failed), as in release 88.
--   * The D74 build is declared for this release's own change (key kept); any other drift stops the migration.
-- G3 untouched. Nothing dropped. Spend: none.
-- Replaces: the unscoped deadline batch in Admit now and its examined-rows receipt count
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2096-deadline-course-scope-contract.spec.mjs; rolled-back database test supabase/tests/s2096_deadline_course_scope.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

-- 1. the governed writer with an optional course scope (the live body, with the scope applied where rows are taken)
do $w$
declare v_def text := replace(pg_get_functiondef('security.d74_deadline_batch_v1(uuid,uuid,integer,integer)'::regprocedure), chr(13), '');
        v_old_head text := 'security.d74_deadline_batch_v1(p_provider uuid, p_job uuid, p_year integer, p_limit integer)';
        v_old_pick text := 'from security.d74_deadline_proofs_pick_v1(p_provider,p_job,p_year) v  /* PR J part 2: from candidates or D74 */
      where not exists(';
begin
  if md5(v_def) <> '8473907cdcc65c032157f2702bdea986' then raise exception 's2096 pre-check: d74_deadline_batch_v1 changed since it was read (md5 %)', md5(v_def); end if;
  if (length(v_def) - length(replace(v_def, v_old_head, ''))) / length(v_old_head) <> 1
     or (length(v_def) - length(replace(v_def, v_old_pick, ''))) / length(v_old_pick) <> 1 then
    raise exception 's2096 pre-check: the writer''s head or row pick is not where it was read';
  end if;
  v_def := replace(v_def, v_old_head, 'security.d74_deadline_batch_v1(p_provider uuid, p_job uuid, p_year integer, p_limit integer, p_courses uuid[])');
  v_def := replace(v_def, v_old_pick, 'from security.d74_deadline_proofs_pick_v1(p_provider,p_job,p_year) v  /* PR J part 2: from candidates or D74 */
      where (p_courses is null or v.course_id = any (p_courses))  /* CF-247 s2096: a course outside the scope is not taken */
        and not exists(');
  execute v_def;
end $w$;
comment on function security.d74_deadline_batch_v1(uuid, uuid, integer, integer, uuid[]) is
  'D74 governed closing-date writer (CF-247 s2096: with an optional course scope; a row of a course outside it is not taken and stays for a later batch).';
revoke all on function security.d74_deadline_batch_v1(uuid, uuid, integer, integer, uuid[]) from public, anon, authenticated;

create or replace function security.d74_deadline_batch_v1(p_provider uuid, p_job uuid, p_year integer, p_limit integer)
returns jsonb language sql security definer set search_path to '' as $f$
  -- CF-247 s2096: the same governed writer with no course scope
  select security.d74_deadline_batch_v1(p_provider, p_job, p_year, p_limit, null::uuid[])
$f$;

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2096 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2096 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- 2 and 3. the step: scope before the writer; a missing read fails, a proved "nothing applicable" holds by reason
select pg_temp.cf_edit_def('security.admit_now_deadline_v1(uuid)'::regprocedure, '38a0a649a672e3ab3a6f03face45fd2f',
  array[$oa$        b jsonb; v_tries int; v_courses int; r jsonb; v_next jsonb;$oa$,
        $ob$  v_next := jsonb_build_object('deadline_job', v_i + 1, 'deadline_busy', 0);
  select count(distinct g.course_id) into v_courses
    from pipeline.reader_job_item_results x join pipeline.coverage_course_pages g on g.evidence_id = x.evidence_id and g.status = 'bound'
   where x.job_id = v_job and x.status = 'ok' and (u.course_ids is null or g.course_id = any (u.course_ids));$ob$,
        $oc$  if v_src = 'no_readings' then return jsonb_build_object('state', 'more', 'counts', v, 'examined', 0, 'detail', v_next); end if;$oc$,
        $od$  b := security.d74_deadline_batch_v1(u.provider_id, v_job, v_year, security.pipeline_num_v1('d74.extra_rows_per_batch', 40)::int);$od$,
        $oe$  if b->>'reason' = 'NO_STRUCTURED_DEADLINE_ROWS' or not pg_input_is_valid(b->>'batch', 'uuid') then
    return jsonb_build_object('state', 'more', 'counts', v, 'examined', 0, 'detail', v_next);
  end if;
  r := security.admit_now_deadline_count_v1(p_unit, (b->>'batch')::uuid, v_job);$oe$],
  array[$na$        b jsonb; v_tries int; v_courses int; r jsonb; v_next jsonb; v_items int; v_complete boolean; v_first boolean;$na$,
        $nb$  v_next := jsonb_build_object('deadline_job', v_i + 1, 'deadline_busy', 0, 'deadline_last_batch', null);
  select count(distinct g.course_id) into v_courses
    from pipeline.reader_job_item_results x join pipeline.coverage_course_pages g on g.evidence_id = x.evidence_id and g.status = 'bound'
   where x.job_id = v_job and x.status = 'ok' and (u.course_ids is null or g.course_id = any (u.course_ids));
  -- CF-247 s2096: the chosen courses the job was asked to read, and whether its receipt is complete; a chosen course it did not read fails
  -- the required work, counted once for the job (on its first step)
  select count(distinct g.course_id) into v_items
    from pipeline.reader_job_items ji join pipeline.coverage_course_pages g on g.evidence_id = ji.evidence_id and g.status = 'bound'
   where ji.job_id = v_job and (u.course_ids is null or g.course_id = any (u.course_ids));
  select coalesce(bool_and(rc.complete), false) into v_complete from pipeline.reader_job_receipts_v1 rc where rc.job_id = v_job;
  v_first := u.detail->>'deadline_last_batch' is null;
  if v_first and (greatest(v_items - v_courses, 0) > 0 or (not v_complete and v_items > 0)) then
    v := jsonb_set(v, '{failed}', to_jsonb(greatest(v_items - v_courses, case when v_complete then 0 else 1 end)));
  end if;$nb$,
        $nc$  if v_src = 'no_readings' then
    -- CF-247 s2096: the chosen courses were read and no closing date was read on them: proved nothing applicable
    if v_courses > 0 and v_complete then v := security.admit_now_hold_v1(v, 'ABSENT_ON_PAGE', v_courses); end if;
    return jsonb_build_object('state', 'more', 'counts', v, 'examined', 0, 'detail', v_next);
  end if;$nc$,
        $nd$  -- CF-247 s2096: the unit's chosen courses only; a row of another course is not taken
  b := security.d74_deadline_batch_v1(u.provider_id, v_job, v_year, security.pipeline_num_v1('d74.extra_rows_per_batch', 40)::int, u.course_ids);$nd$,
        $ne$  if b->>'reason' = 'NO_STRUCTURED_DEADLINE_ROWS' or not pg_input_is_valid(b->>'batch', 'uuid') then
    -- CF-247 s2096: on the job's first step, read courses with no structured closing-date row are a proved "nothing applicable"
    if v_first and v_courses > 0 and v_complete then v := security.admit_now_hold_v1(v, 'NO_STRUCTURED_DEADLINE_ROWS', v_courses); end if;
    return jsonb_build_object('state', 'more', 'counts', v, 'examined', 0, 'detail', v_next);
  end if;
  r := security.admit_now_deadline_count_v1(p_unit, (b->>'batch')::uuid, v_job);
  r := jsonb_set(r, '{counts}', security.admit_now_add_v1(r->'counts', v));$ne$]);

-- 2. counting: only rows written in scope, with their real receipt ids
select pg_temp.cf_edit_def('security.admit_now_deadline_count_v1(uuid,uuid,uuid)'::regprocedure, '54c23b124ff0c7577d44c4950606da1f',
  array[$oa$        v_fence jsonb; v_claimed uuid[]; v_new date; v_event bigint; v_pub uuid[] := '{}'; v_examined int := 0; v_receipts int := 0;$oa$,
        $ob$    if d.reason = 'ADMITTED' then
      v := jsonb_set(v, '{filled}', to_jsonb((v->>'filled')::int + 1)); v_receipts := v_receipts + 1; v_examined := v_examined + 1;
      continue;
    end if;
    continue when u.course_ids is not null and (d.course_id is null or not d.course_id = any (u.course_ids));  -- outside the chosen courses$ob$,
        $oc$      v := jsonb_set(v, '{replaced}', to_jsonb((v->>'replaced')::int + 1)); v_receipts := v_receipts + 1; v_pub := v_pub || c.course_id;$oc$,
        $od$  return jsonb_build_object('counts', v, 'examined', v_examined, 'receipts', v_receipts);$od$],
  array[$na$        v_fence jsonb; v_claimed uuid[]; v_new date; v_event bigint; v_pub uuid[] := '{}'; v_examined int := 0; v_receipts int := 0;
        v_receipt_ids jsonb := '[]'::jsonb;$na$,
        $nb$    -- CF-247 s2096: only rows of the chosen courses are counted, a written row with its real receipt id
    continue when u.course_ids is not null and (d.course_id is null or not d.course_id = any (u.course_ids));  -- outside the chosen courses
    if d.reason = 'ADMITTED' then
      if d.receipt_id is null then v := jsonb_set(v, '{failed}', to_jsonb((v->>'failed')::int + 1)); v_examined := v_examined + 1; continue; end if;
      v := jsonb_set(v, '{filled}', to_jsonb((v->>'filled')::int + 1)); v_receipts := v_receipts + 1; v_examined := v_examined + 1;
      v_receipt_ids := v_receipt_ids || to_jsonb(d.receipt_id);
      continue;
    end if;$nb$,
        $nc$      v := jsonb_set(v, '{replaced}', to_jsonb((v->>'replaced')::int + 1)); v_receipts := v_receipts + 1; v_pub := v_pub || c.course_id;
      v_receipt_ids := v_receipt_ids || to_jsonb(v_event);$nc$,
        $nd$  return jsonb_build_object('counts', v, 'examined', v_examined, 'receipts', v_receipts, 'receipt_ids', v_receipt_ids);$nd$]);

-- 2. the unit: its receipts are the written receipts, and their ids are kept
select pg_temp.cf_edit_def('security.admit_now_field_chunk_v1(uuid)'::regprocedure, 'ed2229be0ed35579d69452c9790aadfa',
  array[$oa$         receipts = receipts + coalesce((r->>'examined')::int, 0), detail = detail || coalesce(r->'detail', '{}'::jsonb), chunks = chunks + 1,$oa$],
  array[$na$         -- CF-247 s2096: receipts are the rows written, each kept by its receipt id
         receipts = receipts + coalesce((r->>'receipts')::int, 0),
         detail = detail || coalesce(r->'detail', '{}'::jsonb)
                  || jsonb_build_object(u.field_step || '_receipt_ids', coalesce(detail->(u.field_step || '_receipt_ids'), '[]'::jsonb)
                                                                       || case when jsonb_typeof(r->'receipt_ids') = 'array' then r->'receipt_ids' else '[]'::jsonb end),
         chunks = chunks + 1,$na$]);

-- build identity: declare this release's own security.d74_* change (key kept); refuse any other drift
do $declare$
declare v_unexpected text;
begin
  select string_agg(fn, ', ' order by fn) into v_unexpected from security.d74_build_drift_v1()
   where fn not like 'd74_deadline_batch_v1(%';
  if v_unexpected is not null then raise exception 's2096: build drift holds bodies this release did not change: %', v_unexpected; end if;
  if exists (select from security.d74_build_drift_v1()) then
    perform security.d74_build_declare_v1('s2096 AdmitNow-Field-Deadline (release 89 item 2): deadline writer course scope; key kept', false);
  end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2096 read-back: build drift is not empty after the declaration'; end if;
end $declare$;

-- read-back
do $rb$
begin
  if strpos(pg_get_functiondef('security.d74_deadline_batch_v1(uuid,uuid,integer,integer,uuid[])'::regprocedure), 'where (p_courses is null or v.course_id = any (p_courses))') = 0 then
    raise exception 's2096 read-back: the writer has no course scope'; end if;
  if strpos(pg_get_functiondef('security.admit_now_deadline_v1(uuid)'::regprocedure), 'v_year, security.pipeline_num_v1(''d74.extra_rows_per_batch'', 40)::int, u.course_ids);') = 0 then
    raise exception 's2096 read-back: Admit now does not pass its chosen courses'; end if;
  if strpos(pg_get_functiondef('security.admit_now_field_chunk_v1(uuid)'::regprocedure), 'receipts = receipts + coalesce((r->>''receipts'')::int, 0),') = 0 then
    raise exception 's2096 read-back: the unit still counts examined rows as receipts'; end if;
  if has_function_privilege('authenticated', 'security.d74_deadline_batch_v1(uuid,uuid,integer,integer,uuid[])', 'execute') then
    raise exception 's2096 read-back: the scoped writer is open to signed-in users'; end if;
end $rb$;
