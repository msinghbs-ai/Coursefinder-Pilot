-- Guards: UNTETHER-01 phase 5 (Untether-Cutover step 3, s2268; COORD-S1 releases 320 section 3, 321 section 2, 324 section 2). Run after s2197 (both files), s2264,
-- s2265, s2267 and its own migration in one transaction, then rolled back. The universities are picked at run time: every one with a configured central page.
-- The reader container is not called here: a stored answer is made from today's own reading, so this proves the store, the route, the switch and the
-- rollback; the comparison with the container's own answers is security.untether_op_compare_v1.
--   (A) the store refuses an answer whose dated term points at a line it does not carry;
--   (B) before the switch no reading uses a stored answer; the comparison names only equal readings that dated a term, never a hold;
--   (C) after the switch the central reading is the same and comes from the store (a marked answer is what is returned), also through the closing-date
--       proof (security.d74_deadline_central_proofs_v1) of a finished read where one is inside the look-back;
--   (D) after the rollback every reading is today's again.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare v_build text := security.reader_build_intended_v1() ->> 'build'; v_op text := 'central_deadline_join'; u uuid; r record; a jsonb; s jsonb; c jsonb; v_ptr jsonb := '[]'; v_ps uuid[] := '{}'; v_n int := 0; v_holds int := 0;
        v_all text; m0 text; m1 text; v_mark int; v_job uuid; v_year int; p0 text; p1 text; v_rows int := 0; v_pm int := 0; v_p uuid; v_orig jsonb;
