-- Guards: CF-247 s2254 EntryClause-FirstFillByAudience (COORD-S1 release 440 section 3). Run after its own migration, then rolled back.
-- No university, course, address, code, heading or phrase is written here: courses are picked at run time. Two rule keys of the clause writer hold no
-- live value yet, so the universities with an entry section rule take an invented pattern that matches nothing for this rolled-back test only (as in
-- s2226 (D0b)); the domestic, international and all-audience rows are invented too.
--   (A) every course whose live entry rows are all for another audience: none answers ENTRY_ALREADY_LIVE any more; each is counted by the check that holds
--       it now, and its rows are read back unchanged at the end;
--   (B) a course with a live international or all-audience row still answers ENTRY_ALREADY_LIVE;
--   (C) proven courses with an invented domestic row that carries the very same words: the preview says write, the writer writes one international row
--       with its receipt, both feeds show the new words and never the domestic ones, and the domestic row is untouched, byte for byte;
--   (D) again: ENTRY_ALREADY_LIVE, nothing written; an all-audience row beside the domestic one: ENTRY_ALREADY_LIVE, and the submit route sends it to a
--       person (OTHER_LIVE_ENTRY_ROWS), with the count of rows for another audience;
--   (E) a manual lock and a pending Layer 4 item still hold a domestic-only course;
--   (F) the reverse takes the international row out and leaves the domestic row live.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_dom uuid[]; v_before text; v_counts text; v_n int; v_ids uuid[]; v_all uuid[] := '{}'; v_id uuid; p record; q catalogue.course_entry_requirements%rowtype; r jsonb; x jsonb; v_rows jsonb := '{}'; v_admitted int := 0;
  v_note text; v_words text := 'S2254 invented domestic words'; v_t0 timestamptz := clock_timestamp(); v_l4 int := 0; v_ev uuid; v_seen jsonb := '[]';
