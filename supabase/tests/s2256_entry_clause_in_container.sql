-- Guards: CF-247 s2256 EntryClause-ReadInContainer (COORD-S1 release 447 section 1). Run after its own migration, then rolled back.
-- No university, course, address, heading or phrase is written here: universities are the ones that hold an entry section rule, courses are picked at run
-- time. Two rule keys of the clause route hold no live value yet, so they take invented values that match nothing, for this rolled-back test only. The
-- container is not called: the signed answers are stand-ins, made from the database reading this change retires (security.entry_clause_locate_v1) and stored
-- through the store function. That the container's operation reads as that function does is proved in the operation's own spec and comparison.
--   (A) with no signed answer: every course that reached the reading is held NO_SIGNED_READING, and no other answer changes;
--   (B) with the answers stored: reason, place, words and detail equal the definition before this change, course by course;
--   (C) one proven course is written through the unchanged writer, with its receipt; its feeds show the clause; the course then leaves the list of readings;
--   (D) a changed rule row voids the answers; an answer whose clause is not at its place holds SIGNED_READING_NOT_ON_COPY.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_unis uuid[]; v_pool uuid[] := '{}'; v_u uuid; u record; q record; r jsonb; x jsonb; v_def text; v_loc jsonb; v_ans jsonb; v_build text := security.reader_build_intended_v1() ->> 'build';
  v_asked int := 0; v_stored int := 0; v_n int; v_diff int; v_counts text; v_id uuid; v_pid uuid; v_note text; v_done text := 'no proven course among those asked'; v_nothing constant jsonb := '["(?!)"]';
