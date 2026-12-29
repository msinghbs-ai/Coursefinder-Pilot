-- Guards: UNTETHER-01 phase 5 (Untether-Cutover step 3, s2267; COORD-S1 releases 320 section 3, 321 section 2, 324 section 2). Run after s2197 (both files), s2264
-- and its own migration in one transaction, then rolled back. The universities are picked at run time: every one whose closing dates come from term rows
-- and that has a finished read inside the look-back. The reader container is not called here: a stored answer is made from today's own reading, so this
-- proves the store, the route, the switch and the rollback; the comparison with the container's own answers is security.untether_op_compare_v1.
--   (A) an operation with no stored answers is refused; the store refuses by name (unsigned, another build, another copy, unbacked value, span missing);
--   (B) before the switch no reading uses a stored answer; the comparison names only equal readings that read rows, never a hold;
--   (C) after the switch the closing-date proof (security.d74_deadline_term_row_proofs_v1) of each university's read is the same, row for row, and the
--       switched starts come from the store (a marked answer is what is returned);
--   (D) after the rollback every reading is today's again.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare v_build text := security.reader_build_intended_v1() ->> 'build'; u record; r record; a jsonb; s jsonb; c jsonb; v_ptr jsonb := '[]'; v_n int := 0; v_holds int := 0; v_total int := 0; v_k int; v_unis int := 0;
        v_jobs jsonb := '[]'; v_before text; v_now text; v_rows int; v_mark int; v_op text := 'term_row_deadline'; v_refused boolean := false; v_proofs text; v_orig jsonb;
