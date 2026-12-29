-- Guards: UNTETHER-01 phase 5 (Untether-Cutover step 3, s2264; COORD-S1 releases 320 section 3, 321 section 2, 324 section 2). Run after s2197 (both files) and
-- its own migration in one transaction, then rolled back. The university is picked at run time (the one with the most course section readings).
-- The reader container is not called here: a stored answer is made from today's own reading (its spans numbered as the container numbers them), so
-- this proves the store, the route, the switch and the rollback; the comparison with the container's own answers is security.untether_op_compare_v1.
--   (A) the store refuses by name: unsigned, another build, another copy, an unbacked value; it stores a good answer once;
--   (B) before the switch no reading uses a stored answer; the comparison names only equal readings that read rows;
--   (C) security.untether_cutover_switch_v1 takes those pointers; the readings of the whole university are the same as before, now from the store
--       (a marked answer is what is returned), and the closing-date join's own reading function gives it;
--   (D) security.untether_cutover_rollback_v1 returns every reading to today's reader, and the pointer rows to their earlier state.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare v_p uuid; v_build text := security.reader_build_intended_v1() ->> 'build'; r record; a jsonb; v_rows jsonb; v_n int := 0; s jsonb; c jsonb; m0 text; m1 text; v_core int; v_sw jsonb; v_rb jsonb; v_k int;
        v_ptr jsonb; v_total int;
