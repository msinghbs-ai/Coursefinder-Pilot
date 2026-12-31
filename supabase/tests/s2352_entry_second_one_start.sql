-- Guards: CF-247 s2352 Entry-ClauseSecondSection, one start (COORD-S1 release 614 section 5). Run after its own migration, then rolled back.
-- No university, course, heading or phrase is written here: a university whose entry texts are live is picked at run time; the heading that its pages print right behind the text is the start, the first words of the line
-- under it the start_prefix, and the line after that one ends the section. The container is not called: the signed answers are stand-ins made by security.entry_clause_locate_v1, which the container follows line for line.
--   (A) the cut on invented lines: a heading with the sentence directly below, also with empty lines between, is one start and is cut at the sentence; two such pairs, a pair and a heading alone, a pair and the sentence
--       again, a heading with other words under it and the sentence further down are more than one start; a pair before the text only stands elsewhere; a rule without a start_prefix answers as before;
--   (B) on stored pages: with the start_prefix the section is the one found without it, less its heading line;
--   (C) a live text gets its second condition through the writer, on both feeds, then nothing changes; the second row is the sentence at its place on the page.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
-- the stand-in for the container: answers what is due for the named courses; p_second: the second sections as well
create function security.s2352_answer_v1(p_provider uuid, p_courses uuid[], p_second boolean)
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
           else jsonb_build_object('spans', '[]'::jsonb, 'result', jsonb_build_object('hold', v ->> 'reason')) end, 'rolled-back test s2352');
    if not (r ->> 'stored')::boolean then raise exception 's2352 setup: a stand-in answer is not stored: %', r; end if;
    n := n + 1;
  end loop;
  return n;
end $function$;