begin
  if v_build is null then raise exception 's2267 setup: no confirmed intended reader build'; end if;
  if exists (select 1 from pipeline.untether_read_pointers where operation = v_op) then raise exception 's2267 setup: this operation is already switched'; end if;
  begin perform public.svc_untether_op_requests_v1('no_such_operation', gen_random_uuid(), 1); exception when sqlstate '22023' then v_refused := true; end;
  if not v_refused then raise exception 's2267 (A): an operation without stored answers was not refused'; end if;
  for u in
    select x.provider_id, (select j.id from pipeline.reader_jobs j join pipeline.reader_job_manifests m on m.job_id = j.id
                            where j.route = 'fields_v1' and j.state = 'done' and coalesce(j.finished_at, j.created_at) >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer)
                              and exists (select from jsonb_array_elements(m.mappings) mm where mm ->> 'provider_id' = x.provider_id::text)
                            order by (select count(*) from pipeline.reader_job_item_results i where i.job_id = j.id and i.status = 'ok') desc, j.id limit 1) job
      from (select distinct s0.provider_id from pipeline.mapping_module_state s0) x
     where security.term_row_layout_v1(security.reader_rule_v1(x.provider_id, 'intakes', 'term_row_layout', '[]'::jsonb)) <> '{}'::jsonb
       and security.reader_layout_v1(security.reader_rule_v1(x.provider_id, 'intakes', 'central_term_layout', '[]'::jsonb)) = '{}'::jsonb
  loop
    continue when u.job is null;
    v_unis := v_unis + 1;
    v_jobs := v_jobs || (select jsonb_agg(jsonb_build_object('p', u.provider_id, 'j', u.job, 'y', y.yr)) from (select distinct i.intake_year yr from catalogue.course_intakes i join catalogue.courses k on k.id = i.course_id
                                  where k.provider_id = u.provider_id and i.status = 'active' and i.start_date is not null and i.intake_year is not null) y);
    for r in select * from security.untether_op_cases_v1(v_op, u.provider_id) q order by q.intake_id loop
      v_total := v_total + 1;
      a := jsonb_build_object('ok', true, 'op', v_op, 'op_version', 1, 'build', v_build, 'evidence_sha256', r.ref ->> 'copy', 'signature', repeat('0', 64), 'unbacked_values', '[]'::jsonb,
             'request', jsonb_build_object('evidence_id', r.evidence_id),
             'result', case when r.today ->> 'hold' is not null then r.today || '{"rows":[]}' else r.today || jsonb_build_object('rows',
                         (select jsonb_agg((w.v - 'line' - 'quote') || jsonb_build_object('span', 't' || (w.o - 1)) order by w.o) from jsonb_array_elements(r.today -> 'rows') with ordinality w(v, o))) end,
             'spans', case when r.today ->> 'hold' is not null then '[]'::jsonb else
                         (select jsonb_agg(jsonb_build_object('id', 't' || (w.o - 1), 'row', (w.v ->> 'line')::int - 1, 'text', w.v -> 'quote') order by w.o) from jsonb_array_elements(r.today -> 'rows') with ordinality w(v, o)) end);
      if v_n = 0 and r.today ->> 'hold' is null then  -- (A)
        if public.svc_untether_op_answer_store_v1(v_op, r.evidence_id, r.ref, a - 'signature', 's2267 test') ->> 'reason' is distinct from 'UNSIGNED'
           or public.svc_untether_op_answer_store_v1(v_op, r.evidence_id, r.ref, a || '{"build":"another"}', 's2267 test') ->> 'reason' is distinct from 'BUILD_NOT_CONFIRMED'
           or public.svc_untether_op_answer_store_v1(v_op, r.evidence_id, r.ref || jsonb_build_object('copy', repeat('a', 64)), a, 's2267 test') ->> 'reason' is distinct from 'ANOTHER_COPY'
           or public.svc_untether_op_answer_store_v1(v_op, r.evidence_id, r.ref, a || '{"unbacked_values":[{"term":"x"}]}', 's2267 test') ->> 'reason' is distinct from 'UNBACKED_VALUE'
           or public.svc_untether_op_answer_store_v1(v_op, r.evidence_id, r.ref, a || '{"spans":[]}', 's2267 test') ->> 'reason' is distinct from 'SPAN_MISSING' then
          raise exception 's2267 (A): an answer that must be refused was not refused by its name'; end if;
      end if;
      s := public.svc_untether_op_answer_store_v1(v_op, r.evidence_id, r.ref, a, 's2267 test');
      if s ->> 'stored' = 'true' then if r.today ->> 'hold' is null then v_n := v_n + 1; else v_holds := v_holds + 1; end if;
      elsif s ->> 'reason' is distinct from 'ALREADY_STORED' then raise exception 's2267 (A): %', s; end if;
    end loop;
    c := security.untether_op_compare_v1(v_op, u.provider_id);  -- (B)
    if jsonb_array_length(c -> 'differs') <> 0 or c -> 'answered' is distinct from c -> 'cases' or c -> 'equal' is distinct from c -> 'cases' then raise exception 's2267 (B): comparison %', c - 'pointers'; end if;
    v_ptr := v_ptr || (c -> 'pointers');
  end loop;
  v_k := jsonb_array_length(v_ptr);
  if v_unis = 0 or v_n = 0 then raise exception 's2267 setup: no university reads a closing date from term rows'; end if;
  if v_k <> v_n then raise exception 's2267 (B): % pointers for % readings that read rows', v_k, v_n; end if;
  v_proofs := $q$select md5(string_agg(z::text, '|' order by z::text)), count(*), count(*) filter (where z.quote like '%s2267 mark%')
    from jsonb_array_elements($1) x, security.d74_deadline_term_row_proofs_v1((x ->> 'p')::uuid, (x ->> 'j')::uuid, (x ->> 'y')::int) z$q$;
  execute v_proofs into v_before, v_rows, v_mark using v_jobs;
  if v_rows = 0 or v_mark <> 0 then raise exception 's2267 setup: % proof rows, % marked', v_rows, v_mark; end if;
  select jsonb_object_agg(x.copy_digest || x.registration || x.rule_set_version, x.answer #> '{result,start_source}') into v_orig from pipeline.untether_op_answers x where x.operation = v_op and x.answer #>> '{result,hold}' is null;
  update pipeline.untether_op_answers x set answer = jsonb_set(x.answer, '{result,start_source}', '"s2267 mark"') where x.operation = v_op and x.answer #>> '{result,hold}' is null;
  execute v_proofs into v_now, v_total, v_mark using v_jobs;
  if v_now is distinct from v_before then raise exception 's2267 (B): a stored answer is read before any switch'; end if;
  perform security.untether_cutover_switch_v1(jsonb_build_object('inventory_run', 's2267-test', 'code_caller_rule', 'code-caller-v2', 'jobs_off', '[]'::jsonb, 'retiring', '[]'::jsonb, 'pointers', v_ptr),
                                              's2267 rolled-back rehearsal', 'S1-Build');  -- (C)
  execute v_proofs into v_now, v_total, v_mark using v_jobs;
  if v_mark = 0 or v_total <> v_rows then raise exception 's2267 (C): % of % proof rows come from the store', v_mark, v_total; end if;
  update pipeline.untether_op_answers x set answer = jsonb_set(x.answer, '{result,start_source}', v_orig -> (x.copy_digest || x.registration || x.rule_set_version))
   where x.operation = v_op and x.answer #>> '{result,hold}' is null;
  execute v_proofs into v_now, v_total, v_n using v_jobs;
  if v_now is distinct from v_before or v_n <> 0 then raise exception 's2267 (C): the proof rows differ after the switch'; end if;
  perform security.untether_cutover_rollback_v1((select max(id) from pipeline.untether_cutovers), 's2267 rolled-back rehearsal', 'S1-Build');  -- (D)
  update pipeline.untether_op_answers x set answer = jsonb_set(x.answer, '{result,start_source}', '"s2267 mark"') where x.operation = v_op and x.answer #>> '{result,hold}' is null;
  execute v_proofs into v_now, v_total, v_n using v_jobs;
  if v_now is distinct from v_before or exists (select 1 from pipeline.untether_read_pointers where operation = v_op and route = 'core') then raise exception 's2267 (D): a reading still comes from the store after the rollback'; end if;
  raise exception 'CF-DBTEST-PASSED s2267: % universities; % readings with rows and % holds stored, 6 refusals named; % pointers switched; % proof rows, % from the store, all equal before, after the switch and after the rollback',
    v_unis, v_k, v_holds, v_k, v_rows, v_mark;
end $t$;