begin
  if v_build is null then raise exception 's2268 setup: no confirmed intended reader build'; end if;
  if exists (select 1 from pipeline.untether_read_pointers where operation = v_op) then raise exception 's2268 setup: this operation is already switched'; end if;
  for u in select x.provider_id from (select distinct s0.provider_id from pipeline.mapping_module_state s0) x
            where security.reader_layout_v1(security.reader_rule_v1(x.provider_id, 'intakes', 'central_term_layout', '[]'::jsonb)) <> '{}'::jsonb loop
    v_ps := v_ps || u;
    for r in select * from security.untether_op_cases_v1(v_op, u) q order by q.input ->> 'year' loop
      a := jsonb_build_object('ok', true, 'op', v_op, 'op_version', 1, 'build', v_build, 'evidence_sha256', r.ref ->> 'copy', 'signature', repeat('0', 64), 'unbacked_values', '[]'::jsonb,
             'request', jsonb_build_object('evidence_id', r.evidence_id),
             'result', jsonb_build_object('hold', r.today -> 'hold', 'year', r.input -> 'year', 'dated', coalesce((select jsonb_agg(w.v || jsonb_build_object('spans',
                         jsonb_build_object('heading', 'c' || w.o || 'h', 'deadline', 'c' || w.o || 'd', 'start', 'c' || w.o || 's')) order by w.o) from jsonb_array_elements(r.today -> 'dated') with ordinality w(v, o)), '[]'::jsonb)),
             'spans', coalesce((select jsonb_agg(jsonb_build_object('id', 'c' || w.o || k.k, 'row', 0, 'text', w.v ->> 'quote')) from jsonb_array_elements(r.today -> 'dated') with ordinality w(v, o), (values ('h'), ('d'), ('s')) k(k)), '[]'::jsonb));
      if v_n = 0 and r.today ->> 'hold' is null and public.svc_untether_op_answer_store_v1(v_op, r.evidence_id, r.ref, a || '{"spans":[]}', 's2268 test') ->> 'reason' is distinct from 'SPAN_MISSING' then
        raise exception 's2268 (A): a dated term without its printed lines was not refused'; end if;
      s := public.svc_untether_op_answer_store_v1(v_op, r.evidence_id, r.ref, a, 's2268 test');
      if s ->> 'stored' is distinct from 'true' then raise exception 's2268 (A): %', s; end if;
      if r.today ->> 'hold' is null then v_n := v_n + 1; else v_holds := v_holds + 1; end if;
    end loop;
    c := security.untether_op_compare_v1(v_op, u);
    if jsonb_array_length(c -> 'differs') <> 0 or c -> 'equal' is distinct from c -> 'cases' then raise exception 's2268 (B): comparison %', c - 'pointers'; end if;
    v_ptr := v_ptr || (c -> 'pointers');
  end loop;
  if v_n = 0 or jsonb_array_length(v_ptr) <> v_n then raise exception 's2268 (B): % pointers for % readings that dated a term', jsonb_array_length(v_ptr), v_n; end if;
  v_all := $q$select md5(string_agg(q.today::text, '|' order by q.ref ->> 'key')), count(*) filter (where q.today::text like '%s2268 mark%') from unnest($1) p, security.untether_op_cases_v1('central_deadline_join', p) q$q$;
  execute v_all into m0, v_mark using v_ps;
  -- a finished read of one of them whose proof carries a central quote
  select j.id, p.id, y.yr into v_job, v_p, v_year from unnest(v_ps) p(id) join pipeline.reader_job_manifests m on exists (select from jsonb_array_elements(m.mappings) mm where mm ->> 'provider_id' = p.id::text)
    join pipeline.reader_jobs j on j.id = m.job_id and j.route = 'fields_v1' and j.state = 'done' and coalesce(j.finished_at, j.created_at) >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer)
    cross join lateral (select max((q.input ->> 'year')::int) yr from security.untether_op_cases_v1(v_op, p.id) q where q.today ->> 'hold' is null) y
   where y.yr is not null order by (select count(*) from pipeline.reader_job_item_results i where i.job_id = j.id and i.status = 'ok') desc, j.id limit 1;
  if v_job is not null then select md5(string_agg(z::text, '|' order by z::text)), count(*) into p0, v_rows from security.d74_deadline_central_proofs_v1(v_p, v_job, v_year) z; end if;
  select jsonb_object_agg(x.copy_digest || x.registration || x.rule_set_version, x.answer) into v_orig from pipeline.untether_op_answers x where x.operation = v_op;
  update pipeline.untether_op_answers x set answer = jsonb_set(x.answer, '{result,dated,0,quote}', '"s2268 mark"') where x.operation = v_op and x.answer #>> '{result,hold}' is null;
  execute v_all into m1, v_mark using v_ps;
  if m1 is distinct from m0 then raise exception 's2268 (B): a stored answer is read before any switch'; end if;
  perform security.untether_cutover_switch_v1(jsonb_build_object('inventory_run', 's2268-test', 'code_caller_rule', 'code-caller-v2', 'jobs_off', '[]'::jsonb, 'retiring', '[]'::jsonb, 'pointers', v_ptr),
                                              's2268 rolled-back rehearsal', 'S1-Build');  -- (C)
  execute v_all into m1, v_mark using v_ps;
  if v_mark <> v_n then raise exception 's2268 (C): % of % switched readings come from the store', v_mark, v_n; end if;
  update pipeline.untether_op_answers x set answer = v_orig -> (x.copy_digest || x.registration || x.rule_set_version) where x.operation = v_op;
  execute v_all into m1, v_pm using v_ps;
  if m1 is distinct from m0 then raise exception 's2268 (C): the central readings differ after the switch'; end if;
  if v_job is not null then
    select md5(string_agg(z::text, '|' order by z::text)) into p1 from security.d74_deadline_central_proofs_v1(v_p, v_job, v_year) z;
    if p1 is distinct from p0 then raise exception 's2268 (C): the closing-date proof rows differ after the switch'; end if;
  end if;
  perform security.untether_cutover_rollback_v1((select max(id) from pipeline.untether_cutovers), 's2268 rolled-back rehearsal', 'S1-Build');  -- (D)
  update pipeline.untether_op_answers x set answer = jsonb_set(x.answer, '{result,dated,0,quote}', '"s2268 mark"') where x.operation = v_op and x.answer #>> '{result,hold}' is null;
  execute v_all into m1, v_pm using v_ps;
  if m1 is distinct from m0 or exists (select 1 from pipeline.untether_read_pointers where operation = v_op and route = 'core') then raise exception 's2268 (D): a reading still comes from the store after the rollback'; end if;
  raise exception 'CF-DBTEST-PASSED s2268: % universities; % central readings that dated a term and % holds stored; % switched, all from the store and equal; % closing-date proof rows of a finished read equal before and after; rolled back to today''s reader',
    cardinality(v_ps), v_n, v_holds, v_mark, v_rows;
end $t$;
