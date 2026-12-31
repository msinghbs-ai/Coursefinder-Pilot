-- Guards: CF-247 s2333 Entry-ClauseSecondSection (COORD-S1 releases 554 and 555, section 4). Run after s2321, s2331 and its own migration, then rolled back.
-- No university, course, heading or phrase is written here: a university whose entry texts are live is picked at run time, and the section that its pages print right behind the text is taken as the second
-- section, its first words as the words that make it a condition. The container is not called: the signed answers are stand-ins made by security.entry_clause_locate_v1, which the container follows line for line.
--   (A) without the rule the reader is asked exactly what it was asked before, and a proved text has no second row;
--   (B) with it a live text whose page has a second condition is not "unchanged": it waits for the reading, then both go in together, each with a receipt; both feeds show both; again: unchanged;
--   (C) a course without a text gets both rows in one step; the page's own words that nothing is asked: the text alone;
--   (D) neither goes in: a rule that cannot be read, a section that is not closed, stands elsewhere or twice behind the text, a line that says both, words that are not there, a second row that cannot be written, a feed that does not show it, and the
--       Layer 4 way;
--   (E) the time of the reader's queue of the whole university.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
-- the stand-in for the container: answers what is due for the named courses; p_second: the second sections as well
create function security.s2333_answer_v1(p_provider uuid, p_courses uuid[], p_second boolean)
 RETURNS integer LANGUAGE plpgsql SET search_path TO ''