begin
  -- (A)
  select array_agg(course_id order by course_id) into v_dom from (
    select e.course_id from catalogue.course_entry_requirements e join catalogue.courses c on c.id = e.course_id and c.lifecycle_status = 'active'
     where e.status = 'active' group by e.course_id having not bool_or(security.entry_audience_meets_v1(e.audience, 'international'))) y;
  if coalesce(cardinality(v_dom), 0) = 0 then raise exception 's2254 setup: no course has live rows for another audience only'; end if;
  select md5(string_agg(to_jsonb(e)::text, '|' order by e.id)) into v_before from catalogue.course_entry_requirements e where e.course_id = any (v_dom);
  for v_n in 0 .. (cardinality(v_dom) - 1) / 25 loop  -- fixed: 25 courses a step, until the time for this part is used
    exit when clock_timestamp() - v_t0 > interval '30 seconds';
    v_seen := v_seen || coalesce((select jsonb_agg(y.reason) from security.admit_now_entry_clause_proofs_v1(v_dom[v_n * 25 + 1 : v_n * 25 + 25]) y), '[]');
  end loop;
  select string_agg(s.reason || ' ' || s.n, ', ' order by s.n desc, s.reason) into v_counts from (select y.v reason, count(*) n from jsonb_array_elements_text(v_seen) y(v) group by 1) s;
  if v_seen ? 'ENTRY_ALREADY_LIVE' then raise exception 's2254 (A): a course with no live row for this audience still answers ENTRY_ALREADY_LIVE: %', v_counts; end if;
  -- (B)
  select array_agg(course_id) into v_ids from (
    (select e.course_id from catalogue.course_entry_requirements e join catalogue.courses c on c.id = e.course_id and c.lifecycle_status = 'active'
      where e.status = 'active' and e.audience = 'international' order by e.course_id limit 10)
    union (select e.course_id from catalogue.course_entry_requirements e join catalogue.courses c on c.id = e.course_id and c.lifecycle_status = 'active'
      where e.status = 'active' and e.audience = 'all' order by e.course_id limit 10)) y;  -- fixed: a small sample of each
  select count(*) into v_n from security.admit_now_entry_clause_proofs_v1(v_ids) y where y.reason is distinct from 'ENTRY_ALREADY_LIVE';
  if v_n <> 0 then raise exception 's2254 (B): % courses with a live row for this audience, or for all, are open', v_n; end if;

  -- the invented rule values of this test (see the header)
  perform security.reader_rule_set_v1('provider', u.provider_id, 'aer', k.key, '["(?!)"]'::jsonb, 'rolled-back test s2254: a pattern that matches nothing')
     from (select distinct rr.provider_id from pipeline.reader_rules rr where rr.scope = 'provider' and rr.field = 'aer' and rr.rule_key = 'heading_sections'
            and rr.state = 'active' and rr.retired_at is null) u cross join (values ('clause_footnote_mark_patterns'), ('clause_fee_line_patterns')) k(key)
    where security.reader_rule_v1(u.provider_id, 'aer', k.key, null) is null;
  -- (C) proven courses with no live row, at most two at a university and six in all; one invented domestic row each, with the page's very words on the first
  with cand as (
    select c.id, row_number() over (partition by c.provider_id order by c.id) k from catalogue.courses c
     where c.lifecycle_status = 'active'
       and exists (select 1 from pipeline.reader_rules rr where rr.scope = 'provider' and rr.provider_id = c.provider_id and rr.field = 'aer' and rr.rule_key = 'heading_sections' and rr.state = 'active' and rr.retired_at is null)
       and not exists (select 1 from catalogue.course_entry_requirements e where e.course_id = c.id and e.status = 'active')
       and exists (select 1 from pipeline.coverage_course_pages g where g.course_id = c.id and g.status = 'bound')),
  proven as (select y.course_id, row_number() over (partition by y.provider_id order by y.course_id) k
               from security.admit_now_entry_clause_proofs_v1((select array_agg(id) from cand where k <= 10)) y where y.reason = 'ROW_VERIFIED')  -- fixed: a sample to choose from
  select array_agg(course_id) into v_ids from (select course_id from proven where k <= 2 order by k, course_id limit 6) z;
  if coalesce(cardinality(v_ids), 0) < 2 then raise exception 's2254 setup: fewer than two proven courses to test with'; end if;
  for p in select * from security.admit_now_entry_clause_proofs_v1(v_ids) loop
    insert into catalogue.course_entry_requirements (course_id, kind, audience, description, quote, evidence_id, as_at, status, provenance)
    values (p.course_id, 'prior_qualification', 'domestic', case when p.course_id = v_ids[1] then p.clause else v_words end, v_words, p.evidence_id, current_date, 'active', '{"contract":"s2254-test"}') returning * into q;
    continue when q.id is null;  -- the write fence holds this course for another owner
    v_all := v_all || p.course_id; v_rows := v_rows || jsonb_build_object(p.course_id::text, to_jsonb(q));
    r := security.course_entry_clause_submit_v1(p.course_id, p.evidence_id, p.start_at, p.clause_length, p.clause, 'rolled-back test s2254', true);
    if r->>'other_live_rows' is distinct from '0' or r->>'other_audience_rows' is distinct from '1' or r->>'why' = 'OTHER_LIVE_ENTRY_ROWS' or r->>'outcome' = 'already' then
      raise exception 's2254 (C): the preview beside a domestic row says %', r; end if;
  end loop;
  r := security.admit_now_entry_clause_v1(v_all, 'rolled-back test s2254');
  for x in select * from jsonb_array_elements(r->'rows') loop
    if x->>'outcome' like 'LAYER4_%' and x->>'outcome' <> 'LAYER4_OTHER_LIVE_ENTRY_ROWS' then v_l4 := v_l4 + 1; continue; end if;  -- its own reason, as before this change
    if x->>'outcome' is distinct from 'ADMITTED' then raise exception 's2254 (C): %', x; end if;
    v_admitted := v_admitted + 1; v_id := (x->>'course_id')::uuid; v_ev := (x->>'evidence_id')::uuid;
    if (select count(*) from catalogue.course_entry_requirements e where e.course_id = v_id and e.status = 'active' and e.audience = 'international') <> 1
       or not exists (select 1 from pipeline.admin_control_events e where e.area = 'entry' and e.action = 'course_entry_clause_submit' and e.target = x->>'row_id') then
      raise exception 's2254 (C): not one international row with its receipt: %', x; end if;
    if x->>'consumer_v2' not in ('matched', 'lag', 'not_in_feed') or x->>'consumer_v3' not in ('matched', 'lag', 'not_in_feed') then raise exception 's2254 (C): feeds %', x; end if;
    v_note := security.entry_course_payload_v1(v_id, null)->>'requirements_note';
    if v_note is null or strpos(v_note, v_words) > 0 or v_note is distinct from (select e.description from catalogue.course_entry_requirements e where e.id = (x->>'row_id')::uuid) then
      raise exception 's2254 (C): the feeds'' entry text is not the new row alone for %', v_id; end if;
  end loop;
  if v_admitted = 0 then raise exception 's2254 (C): nothing admitted beside a domestic row: %', r->'counts'; end if;
  if exists (select 1 from jsonb_each(v_rows) k where k.value is distinct from (select to_jsonb(e) from catalogue.course_entry_requirements e where e.id = (k.value->>'id')::uuid)) then
    raise exception 's2254 (C): a domestic row changed'; end if;
  -- (D)
  r := security.admit_now_entry_clause_v1(array[v_id], 'rolled-back test s2254 again');
  if coalesce((r->'counts'->>'ENTRY_ALREADY_LIVE')::int, 0) <> 1 then raise exception 's2254 (D): again %', r->'counts'; end if;
  -- (F) the reverse, then the all-audience row and the holds on the same course
  r := security.course_entry_row_withdraw_v1(array(select e.id from catalogue.course_entry_requirements e where e.course_id = v_id and e.status = 'active' and e.audience = 'international'), 'rolled-back test s2254', 's2254 test', v_ev, null);
  if r->>'withdrawn' is distinct from '1' or not exists (select 1 from catalogue.course_entry_requirements e where e.id = (v_rows->(v_id::text)->>'id')::uuid and e.status = 'active') then
    raise exception 's2254 (F): %', r; end if;
  select * into p from security.admit_now_entry_clause_proofs_v1(array[v_id]);
  if p.reason is distinct from 'ROW_VERIFIED' then raise exception 's2254 (F): after the reverse the course answers %', p.reason; end if;
  insert into catalogue.course_entry_requirements (course_id, kind, audience, description, quote, evidence_id, as_at, status, provenance)
  values (v_id, 'general_note', 'all', 'S2254 invented words for all', 'S2254 invented words for all', v_ev, current_date, 'active', '{"contract":"s2254-test"}') returning * into q;
  if (select y.reason from security.admit_now_entry_clause_proofs_v1(array[v_id]) y) is distinct from 'ENTRY_ALREADY_LIVE' then raise exception 's2254 (D): a live row for all does not hold'; end if;
  r := security.course_entry_clause_submit_v1(v_id, p.evidence_id, p.start_at, p.clause_length, p.clause, 'rolled-back test s2254', true);
  if r->>'why' is distinct from 'OTHER_LIVE_ENTRY_ROWS' or r->>'other_live_rows' is distinct from '1' or r->>'other_audience_rows' is distinct from '1' then raise exception 's2254 (D): beside a row for all %', r; end if;
  update catalogue.course_entry_requirements set status = 'inactive' where id = q.id;
  -- (E)
  insert into pipeline.layer4_review_items (entity_type, entity_id, field_code, evidence_id, before_value, proposed_value, status, escalation_reason, change_control_ref)
  values ('course', v_id, 'course_entry_clause', v_ev, '{}', '{}', 'pending', 'rolled-back test s2254', 'CF-CHG-20260915-247');
  if (select y.reason from security.admit_now_entry_clause_proofs_v1(array[v_id]) y) is distinct from 'LAYER4_PENDING' then raise exception 's2254 (E): a pending item does not hold'; end if;
  insert into pipeline.manual_locks (entity, entity_id, field, mode) values ('course', v_id, 'entry_requirements', 'value');
  if (select y.reason from security.admit_now_entry_clause_proofs_v1(array[v_id]) y) is distinct from 'MANUAL_LOCK' then raise exception 's2254 (E): a manual lock does not hold'; end if;
  if (select md5(string_agg(to_jsonb(e)::text, '|' order by e.id)) from catalogue.course_entry_requirements e where e.course_id = any (v_dom)) is distinct from v_before then
    raise exception 's2254 (A): a live domestic-only course''s rows changed'; end if;
  raise exception 'CF-DBTEST-PASSED s2254: % courses live for another audience only, % of them asked, 0 ENTRY_ALREADY_LIVE, now held by: % | beside an invented domestic row: % asked, % admitted, % to a person for another reason; again, a row for all, a pending item, a lock and the reverse as written; % s',
    cardinality(v_dom), jsonb_array_length(v_seen), v_counts, cardinality(v_all), v_admitted, v_l4, round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
