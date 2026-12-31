-- Guards: CF-247 s2255 Entry-CourseOwnAtar (COORD-S1 releases 365 section 6 and 443 section 1). Run after its own migration, then rolled back.
-- No university, course, address, code or phrase is written here: universities and courses are picked at run time. The rule keys hold no live value yet, so
-- the universities whose own table is keyed by a plain rank take invented values for this rolled-back test only. The container is not called: the signed
-- answers are stand-ins this test makes itself, from an invented wording (four capital letters followed by a colon or "of at least" and two digits), and
-- stores through the store function. What the container reads is proved in the operation's own spec, and on the new reader build after deployment.
--   (A) the two resolvers answer as the definitions before this change do: every course with a live band and a sample of the universities named above, for
--       the countries of their tables;
--   (B) with no rule value every course is held by that name; with rules and no signed answer, by NO_SIGNED_READING; the writer writes nothing;
--   (C) proven courses: one row each, its quote cut from the stored page text at its own place, its receipt, the band in the course's answer, and the
--       university's own row for that band in both resolvers where no earlier step answers; the course's entry note and scores stay as they were;
--   (D) again, a lock, a past year asked, a changed rule row, a signed hold, a page of another year, a quote that is not on the copy, a rank that the table
--       does not hold: held by name, nothing written;
--       a domestic view of the page, a page that says the course is closed to international students, and a feed that does not carry the course: nothing is
--       kept, neither the row nor its receipt;
--   (E) the entry clause writer does not take the row for the course's entry requirements;
--   (F) the reverse gives the answer before the write back; the same proof is then refused (RANK_WITHDRAWN_BEFORE) and the rank comes back only by the restore
--       route; an audience of domestic applicants only cannot be set.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_unis uuid[]; v_pool uuid[]; v_ids uuid[]; v_done uuid[] := '{}'; r jsonb; x jsonb; q catalogue.course_entry_requirements%rowtype; c record; u record;
  v_n int; v_cmp int := 0; v_counts text; v_id uuid; v_cc text; v_before jsonb := '{}'; v_note jsonb := '{}'; v_after jsonb; v_step3 int := 0; v_year int; v_row uuid; v_def text; f text; v_old jsonb; v_new jsonb; v_kinds text; v_ev uuid;
  v_build text := security.reader_build_intended_v1() ->> 'build'; v_asked int := 0; v_stored int := 0; v_m text[]; v_g text; v_k int; v_pid uuid; v_step int; v_want text; v_ans jsonb; v_spare uuid; v_held int; v_seen int := 0; v_ord int := 0;
