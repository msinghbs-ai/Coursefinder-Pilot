-- Guards: CF-247 s2214 Layer4-DelegatedDecision first-use gaps (COORD-S1 release 301 §1 to §3). Rolled back.
-- Release 301 §3's cases, on scholarships read live on 27 Dec 2026 (each with its own stored copy, held and on the university's own site):
--   (A) scope none on 646d7e6a, an award with links of both bases (page_named_course and sweep_level_field_scope): no link is left; the receipt
--       counts the page-named links removed; the affected active courses are published in the same step, and a course's search document no longer
--       lists the award; reversed, every mapping is back (same ids), the courses are published again and the document lists the award again;
--   (B) scope none on 22ccd6a7 (decided none at 15:56 with its page-named links left, the gap release 301 §1 names): the page-named links go now;
--       reversed, they and the earlier decision row are back as they were;
--   (C) scope filter on db7492d6 naming one page-named course: that link stays, every other page-named link and every sweep link goes; reversed,
--       all are back;
--   (D) scope none on c377de6f: page-named links with a rate assigned to their course stay (counted page_named_kept_rate_assigned), the others go;
--       the tier assignments are untouched; reversed, all are back;
--   (E) country limit on 44cef6c2 (its copy's list Singapore, Thailand, Vietnam): every active course the award is linked to is published in the
--       same step; reversed, published again;
--   (F) the curator's screen and the automatic rule (security.scholarship_scope_apply_v1 alone) keep today's behaviour: a page-named link stays.
-- Ends with CF-DBTEST-PASSED and the outcomes. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects created by this file.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare
  dg constant text := 'Platform Admin 26 Dec 2026 22:44 (V743-DECISION-AUTHORITY.md); s2214 test';
  s_both uuid; s_gap uuid; s_filter uuid; s_tier uuid; s_country uuid;
  r jsonb; rc bigint; ids0 uuid[]; ids1 uuid[]; n_pn int; n_act int; c_doc uuid; v_key text; v_name text; ev uuid; q text; dec0 jsonb;
  pub jsonb; v_out text := ''; n_tier0 int; c_keep uuid;
begin
  select id into s_both from scholarship.scholarships where id::text like '646d7e6a%';
  select id into s_gap from scholarship.scholarships where id::text like '22ccd6a7%';
  select id into s_filter from scholarship.scholarships where id::text like 'db7492d6%';
  select id into s_tier from scholarship.scholarships where id::text like 'c377de6f%';
  select id into s_country from scholarship.scholarships where id::text like '44cef6c2%';
  if s_both is null or s_gap is null or s_filter is null or s_tier is null or s_country is null then raise exception 's2214 fixture: a case scholarship is missing'; end if;

  -- (A) none, both bases
  ids0 := array(select id from scholarship.course_mappings where scholarship_id = s_both order by id);
  select count(*) into n_pn from scholarship.course_mappings where scholarship_id = s_both and mapping_basis = 'page_named_course';
  if n_pn = 0 or not exists (select 1 from scholarship.course_mappings where scholarship_id = s_both and mapping_basis = 'sweep_level_field_scope') then
    raise exception 's2214 fixture: 646d7e6a no longer has links of both bases'; end if;
  select m.course_id into c_doc from scholarship.course_mappings m join catalogue.courses c on c.id = m.course_id and c.lifecycle_status = 'active'
    join search.course_documents d on d.course_id = m.course_id
   where m.scholarship_id = s_both and m.mapping_basis = 'page_named_course' order by m.course_id limit 1;
  select stable_key, name, evidence_id into v_key, v_name, ev from scholarship.scholarships where id = s_both;
  select count(distinct m.course_id) into n_act from scholarship.course_mappings m join catalogue.courses c on c.id = m.course_id and c.lifecycle_status = 'active'
   where m.scholarship_id = s_both and m.mapping_state = 'mapped';
  r := security.delegated_scholarship_decide_v1('scope', jsonb_build_array(jsonb_build_object('scholarship_id', s_both, 'decision', 'none', 'rule', 3, 'evidence_id', ev)),
         's2214 test: none, both bases', dg);
  if (r->>'decided')::int <> 1 then raise exception 's2214 (A): %', r; end if;
  rc := (r#>>'{items,0,receipt}')::bigint;
  pub := r#>'{items,0,after,published}';
  if exists (select 1 from scholarship.course_mappings where scholarship_id = s_both) then raise exception 's2214 (A): links are left: %', r; end if;
  if (r#>>'{items,0,after,page_named_removed}')::int <> n_pn then raise exception 's2214 (A): page-named count: %', r; end if;
  if (pub->>'courses')::int <> n_act then raise exception 's2214 (A): % active courses changed but % published: %', n_act, pub->>'courses', r; end if;
  if (select e.detail#>'{after,published}' from pipeline.admin_control_events e where e.id = rc) is null then raise exception 's2214 (A): the receipt has no publish'; end if;
  if pub->>'publisher' = 'refreshed' and c_doc is not null and exists (select 1 from search.course_documents d, jsonb_array_elements(coalesce(d.scholarship_options, '[]'::jsonb)) o
               where d.course_id = c_doc and (o->>'scholarship_key' = v_key or o->>'name' = v_name)) then
    raise exception 's2214 (A): the search document still lists the award'; end if;
  v_out := v_out || format('A none %s->0 links (%s page-named), %s published (%s); ', cardinality(ids0), n_pn, pub->>'courses', pub->>'publisher');
  r := security.delegated_scholarship_reverse_v1(rc, 's2214 test reverse', dg);
  ids1 := array(select id from scholarship.course_mappings where scholarship_id = s_both order by id);
  if ids1 is distinct from ids0 then raise exception 's2214 (A) reverse: the mappings are not the same ids: %', r; end if;
  if (r#>>'{after,published,courses}')::int <> n_act then raise exception 's2214 (A) reverse: publish: %', r; end if;
  if r#>>'{after,published,publisher}' = 'refreshed' and c_doc is not null and not exists (select 1 from search.course_documents d, jsonb_array_elements(coalesce(d.scholarship_options, '[]'::jsonb)) o
               where d.course_id = c_doc and (o->>'scholarship_key' = v_key or o->>'name' = v_name)) then
    raise exception 's2214 (A) reverse: the search document does not list the award again'; end if;
  v_out := v_out || format('A reversed %s links, %s published; ', cardinality(ids1), r#>>'{after,published,courses}');

  -- (B) the live gap: none already decided, page-named links left
  ids0 := array(select id from scholarship.course_mappings where scholarship_id = s_gap order by id);
  select to_jsonb(d) into dec0 from pipeline.scholarship_scope_decisions d where d.scholarship_id = s_gap;
  select evidence_id into ev from scholarship.scholarships where id = s_gap;
  r := security.delegated_scholarship_decide_v1('scope', jsonb_build_array(jsonb_build_object('scholarship_id', s_gap, 'decision', 'none', 'rule', 3, 'evidence_id', ev)),
         's2214 test: none again', dg);
  if (r->>'decided')::int <> 1 or exists (select 1 from scholarship.course_mappings where scholarship_id = s_gap and mapping_basis = 'page_named_course') then
    raise exception 's2214 (B): %', r; end if;
  rc := (r#>>'{items,0,receipt}')::bigint;
  v_out := v_out || format('B none %s->%s links, %s published; ', cardinality(ids0), (select count(*) from scholarship.course_mappings where scholarship_id = s_gap), r#>>'{items,0,after,published,courses}');
  r := security.delegated_scholarship_reverse_v1(rc, 's2214 test reverse', dg);
  if array(select id from scholarship.course_mappings where scholarship_id = s_gap order by id) is distinct from ids0
     or (select to_jsonb(d) from pipeline.scholarship_scope_decisions d where d.scholarship_id = s_gap) is distinct from dec0 then
    raise exception 's2214 (B) reverse: %', r; end if;
  v_out := v_out || 'B reversed (links and decision row as before); ';

  -- (C) filter naming one page-named course
  ids0 := array(select id from scholarship.course_mappings where scholarship_id = s_filter order by id);
  select m.course_id into c_keep from scholarship.course_mappings m join catalogue.courses c on c.id = m.course_id and c.lifecycle_status = 'active'
   where m.scholarship_id = s_filter and m.mapping_basis = 'page_named_course' order by m.course_id limit 1;
  select e.id, left(btrim(regexp_replace(rr.output->>'text', '\s+', ' ', 'g')), 60) into ev, q from scholarship.scholarships s join pipeline.evidence_artifacts e on e.id = s.evidence_id
    join pipeline.reader_job_results rr on rr.evidence_id = e.id and rr.route = 'page_text_v1' and rr.status = 'ok' and rr.evidence_sha256 = e.content_hash
   where s.id = s_filter order by rr.recorded_at desc limit 1;
  r := security.delegated_scholarship_decide_v1('scope', jsonb_build_array(jsonb_build_object('scholarship_id', s_filter, 'decision', 'filter', 'rule', 3, 'evidence_id', ev, 'quote', q,
         'filter', jsonb_build_object('courses', jsonb_build_array(c_keep)))), 's2214 test: filter', dg);
  if (r->>'decided')::int <> 1 then raise exception 's2214 (C): %', r; end if;
  rc := (r#>>'{items,0,receipt}')::bigint;
  if not exists (select 1 from scholarship.course_mappings where scholarship_id = s_filter and course_id = c_keep)
     or exists (select 1 from scholarship.course_mappings where scholarship_id = s_filter and course_id <> c_keep) then
    raise exception 's2214 (C): only the named course should stay: %', r; end if;
  v_out := v_out || format('C filter %s->1 link, %s page-named removed, %s published; ', cardinality(ids0), r#>>'{items,0,after,page_named_removed}', r#>>'{items,0,after,published,courses}');
  r := security.delegated_scholarship_reverse_v1(rc, 's2214 test reverse', dg);
  if array(select id from scholarship.course_mappings where scholarship_id = s_filter order by id) is distinct from ids0 then raise exception 's2214 (C) reverse: %', r; end if;
  v_out := v_out || 'C reversed; ';

  -- (D) links with a rate assigned stay
  ids0 := array(select id from scholarship.course_mappings where scholarship_id = s_tier order by id);
  select count(*) into n_tier0 from scholarship.course_tier_assignments a join scholarship.course_mappings m on m.id = a.mapping_id
   where m.scholarship_id = s_tier and m.mapping_basis = 'page_named_course';
  if n_tier0 = 0 then raise exception 's2214 fixture: c377de6f has no page-named link with a rate assigned (as read on 27 Dec)'; end if;
  select evidence_id into ev from scholarship.scholarships where id = s_tier;
  r := security.delegated_scholarship_decide_v1('scope', jsonb_build_array(jsonb_build_object('scholarship_id', s_tier, 'decision', 'none', 'rule', 3, 'evidence_id', ev)),
         's2214 test: none with rates assigned', dg);
  if (r->>'decided')::int <> 1 or (r#>>'{items,0,after,page_named_kept_rate_assigned}')::int <> n_tier0
     or (select count(*) from scholarship.course_mappings where scholarship_id = s_tier) <> n_tier0
     or (select count(*) from scholarship.course_tier_assignments a join scholarship.course_mappings m on m.id = a.mapping_id where m.scholarship_id = s_tier) <> n_tier0 then
    raise exception 's2214 (D): %', r; end if;
  rc := (r#>>'{items,0,receipt}')::bigint;
  r := security.delegated_scholarship_reverse_v1(rc, 's2214 test reverse', dg);
  if array(select id from scholarship.course_mappings where scholarship_id = s_tier order by id) is distinct from ids0 then raise exception 's2214 (D) reverse: %', r; end if;
  v_out := v_out || format('D none: %s rate-assigned links kept, others gone, reversed; ', n_tier0);

  -- (E) a country limit publishes every active course the award is linked to
  select count(distinct m.course_id) into n_act from scholarship.course_mappings m join catalogue.courses c on c.id = m.course_id and c.lifecycle_status = 'active'
   where m.scholarship_id = s_country and m.mapping_state = 'mapped';
  select e.id, (regexp_match(regexp_replace(rr.output->>'text', '\s+', ' ', 'g'), 'Singapore Thailand Vietnam', 'i'))[1] into ev, q
    from scholarship.scholarships s join pipeline.evidence_artifacts e on e.id = s.evidence_id
    join pipeline.reader_job_results rr on rr.evidence_id = e.id and rr.route = 'page_text_v1' and rr.status = 'ok' and rr.evidence_sha256 = e.content_hash
   where s.id = s_country order by rr.recorded_at desc limit 1;
  if q is null then raise exception 's2214 fixture: the country list of 44cef6c2 is not as read on 27 Dec'; end if;
  r := security.delegated_scholarship_decide_v1('country_limit', jsonb_build_array(jsonb_build_object('scholarship_id', s_country, 'countries', jsonb_build_array('SG', 'TH', 'VN'),
         'rule', 4, 'evidence_id', ev, 'quote', q)), 's2214 test: countries', dg);
  if (r->>'decided')::int <> 1 or (r#>>'{items,0,after,published,courses}')::int <> n_act then raise exception 's2214 (E): %', r; end if;
  rc := (r#>>'{items,0,receipt}')::bigint;
  r := security.delegated_scholarship_reverse_v1(rc, 's2214 test reverse', dg);
  if (r#>>'{after,published,courses}')::int <> n_act then raise exception 's2214 (E) reverse: %', r; end if;
  v_out := v_out || format('E country limit: %s courses published, reversed and published again; ', n_act);

  -- (F) the screen's apply alone keeps today's behaviour
  insert into pipeline.scholarship_scope_decisions(scholarship_id, decision, filter, reason, decided_by, decided_at)
  values (s_both, 'none', '{}'::jsonb, 's2214 test: the screen''s apply', null, now())
  on conflict (scholarship_id) do update set decision = 'none', filter = '{}'::jsonb;
  perform security.scholarship_scope_apply_v1(s_both, null);
  if (select count(*) from scholarship.course_mappings where scholarship_id = s_both and mapping_basis = 'page_named_course') <> n_pn then
    raise exception 's2214 (F): the screen''s apply removed page-named links'; end if;
  v_out := v_out || format('F the apply alone keeps %s page-named links', n_pn);

  raise exception 'CF-DBTEST-PASSED s2214: %', v_out;
end $t$;
