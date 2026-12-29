-- Guards: CF-247 s2293 Validator-EntryWriterReceipts (COORD-S1 releases 465 section 2 and 471 section 1). Run after its own migration (and that of s2291), then rolled back.
-- The three writers are called for real on courses picked at run time; the container is not called: the signed answers are stand-ins this test makes from the stored
-- page text, as in s2255, s2269 and s2291. The wording for a country row is test data of this file; the universities are those whose stored pages print it.
--   (A) after the migration alone a batch run is refused by name; the qualification passes every case for the validator as it is now, and leaves nothing behind;
--   (B) one rank, one course page's country row and one entry clause are written by their own writers; each receipt carries the shared contract, the writer's name,
--       the university, a source and the sha256 of its copy; before the consumers' stored items are rebuilt none of them is called wrong; after it each is valid,
--       by its quote on the page and by both consumers;
--   (C) the trace of the course shows each receipt with its outcome and counts the row as written;
--   (D) what is wrong is found: a changed value, a quote that is not on the page, a changed copy, another course;
--   (E) a receipt of another writer in the university's entry table still needs that table's own proof (C74);
--   (F) a row its own route takes back does not leave its receipt invalid.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's answer limit
do $t$
declare
  c_rank constant text := '\m[A-Z]{4}(?::| of at least)\s+([0-9]{2})\M';  -- fixed: the wording the stand-in ranks are cut from, as in s2255
  c_label constant text := 'All India Senior School Certificate'; c_rx constant text := 'All India Senior School Certificate[^\n]{0,80}\(CBSE\) with an overall average of ([0-9.]+[0-9]%?)';
  v_t0 timestamptz := clock_timestamp(); v_year int := extract(year from now() at time zone 'Australia/Melbourne')::int + 1; v_build text := security.reader_build_intended_v1() ->> 'build';
  v jsonb; q pipeline.pilot_write_validator_qualifications%rowtype; r jsonb; u record; x record; v_m text[]; v_k int; v_g text; v_ans jsonb; v_ids uuid[]; v_pid uuid; v_loc jsonb; v_out jsonb; v_ev uuid; v_id uuid; v_row uuid; v_rc bigint; v_new bigint; v_n int := 0;
  v_rcpt bigint[] := '{}'; v_name text[] := '{}'; v_say text[] := '{}'; v_cron int := (select count(*) from cron.job where active); v_first text; v_stage text;