begin
  if v_build is null then raise exception 's2256 setup: no confirmed reader build'; end if;
  select array_agg(distinct rr.provider_id) into v_unis from pipeline.reader_rules rr where rr.scope = 'provider' and rr.field = 'aer' and rr.rule_key = 'heading_sections' and rr.state = 'active';
  if v_unis is null then raise exception 's2256 setup: no university holds an entry section rule'; end if;
  perform security.reader_rule_set_v1('provider', p, 'aer', k.key, v_nothing, 'rolled-back test s2256: a pattern that matches nothing')
     from unnest(v_unis) p cross join (values ('clause_footnote_mark_patterns'), ('clause_fee_line_patterns')) k(key) where security.reader_rule_v1(p, 'aer', k.key, null) is null;
  -- the definition before this change, under another name, inside this rolled-back transaction: the same text with its own three places put back
  v_def := pg_get_functiondef('security.admit_now_entry_clause_proofs_v1(uuid[])'::regprocedure);
  v_def := replace(v_def, 'security.admit_now_entry_clause_proofs_v1(', 'security.s2256_before_v1(');
  v_def := regexp_replace(v_def, 'v_keys := security\.untether_entry_clause_keys_v1.*?else ''ROW_VERIFIED'' end;',
    'v_fee := (select jsonb_agg(''fee_line='' || x) from jsonb_array_elements_text(v_fee) x where btrim(x) <> '''');
      v_loc := security.entry_clause_locate_v1(v_out->>''text'', v_out->''headings'', v_out->''links'', security.aer_heading_section_mapping_v1(security.reader_rule_v1(r.pid, ''aer'', ''heading_sections'', null)),
                                               v_fee, security.reader_rule_v1(r.pid, ''aer'', ''clause_footnote_mark_patterns'', null));
      v_reason := case when v_loc->>''reason'' = ''CLAUSE_FOUND'' then ''ROW_VERIFIED'' else v_loc->>''reason'' end;');
  if v_def like '%untether_entry_clause_keys_v1%' then raise exception 's2256 setup: the definition before is not rebuilt'; end if;
  execute v_def;

  -- the readings to ask for, university by university, until the time for this part is used
  foreach v_u in array v_unis loop
    exit when clock_timestamp() - v_t0 > interval '35 seconds';
    v_n := 0;
    for u in select z.* from security.untether_op_cases_v1('entry_clause', v_u) z order by z.intake_id limit 15 loop  -- fixed: a sample of each
      v_asked := v_asked + 1; v_pool := v_pool || u.intake_id;
    end loop;
  end loop;
  if v_asked = 0 then raise exception 's2256 setup: no reading to ask for'; end if;
  -- (A)
  select count(*) filter (where b.reason in ('ROW_VERIFIED', 'NO_SIGNED_READING') or b.detail is not null and b.reason <> 'IDENTITY_NOT_THIS_COURSE'), count(*) filter (where a.reason = 'NO_SIGNED_READING') into v_n, v_diff
    from security.admit_now_entry_clause_proofs_v1(v_pool) a join security.s2256_before_v1(v_pool) b using (course_id);
  if v_n = 0 or v_n <> v_diff then raise exception 's2256 (A): % courses reached the reading, % are held NO_SIGNED_READING', v_n, v_diff; end if;
  if exists (select 1 from security.admit_now_entry_clause_proofs_v1(v_pool) a join security.s2256_before_v1(v_pool) b using (course_id) where a.reason <> 'NO_SIGNED_READING' and a.reason is distinct from b.reason) then
    raise exception 's2256 (A): another answer changed'; end if;
  -- the stand-in answers
  for v_u in select distinct c.provider_id from catalogue.courses c where c.id = any (v_pool) loop
    for u in select z.* from security.untether_op_cases_v1('entry_clause', v_u) z where z.intake_id = any (v_pool) loop
      v_loc := security.entry_clause_locate_v1(u.printed, (select jsonb_agg(jsonb_build_object('text', h)) from jsonb_array_elements(u.input -> 'headings') h), (select jsonb_agg(jsonb_build_object('text', h)) from jsonb_array_elements(u.input -> 'links') h),
                 security.aer_heading_section_mapping_v1(u.keys -> 'aer.heading_sections'), (select jsonb_agg('fee_line=' || h) from jsonb_array_elements_text(u.keys -> 'aer.clause_fee_line_patterns') h), u.keys -> 'aer.clause_footnote_mark_patterns');
      v_ans := case when v_loc ->> 'reason' = 'CLAUSE_FOUND' then
          jsonb_build_object('spans', jsonb_build_array(jsonb_build_object('id', 'clause', 'start', (v_loc ->> 'start')::int - 1, 'end', (v_loc ->> 'start')::int - 1 + (v_loc ->> 'length')::int, 'text', v_loc -> 'clause')),
                             'result', (v_loc - 'reason' - 'start' - 'length' - 'clause') || jsonb_build_object('hold', null, 'span', 'clause'))
        else jsonb_build_object('spans', '[]'::jsonb, 'result', jsonb_build_object('hold', v_loc -> 'reason', 'detail', v_loc - 'reason')) end;
      r := public.svc_untether_op_answer_store_v1('entry_clause', u.evidence_id, u.ref, v_ans || jsonb_build_object('ok', true, 'op', 'entry_clause', 'build', v_build, 'signature', repeat('0', 64), 'unbacked_values', '[]'::jsonb,
             'evidence_sha256', u.ref ->> 'copy', 'request', jsonb_build_object('evidence_id', u.evidence_id)), 'rolled-back test s2256');
      if (r ->> 'stored')::boolean then v_stored := v_stored + 1; elsif r ->> 'reason' is distinct from 'ALREADY_STORED' then raise exception 's2256 setup: a stand-in answer is not stored: %', r; end if;
    end loop;
  end loop;
  -- (B)
  select count(*) into v_diff from security.admit_now_entry_clause_proofs_v1(v_pool) a full join security.s2256_before_v1(v_pool) b using (course_id)
   where (a.reason, a.start_at, a.clause_length, a.clause, a.evidence_id, a.job_id) is distinct from (b.reason, b.start_at, b.clause_length, b.clause, b.evidence_id, b.job_id)
      or a.detail - 'start' - 'length' is distinct from b.detail - 'start' - 'length';
  if v_diff <> 0 then raise exception 's2256 (B): % courses read another way than before', v_diff; end if;
  select string_agg(s.reason || ' ' || s.n, ', ' order by s.n desc, s.reason) into v_counts from (select y.reason, count(*) n from security.admit_now_entry_clause_proofs_v1(v_pool) y group by 1) s;
  -- (C)
  for q in select y.* from security.admit_now_entry_clause_proofs_v1(v_pool) y where y.reason = 'ROW_VERIFIED' order by y.course_id limit 6 loop
    r := security.admit_now_entry_clause_v1(array[q.course_id], 'rolled-back test s2256'); x := r #> '{rows,0}';
    continue when x->>'outcome' is distinct from 'ADMITTED';  -- held by the writer for its own reason, as before
    v_id := q.course_id;
    if not exists (select 1 from catalogue.course_entry_requirements e where e.id = (x->>'row_id')::uuid and e.status = 'active' and e.description = q.clause)
       or not exists (select 1 from pipeline.admin_control_events e where e.area = 'entry' and e.action = 'course_entry_clause_submit' and e.target = x->>'row_id') then raise exception 's2256 (C): no row with its receipt: %', x; end if;
    v_note := security.entry_course_payload_v1(v_id, null)->>'requirements_note';
    if v_note is null or strpos(v_note, q.clause) = 0 then raise exception 's2256 (C): the feeds do not show the clause of %', v_id; end if;
    if exists (select 1 from security.untether_op_cases_v1('entry_clause', q.provider_id) z where z.intake_id = v_id) then raise exception 's2256 (C): a filled course is still asked for'; end if;
    v_done := 'one course written through the unchanged writer'; exit;
  end loop;
  -- (D)
  select y.* into q from security.admit_now_entry_clause_proofs_v1(v_pool) y where y.reason = 'ROW_VERIFIED' order by y.course_id limit 1;
  if q.course_id is null then raise exception 's2256 setup: no proven course left for (D): %', v_counts; end if;
  perform security.reader_rule_set_v1('provider', q.provider_id, 'aer', 'clause_fee_line_patterns', '["(?!)1"]'::jsonb, 'rolled-back test s2256: another value that matches nothing');
  if (select y.reason from security.admit_now_entry_clause_proofs_v1(array[q.course_id]) y) is distinct from 'NO_SIGNED_READING' then raise exception 's2256 (D): an answer under other rule rows still counts'; end if;
  select z.* into u from security.untether_op_cases_v1('entry_clause', q.provider_id) z where z.intake_id = q.course_id;
  v_ans := jsonb_build_object('ok', true, 'op', 'entry_clause', 'build', v_build, 'signature', repeat('0', 64), 'unbacked_values', '[]'::jsonb, 'evidence_sha256', u.ref ->> 'copy', 'request', jsonb_build_object('evidence_id', u.evidence_id),
             'spans', jsonb_build_array(jsonb_build_object('id', 'clause', 'start', q.start_at, 'end', q.start_at + q.clause_length, 'text', q.clause)), 'result', '{"hold": null, "span": "clause", "lines": 1}'::jsonb);
  r := public.svc_untether_op_answer_store_v1('entry_clause', u.evidence_id, u.ref, v_ans, 'rolled-back test s2256');
  if r ->> 'stored' is distinct from 'true' then raise exception 's2256 (D): the moved answer is not stored: %', r; end if;
  if (select y.reason from security.admit_now_entry_clause_proofs_v1(array[q.course_id]) y) is distinct from 'SIGNED_READING_NOT_ON_COPY' then raise exception 's2256 (D): a clause that is not at its place is not held'; end if;
  raise exception 'CF-DBTEST-PASSED s2256: % universities, % readings asked, all held without an answer; % stand-in answers stored; % answers equal to the definition before: % | %; changed rule rows and a moved clause held; % s',
    cardinality(v_unis), v_asked, v_stored, cardinality(v_pool), v_counts, v_done, round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
