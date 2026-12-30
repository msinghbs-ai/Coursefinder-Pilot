-- Guards: CF-247 s2295 Intakes-FamiliesOfOwnCalendar (COORD-S1 release 479 section 1). Run after its own migration, then rolled back.
-- The rows are picked at run time: every row the start writer holds as TERM_FAMILY_NOT_BOUND. The three named courses are those the release keeps held.
--   (A) with the families of every university the gate holds each of them for that reason, with those of its own university none; the migration made each due and changed nothing else of it;
--   (B) over every planned row of the platform: no row would be held that was not; the rows whose family answer changes are counted by what they are today, and every held one is among them;
--   (C) the writer: a page that names another family of its own university's calendars is still held for that reason;
--   (D) the writer run on the held courses: every row is counted by what it ends as, and every start written is the one start its own calendar prints for that period and year;
--   (E) a university whose own calendars use the word that caused the hold: each of its rows gets the outcome and reason it gets with every university's families (the plan and the gate, run beside the writer), and the gate answers the same with both lists;
--   (F) the three named courses stay without a start; a second run writes nothing; no other course's intake changes.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's answer limit
do $t$
declare
  c_named constant text[] := array['107481M', '102875M', '114455K'];  -- the courses release 479 section 3 keeps held
  v_rows uuid[]; v_c uuid[]; v_named uuid[]; v_all text; v_pool text[]; v_own jsonb := '{}'; f text; r record; a jsonb; b jsonb; n int; v_say text[] := '{}'; v_cand uuid[] := '{}'; v_diff uuid[]; v_words text[];
  v_u uuid; v_id uuid; v_other text; v_plan text; v_uc uuid[]; v_was jsonb; v_t0 timestamptz := clock_timestamp(); n_same int := 0; n_gate int := 0; v_hw text[];