begin
  -- a year inside the accepted range that the most stored pages of these universities can be asked for: the coming one
  v_year := extract(year from now() at time zone 'Australia/Melbourne')::int + 1;
  select array_agg(distinct m.provider_id) into v_unis from catalogue.provider_entry_matrix m
   where m.status = 'active' and m.course_id is null and m.matrix_kind in ('band_ladder', 'rank_band') and m.benchmark_band ~ '^[0-9]{2}$'
     and exists (select 1 from catalogue.courses c2 join pipeline.coverage_course_pages g on g.course_id = c2.id and g.status = 'bound' where c2.provider_id = m.provider_id and c2.lifecycle_status = 'active');
  if v_unis is null then raise exception 's2255 setup: no university has its own table keyed by a plain rank'; end if;

  -- (A) the definitions before this change, under other names, inside this rolled-back transaction
  foreach f in array array['entry_resolve_v1', 'entry_resolve_v3'] loop
    v_def := pg_get_functiondef(('security.' || f || '(uuid,text)')::regprocedure);
    v_def := replace(v_def, 'm.matrix_kind in (''band_ladder'', ''rank_band'') and', 'm.matrix_kind = ''band_ladder'' and');
    v_def := replace(replace(v_def, 'security.entry_resolve_v1(', 'security.s2255_before_v1('), 'security.entry_resolve_v3(', 'security.s2255_before_v3(');
    execute v_def;
  end loop;
  for c in
    select z.id, k.cc, z.live from (
        select distinct e.course_id id, co.provider_id, true live from catalogue.course_entry_requirements e join catalogue.courses co on co.id = e.course_id
         where e.status = 'active' and e.benchmark_band is not null
        union
        select y.id, y.provider_id, false from (select co.id, co.provider_id, row_number() over (partition by co.provider_id order by co.id) n from catalogue.courses co
                                          where co.provider_id = any (v_unis) and co.lifecycle_status = 'active') y where y.n <= 12) z  -- fixed: a small sample of each
      cross join lateral (select m.country_code cc from catalogue.provider_entry_matrix m where m.provider_id = z.provider_id and m.status = 'active' and m.country_code is not null
                           group by 1 order by (bool_or(m.matrix_kind = 'rank_band')) desc, 1 limit 3) k order by z.live desc, z.id, k.cc loop
    v_old := security.s2255_before_v3(c.id, c.cc); v_new := security.entry_resolve_v3(c.id, c.cc); v_cmp := v_cmp + 1;
    if v_old is distinct from v_new or security.s2255_before_v1(c.id, c.cc) is distinct from security.entry_resolve_v1(c.id, c.cc) then
      raise exception 's2255 (A): course % answers another way for %: % / %', c.id, c.cc, v_old->>'rule', v_new->>'rule'; end if;
    if c.live then v_seen := v_seen + 1; elsif clock_timestamp() - v_t0 > interval '15 seconds' then exit; end if;  -- every course that holds a band today, then the sample
  end loop;
  select count(distinct e.course_id) into v_held from catalogue.course_entry_requirements e where e.status = 'active' and e.benchmark_band is not null;

  -- (B)
  select array_agg(id order by n, id) into v_pool from (
    select co.id, row_number() over (partition by co.provider_id order by co.id) n from catalogue.courses co
     where co.provider_id = any (v_unis) and co.lifecycle_status = 'active'
       and exists (select 1 from pipeline.coverage_course_pages g where g.course_id = co.id and g.status = 'bound')
       and exists (select 1 from catalogue.provider_entry_matrix m where m.provider_id = co.provider_id and m.status = 'active' and m.course_id is null and m.matrix_kind in ('band_ladder', 'rank_band')
                      and m.benchmark_band ~ '^[0-9]{2}$' and m.study_level_id = co.study_level_id)) y where n <= 20;  -- fixed: a sample to choose from
  r := security.admit_now_course_rank_v1(v_pool[1:20], v_year, 'rolled-back test s2255');
  if (r->'counts') is distinct from jsonb_build_object('RANK_RULES_NOT_SET', least(20, cardinality(v_pool))) or r->>'admitted' <> '0' then raise exception 's2255 (B): with no rule value %', r->'counts'; end if;

  perform security.reader_rule_set_v1('provider', p, 'aer', 'course_rank_patterns', '["invented wording ([0-9]{2})"]'::jsonb, 'rolled-back test s2255: invented wording'),
          security.reader_rule_set_v1('provider', p, 'aer', 'course_rank_refuse_patterns', '["(?!)"]'::jsonb, 'rolled-back test s2255: matches nothing'),
          security.reader_rule_set_v1('provider', p, 'aer', 'course_rank_audience', '"all"'::jsonb, 'rolled-back test s2255')
     from unnest(v_unis) p;
  r := security.admit_now_course_rank_v1(v_pool[1:20], v_year, 'rolled-back test s2255');
  if coalesce((r->'counts'->>'NO_SIGNED_READING')::int, 0) = 0 or r->>'admitted' <> '0' or (r->'counts') ? 'RANK_RULES_NOT_SET' then raise exception 's2255 (B): with no signed answer %', r->'counts'; end if;
  if v_build is null then raise exception 's2255 setup: no confirmed reader build'; end if;
  -- the stand-in answers, one for each reading the list of requests names among the sampled courses
  for u in select z.* from unnest(v_unis) p cross join lateral security.untether_op_cases_v1('course_entry_rank', p) z where z.intake_id = any (v_pool) loop
    v_asked := v_asked + 1; v_ans := null;
    select array_agg(distinct m[1]) into v_m from regexp_matches(u.printed, '\m[A-Z]{4}(?::| of at least)\s+([0-9]{2})\M', 'g') m;
    if cardinality(v_m) = 1 then
      v_k := regexp_instr(u.printed, '\m[A-Z]{4}(?::| of at least)\s+([0-9]{2})\M'); v_g := regexp_substr(u.printed, '\m[A-Z]{4}(?::| of at least)\s+([0-9]{2})\M');
      v_ans := jsonb_build_object('spans', jsonb_build_array(jsonb_build_object('id', 'rank', 'start', v_k - 1, 'end', v_k - 1 + length(v_g), 'text', v_g)),
                 'result', jsonb_build_object('hold', null, 'rank', v_m[1], 'audience', 'all', 'places', 1, 'page_years', '[]'::jsonb, 'near_years', '[]'::jsonb, 'span', 'rank'));
    else v_ans := jsonb_build_object('spans', '[]'::jsonb, 'result', jsonb_build_object('hold', case when v_m is null then 'NO_RANK_PRINTED' else 'TWO_RANKS_PRINTED' end)); end if;
    r := public.svc_untether_op_answer_store_v1('course_entry_rank', u.evidence_id, u.ref, v_ans || jsonb_build_object('ok', true, 'op', 'course_entry_rank', 'build', v_build, 'signature', repeat('0', 64),
           'unbacked_values', '[]'::jsonb, 'evidence_sha256', u.ref ->> 'copy', 'request', jsonb_build_object('evidence_id', u.evidence_id)), 'rolled-back test s2255');
    if (r ->> 'stored')::boolean then v_stored := v_stored + 1; elsif r ->> 'reason' is distinct from 'ALREADY_STORED' then raise exception 's2255 setup: a stand-in answer is not stored: %', r; end if;
  end loop;
  if v_stored = 0 then raise exception 's2255 setup: no reading to answer'; end if;
  -- (C)
  select string_agg(s.reason || ' ' || s.n, ', ' order by s.n desc, s.reason) into v_counts
    from (select y.reason, count(*) n from security.admit_now_course_rank_proofs_v1(v_pool, v_year) y group by 1) s;
  select array_agg(y.course_id order by y.k, y.course_id) into v_ids from (select p.course_id, row_number() over (partition by p.provider_id order by p.course_id) k
     from security.admit_now_course_rank_proofs_v1(v_pool, v_year) p where p.reason = 'ROW_VERIFIED') y where y.k <= 2;  -- fixed: at most two a university, so that both feeds are read for every country inside one answer's time
  if coalesce(cardinality(v_ids), 0) < 2 then raise exception 's2255 setup: fewer than two proven courses to test with: %', v_counts; end if;
  v_spare := v_ids[1]; v_ids := v_ids[2:];  -- one proven course is left unwritten for the holds of (D)
  for c in select p.* from security.admit_now_course_rank_proofs_v1(v_ids, v_year) p loop
    select min(m.country_code) into v_cc from catalogue.provider_entry_matrix m join catalogue.courses co on co.id = c.course_id
     where m.provider_id = c.provider_id and m.status = 'active' and m.course_id is null and m.matrix_kind in ('band_ladder', 'rank_band') and m.benchmark_band = c.band and m.study_level_id = co.study_level_id;
    v_before := v_before || jsonb_build_object(c.course_id::text, jsonb_build_object('cc', v_cc, 'v1', security.entry_resolve_v1(c.course_id, v_cc), 'v3', security.entry_resolve_v3(c.course_id, v_cc)));
    v_note := v_note || jsonb_build_object(c.course_id::text, security.entry_course_payload_v1(c.course_id, null) - 'benchmark_band');
  end loop;
  r := security.admit_now_course_rank_v1(v_ids, v_year, 'rolled-back test s2255');
  for x in select * from jsonb_array_elements(r->'rows') loop
    continue when x->>'outcome' in ('NOT_WRITTEN', 'NOT_REACHED');  -- the write fence holds this course for another owner
    if x->>'outcome' is distinct from 'ADMITTED' then raise exception 's2255 (C): %', x; end if;
    v_id := (x->>'course_id')::uuid; v_done := v_done || v_id; v_cc := v_before->(v_id::text)->>'cc';
    select * into q from catalogue.course_entry_requirements e where e.id = (x->>'row_id')::uuid;
    if q.status is distinct from 'active' or q.kind <> 'other' or q.benchmark_band is distinct from x->>'band' or q.min_entry_score is not null or q.min_grade is not null
       or not exists (select 1 from pipeline.reader_job_results j where j.job_id = (x->>'reading')::uuid and j.evidence_id = q.evidence_id
                         and substr(j.output->>'text', (q.provenance->>'start')::int, (q.provenance->>'length')::int) = q.quote and strpos(q.quote, x->>'printed_rank') > 0)
       or not exists (select 1 from pipeline.admin_control_events e where e.id = (x->>'receipt_id')::bigint and e.target = x->>'row_id' and e.detail->>'contract' = 'pilot_write_v1' and e.detail->>'by' = 'admit_now_course_rank_v1') then
      raise exception 's2255 (C): the row, its quote or its receipt is not as written: %', x; end if;
    if security.entry_course_payload_v1(v_id, null)->>'benchmark_band' is distinct from q.benchmark_band
       or security.entry_course_payload_v1(v_id, null) - 'benchmark_band' is distinct from v_note->(v_id::text) then raise exception 's2255 (C): the course''s entry note or scores changed, or the band does not show: %', v_id; end if;
    foreach f in array array['v1', 'v3'] loop
      v_new := case f when 'v1' then security.entry_resolve_v1(v_id, v_cc) else security.entry_resolve_v3(v_id, v_cc) end;
      if v_before->(v_id::text)->f->>'rule' in ('course_country_row') or (f = 'v1' and v_before->(v_id::text)->f->>'step' = '1')
         or (f = 'v3' and v_before->(v_id::text)->'v1'->>'step' = '1') then
        if v_new is distinct from v_before->(v_id::text)->f then raise exception 's2255 (C): an earlier step''s answer changed for %', v_id; end if;
      elsif v_new->>'rule' is distinct from 'band_ladder' or v_new->>'band' is distinct from q.benchmark_band or exists (
              select 1 from jsonb_array_elements(v_new->'rows') w where not coalesce((w->>'context')::boolean, false) and w->>'band' is distinct from q.benchmark_band) then
        raise exception 's2255 (C): % does not answer from the university''s own row at that rank: %', f, v_new;
      elsif f = 'v3' then v_step3 := v_step3 + 1;
      end if;
    end loop;
  end loop;
  if exists (select 1 from jsonb_array_elements(r->'rows') w where w->>'outcome' = 'ADMITTED' and (coalesce(w->'answers', '{}'::jsonb) = '{}'::jsonb or not exists (select 1 from jsonb_each_text(w->'answers') a where a.value = 'band_ladder'))) then
    raise exception 's2255 (C): a written course has no country whose feeds answer from the table: %', r->'rows'; end if;
  if v_step3 = 0 then raise exception 's2255 (C): no course was answered from its table: %', r->'counts'; end if;
  select string_agg(distinct m.matrix_kind, '+' order by m.matrix_kind) into v_kinds from catalogue.provider_entry_matrix m join catalogue.courses co on co.id = any (v_done) and co.provider_id = m.provider_id
   where m.status = 'active' and m.course_id is null and m.matrix_kind in ('band_ladder', 'rank_band') and m.benchmark_band ~ '^[0-9]{2}$';

  -- (D)
  r := security.admit_now_course_rank_v1(v_done, v_year, 'rolled-back test s2255 again');
  if (r->'counts') is distinct from jsonb_build_object('BAND_ALREADY_LIVE', cardinality(v_done)) then raise exception 's2255 (D): again %', r->'counts'; end if;
  -- (E)
  if exists (select 1 from security.admit_now_entry_clause_proofs_v1(v_done) y where y.reason = 'ENTRY_ALREADY_LIVE' and not exists (
               select 1 from catalogue.course_entry_requirements e where e.course_id = y.course_id and e.status = 'active' and e.provenance->>'contract' is distinct from 's2255'
                  and security.entry_audience_meets_v1(e.audience, 'international'))) then raise exception 's2255 (E): the clause writer takes the rank row for the course''s entry requirements'; end if;
  -- (F)
  v_id := v_done[1]; v_cc := v_before->(v_id::text)->>'cc';
  select e.id, e.evidence_id into v_row, v_ev from catalogue.course_entry_requirements e where e.course_id = v_id and e.status = 'active' and e.provenance->>'contract' = 's2255';
  r := security.course_entry_row_withdraw_v1(array[v_row], 'rolled-back test s2255', 's2255 test', v_ev, null);
  if r->>'withdrawn' is distinct from '1' or security.entry_resolve_v1(v_id, v_cc) is distinct from v_before->(v_id::text)->'v1' or security.entry_resolve_v3(v_id, v_cc) is distinct from v_before->(v_id::text)->'v3' then
    raise exception 's2255 (F): the reverse does not give the answer before back: %', r; end if;
  if (select y.reason from security.admit_now_course_rank_proofs_v1(array[v_id], v_year) y) is distinct from 'RANK_WITHDRAWN_BEFORE' then raise exception 's2255 (F): a withdrawn rank is proved again from the same copy'; end if;
  r := security.course_entry_row_restore_v1(array[(r #>> '{rows,0,receipt_id}')::bigint], 'rolled-back test s2255', 's2255 test');
  if r->>'restored' is distinct from '1' or (select y.reason from security.admit_now_course_rank_proofs_v1(array[v_id], v_year) y) is distinct from 'BAND_ALREADY_LIVE' then raise exception 's2255 (F): the restore route does not bring the rank back: %', r; end if;
  begin
    perform security.reader_rule_set_v1('provider', (select co.provider_id from catalogue.courses co where co.id = v_id), 'aer', 'course_rank_audience', '"domestic"'::jsonb, 'rolled-back test s2255');
    raise exception 's2255 (F): a rank for domestic applicants only can be configured';
  exception when sqlstate '22023' then null;
  end;
  -- (D) the holds, on the proven course left unwritten
  v_id := v_spare;
  select co.provider_id into v_pid from catalogue.courses co where co.id = v_id;
  -- a feed that does not carry the course: the write is undone. The course is taken out of the feeds' documents inside its own undone step
  select count(*) into v_n from pipeline.admin_control_events e where e.area = 'entry' and e.action = 'course_rank_admit' and e.detail->>'course_id' = v_id::text;
  begin
    delete from search.course_documents d where d.course_id = v_id;
    r := security.admit_now_course_rank_v1(array[v_id], v_year, 'rolled-back test s2255');
    v_held := v_held + (case when exists (select 1 from catalogue.course_entry_requirements e where e.course_id = v_id and e.provenance->>'contract' = 's2255')
                          or (select count(*) from pipeline.admin_control_events e where e.area = 'entry' and e.action = 'course_rank_admit' and e.detail->>'course_id' = v_id::text) <> v_n then 1000 else 0 end);
    raise exception 's2255 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null;
  end;
  if (r->'counts') is distinct from '{"FEED_NO_ANSWER": 1}'::jsonb or r->>'admitted' <> '0' or v_held >= 1000 then raise exception 's2255 (D): a feed without an answer keeps the write: % (%)', r, v_held; end if;
  -- the page's audience
  perform security.reader_rule_set_v1('provider', v_pid, 'all', 'domestic_view_patterns', '["."]'::jsonb, 'rolled-back test s2255: every address');
  if (select y.reason from security.admit_now_course_rank_proofs_v1(array[v_id], v_year) y) is distinct from 'DOMESTIC_VIEW_SELECTED' then raise exception 's2255 (D): a domestic view is not held'; end if;
  perform security.reader_rule_set_v1('provider', v_pid, 'all', 'domestic_view_patterns', '["(?!)"]'::jsonb, 'rolled-back test s2255: no address');
  perform security.reader_rule_set_v1('provider', v_pid, 'all', 'audience_patterns', '["not_offered=[a-z]"]'::jsonb, 'rolled-back test s2255: every page');
  if (select y.reason from security.admit_now_course_rank_proofs_v1(array[v_id], v_year) y) is distinct from 'AUDIENCE_NOT_OFFERED' then raise exception 's2255 (D): a page closed to international students is not held'; end if;
  perform security.reader_rule_set_v1('provider', v_pid, 'all', 'audience_patterns', '["not_offered=(?!)"]'::jsonb, 'rolled-back test s2255: no page');
  if (select y.reason from security.admit_now_course_rank_proofs_v1(array[v_id], v_year) y) is distinct from 'ROW_VERIFIED' then raise exception 's2255 (D): the course is not open again'; end if;
  -- each step changes a rule row, so the reading before no longer counts; then a stand-in answer for the new rows
  for v_step, v_want in select * from (values (1, 'RANK_REFUSED_WORDING'), (2, 'PAGE_OF_ANOTHER_YEAR'), (3, 'RANK_OF_ANOTHER_YEAR'), (4, 'SIGNED_READING_NOT_ON_COPY')) x(o, w) order by o loop
    perform security.reader_rule_set_v1('provider', v_pid, 'aer', 'course_rank_refuse_patterns', jsonb_build_array('(?!)' || v_step), 'rolled-back test s2255: matches nothing');
    if (select y.reason from security.admit_now_course_rank_proofs_v1(array[v_id], v_year) y) is distinct from 'NO_SIGNED_READING' then raise exception 's2255 (D): a reading under other rule rows still counts'; end if;
    select z.* into u from security.untether_op_cases_v1('course_entry_rank', v_pid) z where z.intake_id = v_id;
    select a.answer into v_ans from pipeline.untether_op_answers a where a.operation = 'course_entry_rank' and a.copy_digest = u.ref ->> 'copy' and a.registration = u.ref ->> 'registration' and a.answer #>> '{result,hold}' is null limit 1;
    v_ans := case v_step when 1 then v_ans || jsonb_build_object('spans', '[]'::jsonb, 'result', jsonb_build_object('hold', v_want))
                         when 2 then jsonb_set(v_ans, '{result,page_years}', jsonb_build_array(v_year - 1))
                         when 3 then jsonb_set(v_ans, '{result,near_years}', jsonb_build_array(v_year - 1))
                         else jsonb_set(v_ans, '{spans,0,start}', to_jsonb((v_ans #>> '{spans,0,start}')::int - 1)) end;
    r := public.svc_untether_op_answer_store_v1('course_entry_rank', u.evidence_id, u.ref, v_ans, 'rolled-back test s2255');
    if r ->> 'stored' is distinct from 'true' then raise exception 's2255 (D): step % is not stored: %', v_step, r; end if;
    if (select y.reason from security.admit_now_course_rank_proofs_v1(array[v_id], v_year) y) is distinct from v_want then raise exception 's2255 (D): step % is not held as %', v_step, v_want; end if;
  end loop;
  perform security.reader_rule_set_v1('provider', v_pid, 'aer', 'course_rank_refuse_patterns', '["(?!)"]'::jsonb, 'rolled-back test s2255: the first value again');
  select y.band into v_g from security.admit_now_course_rank_proofs_v1(array[v_id], v_year) y;
  update catalogue.provider_entry_matrix m set status = 'inactive' where m.provider_id = v_pid and m.status = 'active' and m.course_id is null and m.matrix_kind in ('band_ladder', 'rank_band')
     and m.benchmark_band = v_g;
  if (select y.reason from security.admit_now_course_rank_proofs_v1(array[v_id], v_year) y) is distinct from 'RANK_NOT_ON_OWN_TABLE' then raise exception 's2255 (D): a rank its table does not hold is not held'; end if;
  insert into pipeline.manual_locks (entity, entity_id, field, mode) values ('course', v_id, 'entry_requirements', 'value');
  if (select y.reason from security.admit_now_course_rank_proofs_v1(array[v_id], v_year) y) is distinct from 'MANUAL_LOCK' then raise exception 's2255 (D): a manual lock does not hold'; end if;
  begin
    r := security.admit_now_course_rank_v1(array[v_id], v_year - 2, 'rolled-back test s2255');
    raise exception 's2255 (D): a past year is accepted';
  exception when sqlstate '22023' then null;
  end;
  raise exception 'CF-DBTEST-PASSED s2255: % answers equal to the definitions before, the % courses that hold a band today first; % universities with a rank table; % courses in the sample, % readings asked, % stand-in answers stored: % | % written (tables %), % answered from the university''s own row; no rule, no signed answer, again, changed rule rows, a signed hold, another year, a quote off the copy, a rank off the table, a domestic view, a closed page, a feed with no answer (write undone), a lock, a past year, the clause writer, the reverse, a withdrawn rank refused and restored as written; % s',
    v_cmp, v_held, cardinality(v_unis), cardinality(v_pool), v_asked, v_stored, v_counts, cardinality(v_done), v_kinds, v_step3, round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