begin
  -- (A)
  v := security.pilot_write_validator_run_v1('batch', 1);
  if v->>'code' is distinct from 'NOT_QUALIFIED' then raise exception 's2293 (A): a batch ran on a validator that is not qualified: %', left(v::text, 400); end if;
  v := security.pilot_write_validator_run_v1('qualify');
  select * into q from pipeline.pilot_write_validator_qualifications z where z.id = (v->'result'->>'qualification_id')::bigint;
  if q.verdict is distinct from 'pass' or q.failed <> 0 or q.validator_md5 is distinct from security.pilot_write_validator_md5_v1() then raise exception 's2293 (A): not qualified: % of %, %', q.passed, q.cases, left((v->'result'->'failed_cases')::text, 1500); end if;
  if exists (select 1 from pipeline.pilot_write_validator_fixtures) or exists (select 1 from pipeline.pilot_write_validator_key_fixtures) then raise exception 's2293 (A): the qualification left something behind'; end if;
  v_say := v_say || format('qualified %s of %s in %s s', q.passed, q.cases, round(extract(epoch from clock_timestamp() - v_t0)));

  -- (B) a rank
  select array_agg(z.id) into v_ids from (select co.id from catalogue.courses co join pipeline.coverage_course_pages g on g.course_id = co.id and g.status = 'bound'
      join pipeline.reader_job_results j on j.evidence_id = g.evidence_id and j.route = 'page_text_v1' and j.status = 'ok' and j.output->>'text' ~ c_rank
     where co.lifecycle_status = 'active' and exists (select 1 from catalogue.provider_entry_matrix m where m.provider_id = co.provider_id and m.status = 'active' and m.course_id is null and m.matrix_kind in ('band_ladder', 'rank_band')
                                                        and m.benchmark_band ~ '^[0-9]{2}$' and m.study_level_id = co.study_level_id) group by co.id order by co.id limit 25) z;  -- fixed: a small sample to choose from
  if v_ids is null then raise exception 's2293 setup: no page prints a rank'; end if;
  perform security.reader_rule_set_v1('provider', p, 'aer', 'course_rank_patterns', '["invented wording ([0-9]{2})"]'::jsonb, 'rolled-back test s2293: invented wording'),
          security.reader_rule_set_v1('provider', p, 'aer', 'course_rank_refuse_patterns', '["(?!)"]'::jsonb, 'rolled-back test s2293: matches nothing'),
          security.reader_rule_set_v1('provider', p, 'aer', 'course_rank_audience', '"all"'::jsonb, 'rolled-back test s2293') from (select distinct c.provider_id p from catalogue.courses c where c.id = any (v_ids)) z;
  for u in select c.id cid, k.* from catalogue.courses c cross join lateral security.course_rank_copies_v1(c.provider_id, c.id, security.untether_course_entry_rank_keys_v1(c.provider_id)) k where c.id = any (v_ids) and k.printed is not null loop
    select array_agg(distinct m[1]) into v_m from regexp_matches(u.printed, c_rank, 'g') m;
    if cardinality(v_m) = 1 then
      v_k := regexp_instr(u.printed, c_rank); v_g := regexp_substr(u.printed, c_rank);
      v_ans := jsonb_build_object('spans', jsonb_build_array(jsonb_build_object('id', 'rank', 'start', v_k - 1, 'end', v_k - 1 + length(v_g), 'text', v_g)),
                 'result', jsonb_build_object('hold', null, 'rank', v_m[1], 'audience', 'all', 'places', 1, 'page_years', '[]'::jsonb, 'near_years', '[]'::jsonb, 'span', 'rank'));
    else v_ans := jsonb_build_object('spans', '[]'::jsonb, 'result', jsonb_build_object('hold', case when v_m is null then 'NO_RANK_PRINTED' else 'TWO_RANKS_PRINTED' end)); end if;
    perform public.svc_untether_op_answer_store_v1('course_entry_rank', u.evidence_id, u.ref, v_ans || jsonb_build_object('ok', true, 'op', 'course_entry_rank', 'build', v_build, 'signature', repeat('0', 64),
           'unbacked_values', '[]'::jsonb, 'evidence_sha256', u.ref ->> 'copy', 'request', jsonb_build_object('evidence_id', u.evidence_id)), 'rolled-back test s2293');
  end loop;
  for x in select p.course_id from security.admit_now_course_rank_proofs_v1(v_ids, v_year) p where p.reason = 'ROW_VERIFIED' order by p.course_id limit 4 loop  -- fixed: a few tries, one is enough
    r := security.admit_now_course_rank_v1(array[x.course_id], v_year, 'rolled-back test s2293');
    if r->>'admitted' = '1' then v_rcpt := v_rcpt || (r #>> '{rows,0,receipt_id}')::bigint; v_name := v_name || 'admit_now_course_rank_v1'::text; exit; end if;
  end loop;
  if cardinality(v_rcpt) <> 1 then raise exception 's2293 (B): no rank was written: %', left(r::text, 900); end if;

  -- (B) a course page's country row
  select g.course_id, c.provider_id, g.evidence_id into v_id, v_pid, v_ev from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id and c.lifecycle_status = 'active' join pipeline.evidence_artifacts e on e.id = g.evidence_id
    join lateral (select j.output->>'text' tx from pipeline.reader_job_results j where j.evidence_id = e.id and j.evidence_sha256 = e.content_hash and j.route = 'page_text_v1' and j.status = 'ok' order by j.recorded_at desc limit 1) j on j.tx ~ c_rx
   where c.provider_id in (select h.provider_id from pipeline.reader_rule_drafts h where h.rule_key = 'course_country_rows' union select '2c4f515c-c146-4e90-ba8a-294130aa1f40'::uuid) and g.status = 'bound'
     and security.page_audience_outcome_v1(c.provider_id, g.evidence_id) is null and (select count(*) from security.course_identity_v2(c.provider_id, g.evidence_id) i where i.course_id = c.id) = 1 order by g.course_id limit 1;
  if v_id is null then raise exception 's2293 setup: no page prints the country row'; end if;
  perform security.reader_rule_set_v1('provider', v_pid, 'aer', 'course_country_rows', '["row:IN|percentage|beside|All India Senior School Certificate (CBSE)=All India Senior School Certificate[^\\n]{0,80}\\(CBSE\\) with an overall average of ([0-9.]+%?)"]'::jsonb, 'rolled-back test s2293');
  for u in select z.* from security.untether_op_cases_v1('course_country_rows', v_pid) z where z.intake_id in (select g.course_id from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id and c.provider_id = v_pid where g.status = 'bound' and g.course_id >= v_id order by g.course_id limit 20) loop
    select array_agg(distinct btrim(m[1])) into v_m from regexp_matches(u.printed, c_rx, 'g') m;
    continue when coalesce(cardinality(v_m), 0) <> 1;
    v_k := regexp_instr(u.printed, c_rx); v_g := regexp_substr(u.printed, c_rx);
    perform public.svc_untether_op_answer_store_v1('course_country_rows', u.evidence_id, u.ref, jsonb_build_object('op', 'course_country_rows', 'ok', true, 'build', v_build, 'signature', repeat('ab', 32), 'unbacked_values', '[]'::jsonb, 'evidence_sha256', u.ref ->> 'copy',
        'request', jsonb_build_object('evidence_id', u.evidence_id), 'spans', jsonb_build_array(jsonb_build_object('id', 'r0', 'start', v_k - 1, 'end', v_k - 1 + length(v_g), 'text', v_g)),
        'result', jsonb_build_object('hold', null, 'course', u.intake_id, 'year', null, 'codes', '[]'::jsonb, 'rows', jsonb_build_array(jsonb_build_object('country', 'IN', 'scale', 'percentage', 'qualification', c_label,
                    'hold', null, 'times', 1, 'mark', v_m[1], 'value', (regexp_match(v_m[1], '[0-9.]+'))[1]::numeric, 'percent', strpos(v_m[1], '%') > 0, 'span', 'r0')))), 'rolled-back test s2293');
    r := security.admit_now_country_rows_v1(array[u.intake_id], 'rolled-back test s2293', false);
    if coalesce((r->>'admitted')::int, 0) >= 1 then v_rcpt := v_rcpt || (select (z.value->>'receipt_id')::bigint from jsonb_array_elements(r->'rows') z where z.value->>'receipt_id' is not null limit 1); v_name := v_name || 'admit_now_country_rows_v1'::text; exit; end if;
  end loop;
  if cardinality(v_rcpt) <> 2 then raise exception 's2293 (B): no country row was written: %', left(r::text, 900); end if;

  -- (B) an entry clause: a university with all three keys, its own newest values, and a course the writer itself accepts
  for x in select z.provider_id, z.rule_key, z.value from (select distinct on (d.provider_id, d.rule_key) d.* from (
               select a.provider_id, a.rule_key, a.value, a.created_at from pipeline.reader_rule_drafts a where a.field = 'aer' and a.state = 'draft' and a.provider_id is not null
               union all select a.provider_id, a.rule_key, a.value, a.created_at from pipeline.reader_rules a where a.field = 'aer' and a.state = 'active' and a.provider_id is not null) d
             where d.rule_key = 'heading_sections' or d.rule_key like 'clause\_%' order by d.provider_id, d.rule_key, d.created_at desc) z loop
    perform security.reader_rule_set_v1('provider', x.provider_id, 'aer', x.rule_key, x.value, 'rolled-back test s2293: its own newest value'); end loop;
  for u in select c.id cid, c.provider_id pid, k.* from (select co.id, co.provider_id, row_number() over (partition by co.provider_id order by co.id) n from catalogue.courses co join pipeline.coverage_course_pages g on g.course_id = co.id and g.status = 'bound'
              where co.lifecycle_status = 'active' and security.untether_entry_clause_keys_v1(co.provider_id) is not null
                and not exists (select 1 from catalogue.course_entry_requirements w where w.course_id = co.id and w.status = 'active')
                and exists (select 1 from pipeline.reader_job_results j where j.evidence_id = g.evidence_id and j.route = 'fields_v1' and j.status = 'ok' and jsonb_path_exists(j.output, '$.d74_proof.rows[*].checks ? (@.international_view == true)'))) c
              cross join lateral security.entry_clause_copies_v1(c.provider_id, c.id, security.untether_entry_clause_keys_v1(c.provider_id)) k where c.n <= 25 and k.is_bound and k.printed is not null order by c.n, c.id loop  -- fixed: a sample of each university
    exit when cardinality(v_rcpt) = 3 or clock_timestamp() - v_t0 > interval '60 seconds';
    select j.output into v_out from pipeline.reader_job_results j where j.job_id = u.job_id and j.evidence_id = u.evidence_id and j.route = 'page_text_v1' limit 1;
    v_loc := security.entry_clause_locate_v1(u.printed, v_out->'headings', v_out->'links', security.aer_heading_section_mapping_v1(security.reader_rule_v1(u.pid, 'aer', 'heading_sections', null)),
               (select jsonb_agg('fee_line=' || w) from jsonb_array_elements_text(security.reader_rule_v1(u.pid, 'aer', 'clause_fee_line_patterns', null)) w where btrim(w) <> ''), security.reader_rule_v1(u.pid, 'aer', 'clause_footnote_mark_patterns', null));
    continue when v_loc->>'reason' is distinct from 'CLAUSE_FOUND';
    r := security.course_entry_clause_submit_v1(u.cid, u.evidence_id, (v_loc->>'start')::int, (v_loc->>'length')::int, v_loc->>'clause', 'rolled-back test s2293', true);
    continue when r->>'outcome' is distinct from 'write';
    r := security.course_entry_clause_submit_v1(u.cid, u.evidence_id, (v_loc->>'start')::int, (v_loc->>'length')::int, v_loc->>'clause', 'rolled-back test s2293', false);
    if r->>'outcome' = 'written' then v_rcpt := v_rcpt || (r->>'receipt_id')::bigint; v_name := v_name || 'course_entry_clause_submit_v1'::text; end if;
  end loop;
  if cardinality(v_rcpt) <> 3 then raise exception 's2293 (B): no clause was written: %', left(r::text, 900); end if;

  -- (B) the receipts, then their judgement before and after the consumers' stored items are rebuilt
  for k in 1 .. 3 loop
    select e.id, e.detail, e.action into x from pipeline.admin_control_events e where e.id = v_rcpt[k];
    if x.detail->>'contract' is distinct from 'pilot_write_v1' or x.detail->>'by' is distinct from v_name[k] or coalesce(x.detail->>'provider_id', '') = '' or coalesce(x.detail #>> '{evidence,sha256}', '') !~ '^[0-9a-f]{64}$'
       or coalesce(x.detail->>'source_id', '') = '' or x.detail->>'write' is distinct from 'insert' then raise exception 's2293 (B): the receipt of % is not whole: %', v_name[k], x.detail - 'after'; end if;
    v := security.pilot_write_validate_v1(v_rcpt[k], 0, true); v_first := v->>'state';
    if v_first is null or v_first = 'invalid' or v->'checks'->>'machine_check' is distinct from 'quote_on_stored_page' then raise exception 's2293 (B): % before the rebuild: %', v_name[k], left(v::text, 900); end if;
    perform security.sync_store_course_v1(w.c, d.course_stable_key, d.course_id) from search.course_documents d cross join unnest(array['website', 'zoho']) w(c) where d.course_id = (x.detail->>'course_id')::uuid;
    v := security.pilot_write_validate_v1(v_rcpt[k], 0, true);
    if v->>'state' is distinct from 'valid' or v #>> '{consumer,v3,class}' is distinct from 'showing' then raise exception 's2293 (B): % after the rebuild: %', v_name[k], left(v::text, 1200); end if;
    v_say := v_say || format('%s: %s (%s), then valid, country %s', v_name[k], v_first, coalesce((select o.reason from pipeline.pilot_write_outcomes o where o.receipt_event_id = v_rcpt[k] order by o.id limit 1), '-'), v #>> '{consumer,v3,country}');
    -- (C)
    v := security.pim_field_writes_v1((x.detail->>'course_id')::uuid, 'academic_entry', 10);
    if not exists (select 1 from jsonb_array_elements(v->'receipts') z where z.value->>'receipt_id' = v_rcpt[k]::text and z.value->>'outcome' = 'valid' and (z.value->>'stands')::boolean and z.value->>'by' = v_name[k])
       or coalesce((v->>'held_rows_with_receipt')::int, 0) < 1 then raise exception 's2293 (C): the trace does not show the receipt of %: %', v_name[k], left(v::text, 900); end if;
  end loop;

  -- (D) on each of them: what is wrong is found, each change undone again
  for k in 1 .. 3 loop
    select (e.detail->>'row_id')::uuid, e.detail->>'table', (e.detail #>> '{evidence,id}')::uuid into v_row, v_g, v_ev from pipeline.admin_control_events e where e.id = v_rcpt[k];
    foreach v_stage in array array['copy', 'quote', 'course'] loop
      begin
        if v_stage = 'copy' then update pipeline.evidence_artifacts set content_hash = repeat('9', 64) where id = v_ev;
        elsif v_stage = 'quote' then  -- a receipt and a row that agree on words the page does not print
          update pipeline.reader_job_results set output = jsonb_set(output, '{text}', '"another page altogether"') where evidence_id = v_ev and route = 'page_text_v1';
        else
          insert into pipeline.admin_control_events (area, action, target, detail) select e.area, e.action, e.target, jsonb_set(e.detail, '{course_id}', to_jsonb((select c.id from catalogue.courses c where c.provider_id = (e.detail->>'provider_id')::uuid
                 and c.lifecycle_status = 'active' and c.id::text <> e.detail->>'course_id' order by c.id limit 1))) from pipeline.admin_control_events e where e.id = v_rcpt[k] returning id into v_new;
        end if;
        v := security.pilot_write_validate_v1(case when v_stage = 'course' then v_new else v_rcpt[k] end, 0, true);
        if v->>'state' is distinct from 'invalid' then raise exception 's2293 (D): % with a changed % is %: %', v_name[k], v_stage, v->>'state', left(v::text, 700); end if;
        v_n := v_n + 1;
        raise exception 's2293 undo this step' using errcode = 'P0099';
      exception when sqlstate 'P0099' then null;
      end;
    end loop;
  end loop;
  -- (E) the same row under another writer's action
  insert into pipeline.admin_control_events (area, action, target, detail) select e.area, 's2293_another_writer', e.target, e.detail - 'by' from pipeline.admin_control_events e where e.id = v_rcpt[2] returning id into v_new;
  v := security.pilot_write_validate_v1(v_new, 0, true);
  if v->>'state' = 'valid' or v->>'state' = 'recovered' then raise exception 's2293 (E): another writer''s row passes without the table''s own proof: %', left(v::text, 700); end if;
  v_say := v_say || format('another writer in the university''s table: %s %s', v->>'state', v->>'reason');
  -- (F)
  select (e.detail->>'row_id')::uuid, (e.detail #>> '{evidence,id}')::uuid into v_row, v_ev from pipeline.admin_control_events e where e.id = v_rcpt[1];
  r := security.course_entry_row_withdraw_v1(array[v_row], 'rolled-back test s2293', 's2293 test', v_ev, null);
  if r->>'withdrawn' is distinct from '1' then raise exception 's2293 (F): the reverse failed: %', r; end if;
  v := security.pilot_write_validate_v1(v_rcpt[1], 0, true);
  if v->>'state' = 'invalid' or v->>'state' = 'valid' then raise exception 's2293 (F): a row its own route took back: %', left(v::text, 700); end if;
  v_say := v_say || format('taken back: %s %s', v->>'state', v->>'reason');
  if (select count(*) from cron.job where active) <> v_cron then raise exception 's2293: the active jobs changed'; end if;
  raise exception 'CF-DBTEST-PASSED s2293: %; % of 9 faults found; % s', array_to_string(v_say, '; '), v_n, round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
