-- Guards: UNTETHER-01 phase 5 (Untether-Cutover step 3, s2253; COORD-S1 releases 320 section 3, 321 section 2 and 436 section 1). Run after s2197 (both files),
-- s2264, s2267 and its own migration in one transaction, then rolled back. The university is picked at run time: the one with the most courses that
-- have no official link and a bound page. The reader container is not called here: a stored answer is made from today's own reading, so this proves the
-- store, the route, the switch and the rollback; the comparison with the container's own answers is security.untether_op_compare_v1.
--   (A) the two halves joined are the definition that was live (its md5), and that old definition gives the same rows, for the university read. from_evidence is
--       left out of every comparison: where two older copies of one address stand behind the same newest copy, the live function names either (a tie it
--       does not order; 2 of 237 rows on 29 December). It is a label in the batch's record and names the page whose text is still to be read;
--   (B) the store refuses by name (unsigned, another build, another copy, unbacked value, a proof not among the spans); every row of the link proof that has
--       a reading is among the readings asked for; before the switch no reading uses a stored answer; the comparison names only equal readings with a basis;
--   (C) after the switch the link proof is the same, row for row, and the switched rows come from the store (a marked answer is what is returned); an
--       answer that names another address, and a changed fact, are not used;
--   (D) after the rollback every reading is today's again;
--   (E) the other operations' lists still answer, and the request names the stored file, the field and no text.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare v_build text := security.reader_build_intended_v1() ->> 'build'; v_op text := 'official_link_identity'; v_year int := security.d74_reporting_year_v1(); v_unis uuid[]; u uuid; r record;
        v_one text; v_two text; v_old text; v_def text; a jsonb; s jsonb; c jsonb; q jsonb; v_ptr jsonb := '[]'; v_n int := 0; v_none int := 0; v_k int; v_rows int; v_mark int; v_miss int;
        v_before text; v_now text; v_old_rows text; v_sql text; v_orig jsonb; v_t0 timestamptz := clock_timestamp(); v_times text := ''; v_free text; v_free_now text;