do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_say text := ''; v_p uuid; v_all uuid[]; v_ids uuid[]; v_x uuid; v_key text; v_rule jsonb; v_start text; v_stop text; v_words text; r jsonb; d jsonb; g record; k record; v_ev bigint; v_n int; v_same int; v_first jsonb;
begin
  -- (A)
  for g in select * from (values
      ('cut', 'You must send one.', E'Entry\nA degree.\nFolio\nYou must send one.\nFees'), ('cut', 'You must send one.', E'Entry\nA degree.\nFolio\n\n  \n\r\nYou must send one.\nFees'),
      ('cut', 'You must send one.', E'Folio\nYou must send one.\nEntry\nA degree.\nFolio\nYou must send one.\nFees'), ('cut', 'You must send one.', E'Entry\nA degree.\nYou must send one.\nFees'),
      ('cut', 'Folio', E'Entry\nA degree.\nFolio\nYou may send one.\nFees'),
      ('repeated', null, E'Entry\nA degree.\nFolio\nYou must send one.\nFees\nFolio\nYou must send one.\nFees'), ('repeated', null, E'Entry\nA degree.\nFolio\nYou must send one.\nFees\nFolio\nYou may send one.\nFees'),
      ('repeated', null, E'Entry\nA degree.\nFolio\nYou must send one.\nYou must send one.\nFees'), ('repeated', null, E'Entry\nA degree.\nFolio\nRead this first.\nYou must send one.\nFees'),
      ('repeated', null, E'Entry\nA degree.\nFolio\nFolio\nYou must send one.\nFees'),
      ('open', null, E'Entry\nA degree.\nFolio\nYou must send one.'), ('elsewhere', null, E'Folio\nYou must send one.\nEntry\nA degree.'), ('absent', null, E'Entry\nA degree.\nFees')) t(want, opens, page) loop
    d := security.entry_second_block_v1(g.page, '{"section": {"start": ["Entry"]}}', '{"section": {"start": ["Folio"], "start_prefix": ["You must send"], "stop": ["Fees"]}}');
    if d ->> 'state' is distinct from g.want or (g.want = 'cut' and (left(d ->> 'text', length(g.opens)) <> g.opens or right(d ->> 'text', 4) <> 'Fees' or substr(g.page, (d ->> 'at')::int, length(d ->> 'text')) <> d ->> 'text')) then
      raise exception '(A) % and not %: %', d, g.want, g.page; end if;
  end loop;
  for g in select * from (values ('cut', E'Entry\nA degree.\nFolio\nYou must send one.\nFees'), ('repeated', E'Entry\nA degree.\nFolio\nYou must send one.\nFees\nFolio\nYou must send one.\nFees')) t(want, page) loop
    d := security.entry_second_block_v1(g.page, '{"section": {"start": ["Entry"]}}', '{"section": {"start": ["Folio"], "stop": ["Fees"]}}');
    if d ->> 'state' is distinct from g.want or (g.want = 'cut' and d ->> 'text' is distinct from E'Folio\nYou must send one.\nFees') then raise exception '(A) without a start_prefix: %', d; end if;
  end loop;
  v_say := 'fifteen cuts on invented lines';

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
  if g.p is null then raise exception 's2352 setup: no live entry text with a section of one line behind it'; end if;
  v_p := g.p; v_start := g.st; v_stop := g.sp; v_words := g.fl; v_all := g.ids;
  if exists (select 1 from pipeline.reader_rules z where z.provider_id = v_p and z.rule_key = 'clause_second_sections') then raise exception 's2352 setup: the university has the rule'; end if;

  -- (B)
  v_first := security.aer_heading_section_mapping_v1(security.reader_rule_v1(v_p, 'aer', 'heading_sections', null));
  select count(*), count(*) filter (where a.v ->> 'state' = 'cut' and b.v ->> 'state' = 'cut' and (b.v ->> 'at')::int > (a.v ->> 'at')::int and right(a.v ->> 'text', length(b.v ->> 'text')) = b.v ->> 'text' and left(b.v ->> 'text', length(v_words)) = v_words
                                       and btrim(left(a.v ->> 'text', length(a.v ->> 'text') - length(b.v ->> 'text')), E' \r\n') = v_start)
    into v_n, v_same
    from (select e.evidence_id from catalogue.course_entry_requirements e where e.course_id = any (v_all[1:25]) and e.status = 'active' and e.provenance ->> 'contract' = 's2226') e
    cross join lateral (select z.output ->> 'text' txt from pipeline.reader_job_results z where z.evidence_id = e.evidence_id and z.route = 'page_text_v1' and z.status = 'ok' order by z.recorded_at desc limit 1) t
    cross join lateral (select security.entry_second_block_v1(t.txt, v_first, jsonb_build_object('section', jsonb_build_object('start', jsonb_build_array(v_start), 'stop', jsonb_build_array(v_stop)))) v offset 0) a
    cross join lateral (select security.entry_second_block_v1(t.txt, v_first, jsonb_build_object('section', jsonb_build_object('start', jsonb_build_array(v_start), 'start_prefix', jsonb_build_array(v_words), 'stop', jsonb_build_array(v_stop)))) v offset 0) b
   where a.v ->> 'state' = 'cut';
  if v_n < 1 or v_same <> v_n then raise exception '(B) % of % stored pages: heading "%", line "%"', v_same, v_n, v_start, v_words; end if;
  v_say := v_say || format('; %s stored pages of one university cut at the line under the heading', v_n);

  -- (C)
  perform security.s2352_answer_v1(v_p, v_all[1:25], true);
  r := security.admit_now_entry_replace_v1(v_all[1:25], 'rolled-back test s2352');
  v_ids := array(select (z.value ->> 'course_id')::uuid from jsonb_array_elements(r -> 'rows') z where z.value ->> 'outcome' = 'UNCHANGED');
  if cardinality(v_ids) < 1 then raise exception 's2352 setup: no live text is unchanged: %', r -> 'counts'; end if;
  v_rule := jsonb_build_array('subject_prerequisite:start=' || v_start, 'subject_prerequisite:start_prefix=' || v_words, 'subject_prerequisite:stop=' || v_stop, 'subject_prerequisite:words=' || v_words);
  perform security.reader_rule_set_v1('provider', v_p, 'aer', 'clause_second_sections', v_rule, 'rolled-back test s2352: the heading and the line under it');
  if security.s2352_answer_v1(v_p, v_ids, true) < 1 then raise exception '(C) the reader is not asked for the second section'; end if;
  r := security.admit_now_entry_replace_v1(v_ids, 'rolled-back test s2352');
  select (z.value ->> 'course_id')::uuid into v_x from jsonb_array_elements(r -> 'rows') z where z.value ->> 'outcome' = 'WOULD_REPLACE' limit 1;
  if v_x is null then raise exception '(C) no live text gets its second condition: %; heading "%", stop "%", line "%"', r -> 'counts', v_start, v_stop, v_words; end if;
  if (r -> 'counts') ? 'SECOND_SECTION_REPEATED' then raise exception '(C) a pair is still two starts: %', r -> 'counts'; end if;
  v_say := v_say || format('; %s of %s live texts would be written again with the line', r #>> '{counts,WOULD_REPLACE}', cardinality(v_ids));
  select c.stable_key into v_key from catalogue.courses c where c.id = v_x;
  select max(id) into v_ev from pipeline.admin_control_events;
  r := security.admit_now_entry_replace_v1(array[v_x], 'rolled-back test s2352', false);
  if r #>> '{rows,0,outcome}' is distinct from 'REPLACED' then raise exception '(C) the write: %', left(r::text, 1500); end if;
  select q.* into k from catalogue.course_entry_requirements q where q.course_id = v_x and q.status = 'active' and q.provenance ->> 'contract' = 's2333';
  if k.id is null or left(k.description, length(v_words)) <> v_words or strpos(k.description, v_start || E'\n') = 1
     or not exists (select 1 from pipeline.reader_job_results z where z.evidence_id = k.evidence_id and z.route = 'page_text_v1' and substr(z.output ->> 'text', (k.provenance ->> 'start')::int, (k.provenance ->> 'length')::int) = k.description) then
    raise exception '(C) the second row is not the line at its place: "%"', k.description; end if;
  if (select count(*) from pipeline.admin_control_events e where e.id > v_ev and e.detail ->> 'course_id' = v_x::text and e.action = any (array['course_entry_clause_submit', 'course_entry_second_write'])) <> 2 then raise exception '(C) two receipts'; end if;
  for d in select z.f from (values (public.website_v3_course(v_key)), (public.zoho_v3_course(v_key))) z(f) loop
    if not security.entry_second_in_feed_v1(v_x, d #> '{item,entry}') then raise exception '(C) a feed: %', left((d #> '{item,entry}')::text, 900); end if;
  end loop;
  if security.admit_now_entry_replace_v1(array[v_x], 'rolled-back test s2352', false) #>> '{rows,0,outcome}' is distinct from 'UNCHANGED' then raise exception '(C) a second run'; end if;
  v_say := v_say || '; one written with both, two receipts, both feeds, then unchanged';
  raise exception 'CF-DBTEST-PASSED s2352: %; % s', v_say, round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