AS $function$
declare y record; v jsonb; r jsonb; n integer := 0; v_first jsonb := security.reader_rule_v1(p_provider, 'aer', 'heading_sections', null); v_code text := coalesce(security.reader_build_image_code_v1(), security.reader_build_intended_v1() ->> 'build');
begin
  for y in select q.value q from jsonb_array_elements(public.svc_untether_op_requests_v2('entry_clause', p_provider, 100, p_courses) -> 'requests') q loop
    continue when not p_second and y.q #> '{keys,aer.heading_sections}' is distinct from v_first;
    v := security.entry_clause_locate_v1(y.q ->> 'text', (select jsonb_agg(jsonb_build_object('text', h)) from jsonb_array_elements_text(y.q #> '{input,headings}') h), (select jsonb_agg(jsonb_build_object('text', h)) from jsonb_array_elements_text(y.q #> '{input,links}') h),
           security.aer_heading_section_mapping_v1(y.q #> '{keys,aer.heading_sections}'), (select jsonb_agg('fee_line=' || w) from jsonb_array_elements_text(y.q #> '{keys,aer.clause_fee_line_patterns}') w where btrim(w) <> ''), y.q #> '{keys,aer.clause_footnote_mark_patterns}');
    r := public.svc_untether_op_answer_store_v1('entry_clause', (y.q ->> 'evidence_id')::uuid, y.q -> 'ref', jsonb_build_object('ok', true, 'op', 'entry_clause', 'build', v_code, 'signature', repeat('0', 64), 'unbacked_values', '[]'::jsonb, 'evidence_sha256', y.q #>> '{ref,copy}',
           'request', jsonb_build_object('evidence_id', y.q ->> 'evidence_id')) || case when v ->> 'reason' = 'CLAUSE_FOUND' then jsonb_build_object('spans', jsonb_build_array(jsonb_build_object('id', 'clause', 'start', (v ->> 'start')::int - 1,
             'end', (v ->> 'start')::int - 1 + (v ->> 'length')::int, 'text', v ->> 'clause')), 'result', jsonb_build_object('hold', null, 'span', 'clause', 'lines', v -> 'lines', 'closed_by', v -> 'closed_by', 'start_line', v -> 'start_line', 'starts', v -> 'starts'))
           else jsonb_build_object('spans', '[]'::jsonb, 'result', jsonb_build_object('hold', v ->> 'reason')) end, 'rolled-back test s2333');
    if not (r ->> 'stored')::boolean then raise exception 's2333 setup: a stand-in answer is not stored: %', r; end if;
    n := n + 1;
  end loop;
  return n;
end $function$;

do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_c timestamptz; v_say text := ''; v_p uuid; v_all uuid[]; v_ids uuid[]; v_x uuid; v_key text; v_rule jsonb; v_start text; v_stop text; v_words text; v_none text; r jsonb; d jsonb; g record; k record; v_ev bigint; v_n int; v_def text; v_rows uuid[]; v_text jsonb; v_why text; v_copy uuid;
begin
  -- a university and a section: the first heading behind the live entry text, the line under it, and the line after that one, which ends the section here; the three that most live texts share
  with q as materialized (
    select c.provider_id p, c.id, substr(t.txt, strpos(t.txt, e.description) + length(e.description) + 1, 4000) tail, t.hs from catalogue.course_entry_requirements e join catalogue.courses c on c.id = e.course_id and c.lifecycle_status = 'active'
      cross join lateral (select r.output ->> 'text' txt, array(select lower(btrim(h ->> 'text')) from jsonb_array_elements(r.output -> 'headings') h) hs from pipeline.reader_job_results r
                           where r.evidence_id = e.evidence_id and r.route = 'page_text_v1' and r.status = 'ok' and r.output ->> 'text' is not null order by r.recorded_at desc limit 1) t
     where e.status = 'active' and e.provenance ->> 'contract' = 's2226' and strpos(t.txt, e.description) > 0),
  l as materialized (select q.p, q.id, z.o, z.y, z.y <> '' and lower(btrim(z.y)) = any (q.hs) head from q cross join lateral string_to_table(q.tail, E'\n') with ordinality z(y, o)),
  n as materialized (select l.p, l.id, l.o, l.y, l.head, lead(l.y) over x fl, lead(l.head) over x fh, lead(l.y, 2) over x sp from l window x as (partition by l.id order by l.o)),
  w as (select distinct on (n.id) n.p, n.id, btrim(n.y) st, btrim(n.fl) fl, btrim(n.sp) sp, n.fh from n where n.head order by n.id, n.o),
  u as (select w.p, w.st, w.sp, left(w.fl, 24) fl, count(*) c, array_agg(w.id order by w.id) ids from w where not w.fh and length(w.fl) between 24 and 400 and w.sp <> '' and w.st <> w.sp and w.fl <> w.sp and w.fl !~ '[$*^†‡§¶¹²³]' group by 1, 2, 3, 4)
  select u.* into g from u join lateral (select security.untether_entry_clause_keys_v1(u.p) ks) kk on kk.ks is not null
   where not exists (select 1 from jsonb_array_elements_text(kk.ks -> 'aer.heading_sections') h where lower(h) = lower('start=' || u.st)) order by u.c desc, u.p limit 1;
  if g.p is null then raise exception 's2333 setup: no live entry text with a section of one line behind it'; end if;
  v_p := g.p; v_start := g.st; v_stop := g.sp; v_words := g.fl; v_all := g.ids;

  -- (A)
  if exists (select 1 from pipeline.reader_rules z where z.provider_id = v_p and z.rule_key = 'clause_second_sections') then raise exception 's2333 setup: the university has the rule'; end if;
  v_c := clock_timestamp();
  select count(*), count(*) filter (where q.keys is distinct from security.untether_entry_clause_keys_v1(v_p) or q.printed is distinct from b.printed or q.ref is distinct from b.ref) into v_n, v_ev
    from security.untether_entry_clause_requests_v1(v_p) q left join lateral (select z.printed, z.ref from security.entry_clause_copies_v1(v_p, q.intake_id, q.keys) z where z.evidence_id = q.evidence_id) b on true;
  if v_ev <> 0 or v_n <> (select count(*) from (select distinct q.evidence_id, q.intake_id from security.untether_entry_clause_requests_v1(v_p) q) z) then raise exception '(A) the reader is asked something else: % of %', v_ev, v_n; end if;
  perform security.s2333_answer_v1(v_p, v_all[1:40], true);
  r := security.admit_now_entry_replace_v1(v_all[1:40], 'rolled-back test s2333');
  v_ids := array(select (z.value ->> 'course_id')::uuid from jsonb_array_elements(r -> 'rows') z where z.value ->> 'outcome' = 'UNCHANGED' order by array_position(v_all, (z.value ->> 'course_id')::uuid));
  if cardinality(v_ids) < 1 then raise exception 's2333 setup: no live text is unchanged: %', r -> 'counts'; end if;
  v_say := format('%s texts of one university print one line under a second heading; without the rule %s questions as before', cardinality(v_all), v_n);

  -- (B) the first of them whose second section the container can read
  v_rule := jsonb_build_array('subject_prerequisite:start=' || v_start, 'subject_prerequisite:stop=' || v_stop, 'subject_prerequisite:words=' || v_words);
  perform security.reader_rule_set_v1('provider', v_p, 'aer', 'clause_second_sections', v_rule, 'rolled-back test s2333: the section behind the entry text');
  perform security.s2333_answer_v1(v_p, v_ids, false);
  r := security.admit_now_entry_replace_v1(v_ids, 'rolled-back test s2333');
  if (r #>> '{counts,NO_SIGNED_READING}')::int is distinct from cardinality(v_ids) then raise exception '(B) not read yet: %', r -> 'counts'; end if;
  if security.s2333_answer_v1(v_p, v_ids, true) < cardinality(v_ids) then raise exception '(B) the reader is not asked for the second section'; end if;
  r := security.admit_now_entry_replace_v1(v_ids, 'rolled-back test s2333');
  select (z.value ->> 'course_id')::uuid into v_x from jsonb_array_elements(r -> 'rows') z where z.value ->> 'outcome' = 'WOULD_REPLACE' order by array_position(v_ids, (z.value ->> 'course_id')::uuid) limit 1;
  if v_x is null then raise exception '(B) no live text gets its second condition: %; heading "%", stop "%", words "%"', r -> 'counts', v_start, v_stop, v_words; end if;
  v_say := v_say || format('; with it %s of %s would be written again with both', r #>> '{counts,WOULD_REPLACE}', cardinality(v_ids));
  select c.stable_key into v_key from catalogue.courses c where c.id = v_x;
  select max(id) into v_ev from pipeline.admin_control_events;
  r := security.admit_now_entry_replace_v1(array[v_x], 'rolled-back test s2333', false);
  if r #>> '{rows,0,outcome}' is distinct from 'REPLACED' then raise exception '(B) the write: %', left(r::text, 1500); end if;
  if (select array_agg(q.kind || ' ' || (q.provenance ->> 'contract') order by q.kind) from catalogue.course_entry_requirements q where q.course_id = v_x and q.status = 'active' and q.provenance ->> 'contract' is distinct from 's2255') is distinct from array['prior_qualification s2226', 'subject_prerequisite s2333']
     or (select count(*) from pipeline.admin_control_events e where e.id > v_ev and e.detail ->> 'course_id' = v_x::text and e.action = any (array['course_entry_clause_submit', 'course_entry_second_write'])) <> 2 then raise exception '(B) two rows, two receipts'; end if;
  select q.* into k from catalogue.course_entry_requirements q where q.course_id = v_x and q.status = 'active' and q.provenance ->> 'contract' = 's2333';
  if not exists (select 1 from pipeline.reader_job_results z where z.evidence_id = k.evidence_id and z.route = 'page_text_v1' and substr(z.output ->> 'text', (k.provenance ->> 'start')::int, (k.provenance ->> 'length')::int) = k.description) or left(k.description, length(v_words)) <> v_words then
    raise exception '(B) the second row is not the page''s own words at their place: "%"', k.description; end if;
  foreach d in array array[public.website_v2_course(v_key), public.website_v3_course(v_key), public.zoho_v3_course(v_key)] loop
    if not security.entry_second_in_feed_v1(v_x, d #> '{item,entry}') or position(k.description in coalesce(d #>> '{item,entry,requirements_note}', '')) > 0 then raise exception '(B) a feed: %', left((d #> '{item,entry}')::text, 900); end if;
  end loop;
  if security.admit_now_entry_replace_v1(array[v_x], 'rolled-back test s2333', false) #>> '{rows,0,outcome}' is distinct from 'UNCHANGED' then raise exception '(B) a second run'; end if;
  v_say := v_say || '; one written with both, two receipts, three feeds, then unchanged';

  -- (C) the course without a text
  select array_agg(q.id), (array_agg(q.evidence_id))[1] into v_rows, v_copy from catalogue.course_entry_requirements q where q.course_id = v_x and q.status = 'active' and q.provenance ->> 'contract' = any (array['s2226', 's2333']);
  if security.course_entry_row_withdraw_v1(v_rows, 'rolled-back test s2333', 's2333 test', v_copy, null) ->> 'withdrawn' is distinct from '2' then raise exception 's2333 setup: both rows out'; end if;
  begin
    r := security.admit_now_entry_clause_v1(array[v_x], 'rolled-back test s2333');
    if r ->> 'admitted' is distinct from '1' or jsonb_array_length(r #> '{rows,0,second_rows}') is distinct from 1 or r #>> '{rows,0,consumer_v3}' not in ('matched', 'lag', 'not_in_feed') then raise exception '(C) both in one step: %', left(r::text, 1500); end if;
    raise exception 's2333 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  begin
    perform security.reader_rule_set_v1('provider', v_p, 'aer', 'clause_second_sections', jsonb_build_array('subject_prerequisite:start=' || v_start, 'subject_prerequisite:stop=' || v_stop, 'subject_prerequisite:words=qqqq', 'subject_prerequisite:none=' || v_words), 'rolled-back test s2333: the same words as "nothing is asked"');
    perform security.s2333_answer_v1(v_p, array[v_x], true);
    r := security.admit_now_entry_clause_v1(array[v_x], 'rolled-back test s2333');
    if r ->> 'admitted' is distinct from '1' or r #> '{rows,0,second_rows}' is distinct from '[]'::jsonb then raise exception '(C) nothing is asked: %', left(r::text, 1500); end if;
    raise exception 's2333 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  v_say := v_say || '; without a text both in one step; "nothing is asked": the text alone';

  -- (D) the cut itself, on invented lines: one heading behind the text; the same heading twice behind it; once before and once behind
  for g in select * from (values ('cut', E'Entry\nA degree.\nFolio\nYou may send one.\nFees'), ('repeated', E'Entry\nA degree.\nFolio\nYou may send one.\nFees\nFolio\nYou must send one.\nFees'), ('cut', E'Folio\nEntry\nA degree.\nFolio\nYou must send one.\nFees'),
                                 ('open', E'Entry\nA degree.\nFolio\nYou must send one.'), ('elsewhere', E'Folio\nEntry\nA degree.'), ('absent', E'Entry\nA degree.')) t(want, page) loop
    v_why := security.entry_second_block_v1(g.page, '{"section": {"start": ["Entry"]}}', '{"section": {"start": ["Folio"], "stop": ["Fees"]}}') ->> 'state';
    if v_why is distinct from g.want then raise exception '(D) the cut: % and not %', v_why, g.want; end if;
  end loop;
  select to_jsonb(p) into v_text from security.admit_now_entry_clause_proofs_v1(array[v_x]) p;
  if v_text ->> 'reason' is distinct from 'ROW_VERIFIED' then raise exception '(D) before: %', v_text ->> 'reason'; end if;
  select max(id) into v_ev from pipeline.admin_control_events;
  for g in select * from (values ('SECOND_SECTION_RULE_INVALID', v_rule || '["subject_prerequisite:colour=blue"]'::jsonb), ('SECOND_SECTION_RULE_INVALID', '["general_note:start=a", "general_note:stop=b", "general_note:words=c"]'::jsonb),
                                 ('SECOND_SECTION_NOT_CLOSED', jsonb_build_array('portfolio_interview:start=' || v_start, 'portfolio_interview:stop=no such line s2333', 'portfolio_interview:words=' || v_words)),
                                 ('SECOND_SECTION_REPEATED', v_rule || jsonb_build_array('subject_prerequisite:start=' || v_stop)),
                                 ('SECOND_SECTION_SAYS_BOTH', v_rule || jsonb_build_array('subject_prerequisite:none=' || btrim(left(v_words, 12)))),
                                 ('SECOND_NO_ENTRY_CLAUSE', jsonb_build_array('subject_prerequisite:start=' || v_start, 'subject_prerequisite:stop=' || v_stop, 'subject_prerequisite:words=no such words s2333')),
                                 ('SECOND_SECTION_ELSEWHERE', jsonb_build_array('subject_prerequisite:start=' || (select btrim(y) from string_to_table((select z.printed from security.entry_clause_copies_v1(v_p, v_x, null) z where z.evidence_id = v_copy), E'\n') with ordinality t(y, o) where btrim(y) <> '' order by o limit 1), 'subject_prerequisite:stop=' || v_stop, 'subject_prerequisite:words=' || v_words))) t(want, rule) loop
    begin
      perform security.reader_rule_set_v1('provider', v_p, 'aer', 'clause_second_sections', g.rule, 'rolled-back test s2333: ' || g.want);
      perform security.s2333_answer_v1(v_p, array[v_x], true);
      r := security.admit_now_entry_clause_v1(array[v_x], 'rolled-back test s2333');
      d := security.course_entry_clause_submit_v1(v_x, v_copy, (v_text ->> 'start_at')::int, (v_text ->> 'clause_length')::int, v_text ->> 'clause', 'rolled-back test s2333', false);
      v_why := (r #>> '{rows,0,outcome}') || ' and ' || coalesce(d ->> 'held', d::text);
      select count(*) into v_n from catalogue.course_entry_requirements q where q.course_id = v_x and q.status = 'active' and q.provenance ->> 'contract' = any (array['s2226', 's2333']);
      raise exception 's2333 undo this step' using errcode = 'P0099';
    exception when sqlstate 'P0099' then null; end;
    if v_why is distinct from g.want || ' and ' || g.want or v_n <> 0 then raise exception '(D) %: %, % rows', g.want, v_why, v_n; end if;
  end loop;
  -- a second row that cannot be written, then a feed that does not show it
  v_def := pg_get_functiondef('security.course_entry_second_write_v1(uuid,uuid,uuid,jsonb,text,text)'::regprocedure);
  execute replace(v_def, 'if v_row is null then', 'if true then');
  r := security.admit_now_entry_clause_v1(array[v_x], 'rolled-back test s2333');
  execute v_def;
  if r #>> '{rows,0,outcome}' is distinct from 'WRITE_REFUSED' or r #>> '{rows,0,detail}' not like 'aentry:SECOND_ROW_NOT_WRITTEN%' then raise exception '(D) a second row that is not written: %', left(r::text, 900); end if;
  v_def := pg_get_functiondef('security.entry_second_in_feed_v1(uuid,jsonb)'::regprocedure);
  execute replace(v_def, 'select not exists', 'select false and not exists');
  begin
    r := security.admit_now_entry_clause_v1(array[v_x], 'rolled-back test s2333'); v_why := r #>> '{rows,0,outcome}';
  exception when others then get stacked diagnostics v_why = message_text; end;
  execute v_def;
  if v_why not like 'aentry:CONSUMER_MISMATCH%' then raise exception '(D) a feed without the second row: %', v_why; end if;
  if exists (select 1 from catalogue.course_entry_requirements q where q.course_id = v_x and q.status = 'active' and q.provenance ->> 'contract' = any (array['s2226', 's2333']))
     or exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.detail ->> 'course_id' = v_x::text and e.action = any (array['course_entry_clause_submit', 'course_entry_second_write'])) then raise exception '(D) something was kept'; end if;
  -- the Layer 4 way
  begin
    insert into catalogue.course_entry_requirements (course_id, kind, audience, description, quote, source_url, evidence_id, as_at, status, provenance)
    select q.course_id, 'general_note', 'international', 'another live row, test s2333', 'another live row, test s2333', q.source_url, q.evidence_id, q.as_at, 'active', '{"route": "test"}'::jsonb from catalogue.course_entry_requirements q where q.id = v_rows[1];
    select count(*) into v_n from pipeline.layer4_review_items;
    d := security.course_entry_clause_submit_v1(v_x, v_copy, (v_text ->> 'start_at')::int, (v_text ->> 'clause_length')::int, v_text ->> 'clause', 'rolled-back test s2333', false);
    if d ->> 'held' is distinct from 'SECOND_SECTION_OTHER_LIVE_ENTRY_ROWS' or v_n <> (select count(*) from pipeline.layer4_review_items) then raise exception '(D) the Layer 4 way: %', d; end if;
    raise exception 's2333 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  v_say := v_say || '; ten ways that keep both out';

  -- (E)
  v_c := clock_timestamp();
  select count(*), count(*) filter (where q.keys is distinct from security.untether_entry_clause_keys_v1(v_p)) into v_n, v_ev from security.untether_entry_clause_requests_v1(v_p) q;
  v_say := v_say || format('; the reader''s queue of the university: %s questions, %s of them second sections, in %s ms', v_n, v_ev, round(extract(epoch from clock_timestamp() - v_c) * 1000));
  raise exception 'CF-DBTEST-PASSED s2333: %; heading "%", % s', v_say, v_start, round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