begin
  if v_build is null then raise exception 's2253 setup: no confirmed intended reader build'; end if;
  if exists (select 1 from pipeline.untether_read_pointers where operation = v_op) then raise exception 's2253 setup: this operation is already switched'; end if;
  -- (A) the old definition, put together again from the two halves
  select prosrc into v_one from pg_proc where oid = 'security.d74_link_candidates_v1(uuid,integer,integer,boolean,boolean)'::regprocedure;
  select prosrc, pg_get_functiondef(oid) into v_two, v_def from pg_proc where oid = 'security.d74_link_proofs_v1(uuid,integer,integer)'::regprocedure;
  v_one := left(v_one, strpos(v_one, E'\n  -- CF-247 s2253: each candidate with') - 1);
  v_one := replace(replace(v_one, 'where p_all or not exists (', 'where not exists ('), 'on b.id = d.batch_id  -- CF-247 s2253: p_all', 'on b.id = d.batch_id');
  v_one := replace(v_one, 'limit case when p_all then null else greatest(0, coalesce(p_limit, 0)) end),  -- CF-247 s2253: p_all', 'limit greatest(0, coalesce(p_limit, 0))),');
  v_two := substr(v_two, strpos(v_two, '  reasons as ('));
  v_two := regexp_replace(v_two, 'case when j\.core is not null then j\.core->>''refusal'' else  -- CF-247 s2253\n\s+(security\.d74_link_page_refusal_v1\([^\n]*\), p_year\)) end,', '\1,');
  v_two := replace(v_two, E'         case when r.core is not null and r.core->>''quote'' is not null then r.core->>''quote'' else  -- CF-247 s2253\n', '');
  v_two := replace(v_two, 'else coalesce(r.title, r.o->>''title'') end end,', 'else coalesce(r.title, r.o->>''title'') end,');
  v_old := v_one || E',\n' || v_two;
  if md5(v_old) <> '6489bd49614a1d7c5250e1fb8c535ec8' then raise exception 's2253 (A): the two halves joined are not the live definition (%)', md5(v_old); end if;
  execute replace(split_part(v_def, 'AS $function$', 1), 'security.d74_link_proofs_v1(', 'security.d74_link_proofs_s2253_before(') || 'AS $function$' || v_old || '$function$';

  select array_agg(x.provider_id) into v_unis from (
    select k.provider_id from catalogue.courses k join pipeline.coverage_course_pages g on g.course_id = k.id and g.status = 'bound' and g.evidence_id is not null
     where k.lifecycle_status = 'active' and not exists (select 1 from catalogue.course_links l where l.course_id = k.id and l.link_type = 'official_course' and l.status = 'active')
     group by k.provider_id order by count(*) desc, k.provider_id limit 1) x;  -- fixed: one university fits one run
  if coalesce(cardinality(v_unis), 0) = 0 then raise exception 's2253 setup: no university has a candidate'; end if;
  v_sql := $q$select md5(string_agg((to_jsonb(z) - 'from_evidence')::text, '|' order by (to_jsonb(z) - 'from_evidence')::text)), count(*), count(*) filter (where z.quote = 'S2253MARK'), md5(string_agg((to_jsonb(z) - 'from_evidence' - 'quote')::text, '|' order by (to_jsonb(z) - 'from_evidence' - 'quote')::text))
    from unnest($1) x, security.d74_link_proofs_v1(x, $2, 5000) z$q$;
  execute v_sql into v_before, v_rows, v_mark, v_free using v_unis, v_year;
  execute replace(v_sql, 'd74_link_proofs_v1', 'd74_link_proofs_s2253_before') into v_old_rows, v_k, v_mark, v_free_now using v_unis, v_year;
  if v_rows = 0 or v_old_rows is distinct from v_before or v_k <> v_rows then
    raise exception 's2253 (A): % rows now, % by the old definition, or they differ', v_rows, v_k; end if;

  v_times := v_times || ' old and new ' || round(extract(epoch from clock_timestamp() - v_t0));
  foreach u in array v_unis loop  -- (B)
    for r in select * from security.untether_op_cases_v1(v_op, u) loop
      a := jsonb_build_object('ok', true, 'op', v_op, 'op_version', 1, 'build', v_build, 'evidence_sha256', r.ref ->> 'copy', 'signature', repeat('0', 64), 'unbacked_values', '[]'::jsonb,
             'request', jsonb_build_object('evidence_id', r.evidence_id), 'result', r.today,
             'spans', case r.today ->> 'basis' when 'cricos_code' then (select jsonb_agg(jsonb_build_object('id', 'code' || (w.o - 1), 'text', w.v) order by w.o) from regexp_split_to_table(r.today ->> 'quote', ' ') with ordinality w(v, o))
                                               when 'adapter_code' then jsonb_build_array(jsonb_build_object('id', 'address', 'text', r.today -> 'quote'))
                                               when 'exact_title' then jsonb_build_array(jsonb_build_object('id', 'title', 'text', r.today -> 'quote'))
                                               when 'partial_title' then jsonb_build_array(jsonb_build_object('id', 'title', 'text', r.today -> 'quote')) else '[]'::jsonb end);
      if v_n = 0 and r.today ->> 'basis' is not null then
        if public.svc_untether_op_answer_store_v1(v_op, r.evidence_id, r.ref, a - 'signature', 's2253 test') ->> 'reason' is distinct from 'UNSIGNED'
           or public.svc_untether_op_answer_store_v1(v_op, r.evidence_id, r.ref, a || '{"build":"another"}', 's2253 test') ->> 'reason' is distinct from 'BUILD_NOT_CONFIRMED'
           or public.svc_untether_op_answer_store_v1(v_op, r.evidence_id, r.ref || jsonb_build_object('copy', repeat('a', 64)), a, 's2253 test') ->> 'reason' is distinct from 'ANOTHER_COPY'
           or public.svc_untether_op_answer_store_v1(v_op, r.evidence_id, r.ref, a || '{"unbacked_values":[{"code":"x"}]}', 's2253 test') ->> 'reason' is distinct from 'UNBACKED_VALUE'
           or public.svc_untether_op_answer_store_v1(v_op, r.evidence_id, r.ref, a || '{"spans":[]}', 's2253 test') ->> 'reason' is distinct from 'SPAN_MISSING' then
          raise exception 's2253 (B): an answer that must be refused was not refused by its name'; end if;
      end if;
      s := public.svc_untether_op_answer_store_v1(v_op, r.evidence_id, r.ref, a, 's2253 test');
      if s ->> 'stored' = 'true' then if r.today ->> 'basis' is null then v_none := v_none + 1; else v_n := v_n + 1; end if;
      elsif s ->> 'reason' is distinct from 'ALREADY_STORED' then raise exception 's2253 (B): % for %', s, r.today; end if;
    end loop;
    v_times := v_times || ' stored ' || round(extract(epoch from clock_timestamp() - v_t0));
    c := security.untether_op_compare_v1(v_op, u);
    if jsonb_array_length(c -> 'differs') <> 0 or c -> 'answered' is distinct from c -> 'cases' or c -> 'equal' is distinct from c -> 'cases' then raise exception 's2253 (B): comparison %', c - 'pointers'; end if;
    v_ptr := v_ptr || (c -> 'pointers');
  end loop;
  v_k := jsonb_array_length(v_ptr); v_times := v_times || ' compared ' || round(extract(epoch from clock_timestamp() - v_t0));
  if v_n = 0 or v_k = 0 or v_k > v_n then raise exception 's2253 (B): % pointers for % readings with a basis', v_k, v_n; end if;
  -- every row of the proof with a reading was asked for
  select count(*) into v_miss from unnest(v_unis) x, security.d74_link_proofs_v1(x, v_year, 5000) z
   where z.reason not in ('PAGE_TEXT_NOT_READ', 'RETAINED_HASH_MISMATCH') and not exists (select 1 from pipeline.untether_op_answers o where o.operation = v_op and o.evidence_id = z.evidence_id
           and o.answer #>> '{result,link_url}' is not distinct from z.url and o.answer #>> '{result,basis}' is not distinct from z.basis);
  if v_miss <> 0 then raise exception 's2253 (B): % rows of the link proof have no reading in the list', v_miss; end if;

  select jsonb_object_agg(o.copy_digest || o.registration, jsonb_build_object('q', o.answer #> '{result,quote}', 's', o.answer -> 'spans')) into v_orig
    from pipeline.untether_op_answers o where o.operation = v_op and o.answer #>> '{result,basis}' is not null;
  update pipeline.untether_op_answers o set answer = jsonb_set(o.answer, '{result,quote}', '"S2253MARK"') || '{"spans":[{"id":"code0","text":"S2253MARK"},{"id":"address","text":"S2253MARK"},{"id":"title","text":"S2253MARK"}]}'
   where o.operation = v_op and o.answer #>> '{result,basis}' is not null;
  execute v_sql into v_now, v_k, v_mark, v_free_now using v_unis, v_year;
  if v_now is distinct from v_before then raise exception 's2253 (B): a stored answer is read before any switch'; end if;
  perform security.untether_cutover_switch_v1(jsonb_build_object('inventory_run', 's2253-test', 'code_caller_rule', 'code-caller-v2', 'jobs_off', '[]'::jsonb, 'retiring', '[]'::jsonb, 'pointers', v_ptr),
                                              's2253 rolled-back rehearsal', 'S1-Build');  -- (C)
  execute v_sql into v_now, v_k, v_mark, v_free_now using v_unis, v_year;
  if v_mark = 0 or v_k <> v_rows or v_free_now is distinct from v_free then raise exception 's2253 (C): % of % rows come from the store, or another column changed', v_mark, v_k; end if;
  v_times := v_times || ' switched ' || round(extract(epoch from clock_timestamp() - v_t0));
  -- an answer that names another address is not used
  update pipeline.untether_op_answers o set answer = jsonb_set(o.answer, '{result,link_url}', to_jsonb('x' || (o.answer #>> '{result,link_url}'))) where o.operation = v_op and o.answer #>> '{result,basis}' is not null;
  execute v_sql into v_now, v_k, v_miss, v_free_now using v_unis, v_year;
  if v_miss <> 0 or v_now is distinct from v_before then raise exception 's2253 (C): an answer for another address was used'; end if;
  update pipeline.untether_op_answers o set answer = jsonb_set(jsonb_set(jsonb_set(o.answer, '{result,link_url}', to_jsonb(substr(o.answer #>> '{result,link_url}', 2))), '{result,quote}', v_orig #> array[o.copy_digest || o.registration, 'q']),
                                                               '{spans}', v_orig #> array[o.copy_digest || o.registration, 's'])
   where o.operation = v_op and o.answer #>> '{result,basis}' is not null;
  execute v_sql into v_now, v_k, v_miss, v_free_now using v_unis, v_year;
  if v_now is distinct from v_before then raise exception 's2253 (C): the proof rows differ after the switch'; end if;
  perform security.untether_cutover_rollback_v1((select max(id) from pipeline.untether_cutovers), 's2253 rolled-back rehearsal', 'S1-Build');  -- (D)
  if exists (select 1 from pipeline.untether_read_pointers where operation = v_op and route = 'core') then raise exception 's2253 (D): a pointer still says core after the rollback'; end if;
  -- (E)
  delete from pipeline.untether_op_answers where operation = v_op;
  q := public.svc_untether_op_requests_v1(v_op, v_unis[1], 1);
  if q #>> '{requests,0,field}' is distinct from 'all' or q #>> '{requests,0,copy_file,path}' is null or q #>> '{requests,0,copy_file,content_type}' is null or q #>> '{requests,0,text}' is not null
     or q #> '{requests,0,keys,all.official_link_bases}' is null then raise exception 's2253 (E): the request is not whole: %', left((q #> '{requests,0}')::text, 600); end if;
  if security.untether_op_version_v1('term_date_join') is distinct from 1 or security.untether_op_version_v1('term_row_deadline') is distinct from 1
     or security.untether_op_reads_rows_v1('term_date_join', '{"proof":{}}') is distinct from true or security.untether_op_field_v1('term_date_join') <> 'intakes' then raise exception 's2253 (E): another family''s list line changed'; end if;
  raise exception 'CF-DBTEST-PASSED s2253: % university; halves joined = the live definition; % readings with a basis and % without stored, 5 refusals named; % pointers switched; % proof rows, % from the store, equal before, after the switch and with the old definition; % s (seconds passed:%)',
    cardinality(v_unis), v_n, v_none, jsonb_array_length(v_ptr), v_rows, v_mark, round(extract(epoch from clock_timestamp() - v_t0)), v_times;
end $t$;