begin
  select array_agg(d.intake_id), array_agg(distinct d.course_id) into v_rows, v_c from pipeline.course_intake_dates d where d.outcome = 'skipped' and d.next_action = 'term_family_not_bound';
  if v_rows is null then raise exception 's2295 setup: no row is held for this reason'; end if;
  v_named := array(select distinct c.id from catalogue.courses c where c.course_code = any (c_named) and c.lifecycle_status = 'active');
  if cardinality(v_named) <> 3 then raise exception 's2295 setup: % of the three named courses are active', cardinality(v_named); end if;
  select md5(string_agg(i::text, '|' order by i.id)) into v_all from catalogue.course_intakes i where not i.course_id = any (v_c || v_named);
  select jsonb_object_agg(q.pid, q.fams) into v_own from (select z.provider_id pid, coalesce((select jsonb_agg(distinct regexp_replace(lower(s.period), '[ _-]*[0-9]+$', '')) from security.calendar_dated_periods_v2(z.provider_id) s
      where s.kind = 'start' and s.period ~ '^[a-z][a-z _-]*[0-9]+$'), '[]'::jsonb) fams from (select distinct p.provider_id from pipeline.provider_policy_proposals p where p.kind = 'intake_calendar' and p.status = 'approved') z) q;
  v_pool := array(select distinct x from jsonb_each(v_own) e cross join lateral jsonb_array_elements_text(e.value) x);

  -- (A)
  n := 0;
  for r in select d.*, c.provider_id pid from pipeline.course_intake_dates d join catalogue.courses c on c.id = d.course_id where d.intake_id = any (v_rows) loop
    if r.next_revisit_at is null or r.next_revisit_at > now() then raise exception '(A) a held row is not due: %', r.intake_id; end if;
    a := security.intake_fill_gate_v2(r.intake_id, r.periods, r.page_quote, null, false, v_pool, extract(year from now())::int + 1);
    b := security.intake_fill_gate_v2(r.intake_id, r.periods, r.page_quote, null, false, array(select jsonb_array_elements_text(v_own->(r.pid::text))), extract(year from now())::int + 1);
    if a->>'hold' = 'TERM_FAMILY_NOT_BOUND' then n := n + 1; end if;
    if b->>'hold' = 'TERM_FAMILY_NOT_BOUND' then raise exception '(A) still held with its own families: %', r.intake_id; end if;
  end loop;
  v_say := v_say || format('%s rows on %s courses held for this reason; the gate holds %s of them with every university''s families and none with their own', cardinality(v_rows), cardinality(v_c), n);
  if n = 0 then raise exception '(A) the cause is not the list of families'; end if;

  -- (B)
  foreach f in array v_pool loop
    v_cand := v_cand || array(select d.intake_id from pipeline.course_intake_dates d where cardinality(d.periods) > 0 and d.page_quote ~* ('\m' || regexp_replace(f, '[ _-]+', '[ _-]*', 'g') || 's?\M')
      and not coalesce(v_own->(d.provider_id::text), '[]'::jsonb) ? f);
  end loop;
  v_diff := '{}'; v_words := '{}';
  for r in select d.intake_id, d.provider_id, d.page_quote q, d.next_action na, array(select distinct regexp_replace(lower(btrim(p)), '[ _-]*[0-9]+$', '') from unnest(d.periods) p where btrim(p) <> '') plan
             from pipeline.course_intake_dates d where d.intake_id = any (v_cand) loop
    declare np text[] := array(select x from unnest(v_pool) x where r.q ~* ('\m' || regexp_replace(x, '[ _-]+', '[ _-]*', 'g') || 's?\M'));
            nw text[] := array(select x from unnest(np || r.plan) x where x ~ '^[a-z][a-z _-]*$' and (coalesce(v_own->(r.provider_id::text), '[]'::jsonb) ? x or x = any (r.plan)) and r.q ~* ('\m' || regexp_replace(x, '[ _-]+', '[ _-]*', 'g') || 's?\M'));
            hp boolean := cardinality(np) > 0 and cardinality(r.plan) > 0 and not r.plan <@ np; hw boolean := cardinality(nw) > 0 and cardinality(r.plan) > 0 and not r.plan <@ nw;
    begin
      if hw and not hp then raise exception '(B) a row would be held that was not: %', r.intake_id; end if;
      if hp and not hw then
        v_diff := v_diff || r.intake_id; v_words := array(select distinct x from unnest(v_words || np) x);
      end if;
    end;
  end loop;
  v_say := v_say || format('of all planned rows %s name a family of another university only; the answer changes on %s, %s of them held for this reason today (words of other universities: %s)', (select count(distinct x) from unnest(v_cand) x), cardinality(v_diff),
    (select count(*) from unnest(v_diff) x where x = any (v_rows)), v_words);
  v_say := v_say || format('what the changed rows are today: %s', (select jsonb_object_agg(z.k, z.n) from (select d.outcome || ' ' || coalesce(d.next_action, '') k, count(*) n from pipeline.course_intake_dates d where d.intake_id = any (v_diff) group by 1) z));
  if exists (select 1 from unnest(v_rows) x where not x = any (v_diff)) then raise exception '(B) a held row is not among the changed ones'; end if;

  -- (C) one held course: the stored wording of its page names another family of its own calendars
  select d.intake_id, c.id, c.provider_id, regexp_replace(lower(d.periods[1]), '[ _-]*[0-9]+$', '') plan into r from pipeline.course_intake_dates d join catalogue.courses c on c.id = d.course_id
   where d.intake_id = any (v_rows) and exists (select 1 from pipeline.coverage_course_pages g where g.course_id = c.id) and jsonb_array_length(v_own->(c.provider_id::text)) > 1 order by d.intake_id limit 1;
  if r.intake_id is null then raise exception 's2295 setup: no held course whose university has a second family'; end if;
  select x into v_other from jsonb_array_elements_text(v_own->(r.provider_id::text)) x where x <> r.plan limit 1;
  begin
    update pipeline.coverage_course_pages g set url = e.source_url, candidates = jsonb_set(coalesce(g.candidates, '{}'::jsonb), '{intake_context}', jsonb_build_array((select q.page_quote from pipeline.course_intake_dates q where q.intake_id = r.intake_id) || ', ' || v_other))
      from catalogue.course_intakes i join pipeline.evidence_artifacts e on e.id = i.evidence_id where i.id = r.intake_id and g.course_id = r.id;
    perform security.intake_dates_apply_governed_v1(array[r.id], 's2295-proof', 50);
    select to_jsonb(d) into a from pipeline.course_intake_dates d where d.intake_id = r.intake_id;
    if a->>'next_action' is distinct from 'term_family_not_bound' or a->>'outcome' <> 'skipped' or strpos(a->>'page_quote', v_other) = 0 or exists (select 1 from catalogue.course_intakes i where i.id = r.intake_id and i.start_date is not null) then
      raise exception '(C) a page that names another own family (%): % | % | %', v_other, a->>'outcome', a->>'reason', a->>'page_quote'; end if;
    v_say := v_say || format('a page that names its own university''s other family "%s" stays held', v_other);
    raise exception 's2295 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;

  -- (D)
  a := security.intake_dates_apply_governed_v1(v_c, 's2295-proof', 500);
  select jsonb_object_agg(z.k, z.n) into b from (select case when d.outcome = 'filled' then 'filled' else d.outcome || ' ' || coalesce(d.next_action, '') end k, count(*) n from pipeline.course_intake_dates d where d.intake_id = any (v_rows) group by 1) z;
  v_say := v_say || format('the writer on the %s courses: %s; courses with a dated start %s', cardinality(v_c), b, (select count(distinct i.course_id) from catalogue.course_intakes i where i.id = any (v_rows) and i.start_date is not null));
  if exists (select 1 from pipeline.course_intake_dates d where d.intake_id = any (v_rows) and d.next_action = 'term_family_not_bound') then raise exception '(D) rows are still held for this reason: % %', a, b; end if;
  for r in select i.id, i.start_date, i.intake_year, d.periods, d.outcome, d.provider_id from catalogue.course_intakes i join pipeline.course_intake_dates d on d.intake_id = i.id where i.id = any (v_rows) and i.start_date is not null loop
    n_gate := n_gate + 1;
    if (select array_agg(distinct s.on_date) from security.calendar_dated_periods_v2(r.provider_id) s where s.kind = 'start' and s.period = any (r.periods) and s.year = r.intake_year) is distinct from array[r.start_date] then raise exception '(D) not the calendar''s one start: %', to_jsonb(r); end if;
  end loop;
  if n_gate = 0 then raise exception '(D) no start was written: %', b; end if;
  v_say := v_say || format('%s starts, each the one its calendar prints; dates %s', n_gate, (select string_agg(z.d || ' x' || z.n, ', ' order by z.d) from (select i.start_date::text d, count(*) n from catalogue.course_intakes i where i.id = any (v_rows) and i.start_date is not null group by 1) z));
  select count(*) into n from catalogue.course_intakes i where i.id = any (v_rows) and i.start_date is not null;
  perform security.intake_dates_apply_governed_v1(v_c, 's2295-proof', 500);
  if (select count(*) from catalogue.course_intakes i where i.id = any (v_rows) and i.start_date is not null) <> n then raise exception '(F) a second run wrote'; end if;

  -- (E) the universities whose own calendars use the word that caused the hold (first), then others whose words stood on another university's pages
  v_hw := array(select distinct x from unnest(v_words) x where exists (select 1 from pipeline.course_intake_dates d where d.intake_id = any (v_rows) and d.page_quote ~* ('\m' || regexp_replace(x, '[ _-]+', '[ _-]*', 'g') || 's?\M') and not v_own->(d.provider_id::text) ? x));
  v_say := v_say || format('the word that caused the hold: %s', v_hw);
  for v_u in select e.key::uuid from jsonb_each(v_own) e where exists (select 1 from jsonb_array_elements_text(e.value) x where x = any (v_words)) and not exists (select 1 from pipeline.course_intake_dates d where d.intake_id = any (v_rows) and d.provider_id = e.key::uuid)
              order by exists (select 1 from jsonb_array_elements_text(e.value) x where x = any (v_hw)) desc, (select count(*) from jsonb_array_elements_text(e.value)), e.key limit 3 loop
    v_uc := array(select distinct d.course_id from pipeline.course_intake_dates d join catalogue.courses c on c.id = d.course_id and c.lifecycle_status = 'active' where d.provider_id = v_u order by 1 limit 25);
    update pipeline.course_intake_dates d set next_revisit_at = now() where d.course_id = any (v_uc) and d.outcome = 'skipped';  -- test only: rolled back
    -- what the writer did before this change: the plan, then the gate with the families of every university
    select coalesce(jsonb_object_agg(q.intake_id, case when q.outcome <> 'filled' then q.outcome || ': ' || coalesce(q.reason, '') when q.g ? 'hold' then 'skipped: held by the reader path gate: ' || (q.g->>'hold') else 'filled' end), '{}'::jsonb) into v_was
      from (select x.intake_id, x.outcome, x.reason, case when x.outcome = 'filled' then security.intake_fill_gate_v2(x.intake_id, x.periods, x.page_quote, x.deadline_quote, x.new_deadline is not null, v_pool, coalesce(x.new_year, extract(year from x.new_start)::int)) end g
              from security.intake_dates_plan_v3(v_uc, 200) x) q;
    perform security.intake_dates_apply_governed_v1(v_uc, 's2295-proof', 200);
    for r in select d.intake_id, case when d.outcome = 'filled' then 'filled' else d.outcome || ': ' || coalesce(d.reason, '') end now_, d.page_quote from pipeline.course_intake_dates d where d.course_id = any (v_uc) and v_was ? d.intake_id::text loop
      if r.now_ is distinct from v_was->>(r.intake_id::text) then raise exception '(E) another answer: % / %', v_was->(r.intake_id::text), r.now_; end if;
      select x into f from jsonb_array_elements_text(v_own->(v_u::text)) x where x = any (v_words) limit 1;
      a := security.intake_fill_gate_v2(r.intake_id, array[f || ' 1'], f || ' 1', null, false, v_pool, extract(year from now())::int + 1);
      b := security.intake_fill_gate_v2(r.intake_id, array[f || ' 1'], f || ' 1', null, false, array(select jsonb_array_elements_text(v_own->(v_u::text))), extract(year from now())::int + 1);
      if a is distinct from b then raise exception '(E) the gate answers otherwise: % / %', a, b; end if;
      n_same := n_same + 1;
    end loop;
    v_say := v_say || format('%s (its own word "%s"): %s courses, %s rows planned, each with the outcome and reason it had with every university''s families', (select left(p.canonical_name, 40) from catalogue.providers p where p.id = v_u), f, cardinality(v_uc), (select count(*) from jsonb_object_keys(v_was)));
  end loop;
  if n_same = 0 then raise exception 's2295 setup: no university uses the word as its own family'; end if;

  -- (F)
  update pipeline.course_intake_dates d set next_revisit_at = now() where d.course_id = any (v_named) and d.outcome = 'skipped';  -- test only: rolled back
  perform security.intake_dates_apply_governed_v1(v_named, 's2295-proof', 50);
  if exists (select 1 from catalogue.course_intakes i where i.course_id = any (v_named) and i.status = 'active' and i.start_date is not null) then raise exception '(F) a named course got a start: %',
    (select jsonb_agg(to_jsonb(d)) from pipeline.course_intake_dates d where d.course_id = any (v_named)); end if;
  v_say := v_say || format('the three named courses: %s', (select string_agg(distinct coalesce(d.next_action, d.outcome), ', ') from pipeline.course_intake_dates d where d.course_id = any (v_named)));
  if v_all is distinct from (select md5(string_agg(i::text, '|' order by i.id)) from catalogue.course_intakes i where not i.course_id = any (v_c || v_named)) then raise exception '(F) another course''s intake changed'; end if;
  raise exception 'CF-DBTEST-PASSED s2295: %; % rows compared at the universities with the word; % s', array_to_string(v_say, '; '), n_same, round(extract(epoch from clock_timestamp() - v_t0)::numeric, 1);
end $t$;