begin
  if v_build is null then raise exception 's2264 setup: no confirmed intended reader build'; end if;
  if (security.untether_cutover_state_v1() -> 'live_switches') is distinct from '[]'::jsonb and exists (select 1 from pipeline.untether_read_pointers where operation = 'term_date_join') then
    raise exception 's2264 setup: this operation is already switched'; end if;
  select x.provider_id into v_p from (select distinct s0.provider_id from pipeline.mapping_module_state s0) x
   where security.reader_layout_v1(security.reader_rule_v1(x.provider_id, 'intakes', 'course_section_layout', '[]'::jsonb)) <> '{}'::jsonb
   order by (select count(*) from catalogue.courses k where k.provider_id = x.provider_id and k.lifecycle_status = 'active') desc limit 1;
  if v_p is null then raise exception 's2264 setup: no university has a course section layout'; end if;
  select md5(string_agg(q.today::text, '|' order by q.intake_id)), count(*) into m0, v_total from security.untether_term_date_join_requests_v1(v_p) q;
  for r in select * from security.untether_term_date_join_requests_v1(v_p) q where jsonb_typeof(q.today -> 'proof') = 'object' order by q.intake_id limit 25 loop
    select jsonb_agg(jsonb_build_object('term', w.v -> 'term', 'span', 't' || (w.o - 1), 'month_only', coalesce(w.v -> 'month_only', 'false'::jsonb)) order by w.o) into v_rows
      from jsonb_array_elements(r.today #> '{proof,rows}') with ordinality w(v, o);
    a := jsonb_build_object('ok', true, 'op', 'term_date_join', 'op_version', 1, 'build', v_build, 'evidence_sha256', r.ref ->> 'copy', 'signature', repeat('0', 64), 'unbacked_values', '[]'::jsonb,
           'request', jsonb_build_object('evidence_id', r.evidence_id), 'result', jsonb_build_object('hold', null, 'code', r.today #> '{proof,code}', 'rows', v_rows),
           'spans', jsonb_build_array(jsonb_build_object('id', 'section', 'row', 0, 'text', r.today #> '{proof,section}'))
                    || (select jsonb_agg(jsonb_build_object('id', 't' || (w.o - 1), 'row', (w.v ->> 'line')::int - 1, 'text', w.v -> 'quote') order by w.o)
                          from jsonb_array_elements(r.today #> '{proof,rows}') with ordinality w(v, o)));
    if v_n = 0 then  -- (A)
      if public.svc_untether_op_answer_store_v1('term_date_join', r.evidence_id, r.ref, a - 'signature', 's2264 test') ->> 'reason' is distinct from 'UNSIGNED'
         or public.svc_untether_op_answer_store_v1('term_date_join', r.evidence_id, r.ref, a || '{"build":"another"}', 's2264 test') ->> 'reason' is distinct from 'BUILD_NOT_CONFIRMED'
         or public.svc_untether_op_answer_store_v1('term_date_join', r.evidence_id, r.ref || jsonb_build_object('copy', repeat('a', 64)), a, 's2264 test') ->> 'reason' is distinct from 'ANOTHER_COPY'
         or public.svc_untether_op_answer_store_v1('term_date_join', r.evidence_id, r.ref, a || '{"unbacked_values":[{"term":"x"}]}', 's2264 test') ->> 'reason' is distinct from 'UNBACKED_VALUE' then
        raise exception 's2264 (A): an answer that must be refused was not refused by its name'; end if;
      if exists (select 1 from pipeline.untether_op_answers) then raise exception 's2264 (A): a refused answer was stored'; end if;
    end if;
    s := public.svc_untether_op_answer_store_v1('term_date_join', r.evidence_id, r.ref, a, 's2264 test');
    if s ->> 'stored' = 'true' then v_n := v_n + 1; elsif s ->> 'reason' is distinct from 'ALREADY_STORED' then raise exception 's2264 (A): %', s; end if;
  end loop;
  if v_n < 1 then raise exception 's2264 setup: today''s reader proves no section at this university'; end if;
  -- (B)
  select count(*) into v_core from security.untether_term_date_join_requests_v1(v_p) q where security.untether_op_answer_v1('term_date_join', q.ref) is not null;
  if v_core <> 0 then raise exception 's2264 (B): % readings use a stored answer before any switch', v_core; end if;
  c := security.untether_op_compare_v1('term_date_join', v_p); v_ptr := c -> 'pointers'; v_k := jsonb_array_length(v_ptr);
  if jsonb_array_length(c -> 'differs') <> 0 or (c ->> 'answered')::int < v_n or v_k < 1 or v_k > v_n then raise exception 's2264 (B): comparison %', c - 'pointers'; end if;
  -- (C)
  v_sw := security.untether_cutover_switch_v1(jsonb_build_object('inventory_run', 's2264-test', 'code_caller_rule', 'code-caller-v2', 'jobs_off', '[]'::jsonb, 'retiring', '[]'::jsonb, 'pointers', v_ptr),
                                              's2264 rolled-back rehearsal', 'S1-Build');
  select md5(string_agg(q.today::text, '|' order by q.intake_id)), count(*) filter (where security.untether_op_answer_v1('term_date_join', q.ref) is not null) into m1, v_core
    from security.untether_term_date_join_requests_v1(v_p) q;
  if m1 is distinct from m0 or v_core < v_k then raise exception 's2264 (C): readings % after the switch, % from the store', case when m1 = m0 then 'equal' else 'DIFFER' end, v_core; end if;
  update pipeline.untether_op_answers x set answer = jsonb_set(x.answer, '{spans,0,text}', '"s2264 mark"') where x.registration = v_ptr #>> '{0,registration}';
  if not exists (select 1 from security.untether_term_date_join_requests_v1(v_p) q where q.today #>> '{proof,section}' = 's2264 mark') then raise exception 's2264 (C): the stored answer is not what the reading function returns'; end if;
  -- (D)
  v_rb := security.untether_cutover_rollback_v1((select max(id) from pipeline.untether_cutovers), 's2264 rolled-back rehearsal', 'S1-Build');
  select md5(string_agg(q.today::text, '|' order by q.intake_id)), count(*) filter (where security.untether_op_answer_v1('term_date_join', q.ref) is not null) into m1, v_core
    from security.untether_term_date_join_requests_v1(v_p) q;
  if m1 is distinct from m0 or v_core <> 0 or exists (select 1 from pipeline.untether_read_pointers where operation = 'term_date_join' and route = 'core') then
    raise exception 's2264 (D): after the rollback % readings come from the store', v_core; end if;
  raise exception 'CF-DBTEST-PASSED s2264: % readings; % answers stored, 4 refusals named; % pointers switched, readings equal; rolled back to today''s reader', v_total, v_n, v_k;
end $t$;
