-- Guards: CF-247 s2351 English-CompanionPages (COORD-S1 releases 597 and 598). Run after its own migration (and s2350's), then rolled back. No university, course, address, score or phrase is written
-- here: they are picked at run time, and the rule row is made from addresses in store, for this test only.
--   (1) undoing the named edits gives the definitions before, to the letter; without a rule row the proof answers as the one before for courses of many universities;
--   (2) with the rule: a course whose bound page prints no score is proved from its companion page; the answer names the page and how it was proved; every test of the page is read, not IELTS alone;
--   (3) one first score is written by the governed route, both feeds show it, and it is taken back; one live score is replaced with two receipts, shown by both feeds, and put back;
--   (4) refused by name: a companion page of another course, a refused page, a page whose reading lost the international view; the bound page's own score always comes first;
--   (5) the pair is only what the proof asks about: every other caller of the page functions gets the rows it got; a page of a past edition does not replace a live score, the same page's address included.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $undo$
declare d text := pg_get_functiondef('security.admit_now_english_page_proofs_v1(uuid[],uuid)'::regprocedure);
begin
  d := replace(d, 'FUNCTION security.admit_now_english_page_proofs_v1(p_courses uuid[], p_page uuid)', 'FUNCTION security.admit_now_english_proofs_v1(p_courses uuid[])');
  d := replace(replace(d, 'coalesce(p_page, g.evidence_id) ev,', 'g.evidence_id ev,'), 'e.id = coalesce(p_page, g.evidence_id) order by', 'e.id = g.evidence_id order by');
  d := replace(d, $a$    -- CF-247 s2351: a companion page is this course's by its heading and its own code, or by nothing
    if v_reason is null and p_page is not null and security.entry_companion_basis_v1(r.pid, r.id, p_page) is null then v_reason := 'COMPANION_NOT_PROVED'; end if;
    if v_reason is null and p_page is null then
$a$, $b$    if v_reason is null then
$b$);
  d := replace(replace(d, $a$    perform set_config('cf.english_companion', case when p_page is null then '' else r.id || ':' || p_page end, true);  -- s2351
$a$, ''), $a$    perform set_config('cf.english_companion', '', true);
$a$, '');
  d := replace(replace(d, 'security.english_page_ielts_v1(r.pid, j.id, v_year, p_page is not null)', 'security.d74_english_proofs_pick_v1(r.pid, j.id, v_year)'), 'security.english_page_tests_v1(r.pid, j.id, v_year, p_page is not null)', 'security.d74_english_test_proofs_ck_v1(r.pid, j.id, v_year)');
  if md5(d) <> '31aa6b8d5b0da5f724bbdb37f754084c' then raise exception '(1) more than the named edits changed: %', md5(d); end if;
  execute replace(d, 'FUNCTION security.admit_now_english_proofs_v1(', 'FUNCTION security.s2351_before_v1(');
end $undo$;

do $t$
declare
  v_t0 timestamptz := clock_timestamp(); v_c timestamptz; v_say text[] := '{}'; v_p uuid; v_pat jsonb; v_ids uuid[]; v_n int; v_ielts uuid := (select id from ref.english_tests where code = 'IELTS'); r jsonb; w jsonb; x record; y record;
  v_first uuid; v_firsts uuid[]; v_live uuid[]; v_was jsonb; v_ev bigint; v_key text; v_f jsonb; v_z jsonb; v_job uuid; v_rows text; v_page uuid; v_other uuid; v_done int := 0; v_tests text; v_counts text; v_new uuid;
begin
  -- (1)
  v_ids := array(select z.id from (select k.id, row_number() over (partition by k.provider_id order by md5(k.id::text)) n from catalogue.courses k join pipeline.coverage_course_pages g on g.course_id = k.id and g.status = 'bound'
                   join pipeline.mapping_module_state m on m.provider_id = k.provider_id and m.module = 'english' and m.active_version is not null where k.lifecycle_status = 'active'
                     and not exists (select 1 from catalogue.course_english_requirements q where q.course_id = k.id and q.status = 'active')) z where z.n <= 2 order by md5(z.id::text) limit 10) || gen_random_uuid();
  select jsonb_agg(to_jsonb(p) order by p.course_id, p.test_code) into r from security.s2351_before_v1(v_ids) p;
  select jsonb_agg(to_jsonb(p) order by p.course_id, p.test_code) into w from security.admit_now_english_proofs_v1(v_ids) p;
  if r is distinct from w then raise exception '(1) without a rule row the proof differs'; end if;
  select string_agg(z.o || ' ' || z.n, ', ' order by z.n desc) into v_counts from (select a.value->>'reason' o, count(*) n from jsonb_array_elements(w) a group by 1) z;
  v_say := v_say || format('(1) the edits undone give the definition before; %s courses answer as before without a rule row, %s s (%s)', cardinality(v_ids), round(extract(epoch from clock_timestamp() - v_t0)), v_counts);

  -- the companion pages: stored, unbound, with the international view, whose heading and code prove one course; the first university that has five
  for x in select k.provider_id from catalogue.courses k where k.lifecycle_status = 'active' and exists (select 1 from pipeline.reader_rules c where c.provider_id = k.provider_id and c.rule_key = 'companion_pages' and c.state = 'active')
             and exists (select 1 from pipeline.mapping_module_state m where m.provider_id = k.provider_id and m.module = 'english' and m.active_version is not null) group by 1 order by count(*) desc, 1 loop
    with c as materialized (select k.id, security.course_identity_title_key_v1(k.canonical_title) name from catalogue.courses k where k.provider_id = x.provider_id and k.lifecycle_status = 'active' and exists (select 1 from pipeline.coverage_course_pages g where g.course_id = k.id and g.status = 'bound')),
    e as materialized (select distinct on (a.source_url) a.id, a.source_url url, a.content_hash from pipeline.evidence_artifacts a where a.entity_id = x.provider_id and a.storage_path is not null and a.valid_to is null and a.mime_type ~* 'html' and a.evidence_type is distinct from 'provider_course_page_text'
        and not exists (select 1 from pipeline.coverage_course_pages g where g.url = a.source_url and g.status = 'bound') order by a.source_url, a.captured_at desc nulls last, a.id),
    p as materialized (select e.id, e.url, n.name, i.f from e
        cross join lateral (select q.output->'international_view' v, q.output->'ielts' i, q.recorded_at f from pipeline.reader_job_item_results q where q.evidence_id = e.id and q.route = 'fields_v1' and q.status = 'ok' and q.evidence_sha256 = e.content_hash order by q.recorded_at desc limit 1) i
        cross join lateral (select q.output o from pipeline.reader_job_results q where q.evidence_id = e.id and q.route = 'page_text_v1' and q.status = 'ok' and q.evidence_sha256 = e.content_hash order by q.recorded_at desc limit 1) t
        cross join lateral unnest(security.entry_companion_names_v1(t.o)) n(name) where i.v = 'true'::jsonb and n.name in (select c.name from c) and i.i->>'overall' is not null and i.i->>'lowest_band' is not null)
    select jsonb_agg('^' || regexp_replace(z.url, '([^[:alnum:]])', '\\\1', 'g') || '$' order by z.url) into v_pat from (select w.url from (select distinct on (p.name) p.url, p.name from p order by p.name, p.f desc, p.url) w
      order by exists (select 1 from c where c.name = w.name and not exists (select 1 from catalogue.course_english_requirements q where q.course_id = c.id and q.status = 'active')) desc, md5(w.url) limit 30) z;  -- courses without a score first
    if coalesce(jsonb_array_length(v_pat), 0) >= 5 then v_p := x.provider_id; exit; end if;
  end loop;
  if v_p is null then raise exception 's2351 setup: no university has five companion pages with a score (%)', v_say; end if;
  update pipeline.platform_toolset_settings set value = '60'::jsonb where toolset_key = 'pipeline' and key = 'd74.intake_lookback_days';  -- for this test only: how long a signed reading counts
  perform security.reader_rule_set_v1('provider', v_p, 'aer', 'companion_pages', v_pat, 'rolled-back test s2351: addresses in store');
  v_c := clock_timestamp();
  select array_agg(distinct k.id) into v_ids from catalogue.courses k cross join lateral security.entry_companion_copies_v1(v_p, k.id) e where k.provider_id = v_p and k.lifecycle_status = 'active' and security.entry_companion_basis_v1(v_p, k.id, e) is not null;
  v_say := v_say || format('setup: %s pages, %s courses proved to one, %s ms, at %s s', jsonb_array_length(v_pat), cardinality(v_ids), round(extract(epoch from clock_timestamp() - v_c) * 1000), round(extract(epoch from clock_timestamp() - v_t0)));

  -- (2)
  v_firsts := array(select i from unnest(v_ids) i where not exists (select 1 from catalogue.course_english_requirements q where q.course_id = i and q.status = 'active') order by md5(i::text) limit 6);
  select jsonb_agg(to_jsonb(p)) into w from security.admit_now_english_proofs_v1(v_firsts) p;
  select jsonb_agg(to_jsonb(p)) into r from security.s2351_before_v1(v_firsts) p;
  if exists (select 1 from jsonb_array_elements(r) a join jsonb_array_elements(w) b on b.value->>'course_id' = a.value->>'course_id' where a.value->>'reason' = 'ROW_VERIFIED' and not w @> jsonb_build_array(a.value)) then raise exception '(2) a score of the bound page no longer comes first'; end if;
  select string_agg(z.o || ' ' || z.n, ', ' order by z.n desc) into v_counts from (select coalesce(b.value->>'test_code', '') || ' ' || (b.value->>'reason') || case when b.value->'detail' ? 'companion' then ' (companion)' else '' end o, count(*) n from jsonb_array_elements(w) b group by 1) z;
  v_first := (select (b.value->>'course_id')::uuid from jsonb_array_elements(w) b where b.value->>'reason' = 'ROW_VERIFIED' and b.value->>'test_code' = 'IELTS' and b.value->'detail' ? 'companion' order by b.value->>'course_id' limit 1);
  v_say := v_say || format('(2) %s courses without a score, at %s s: %s', cardinality(v_firsts), round(extract(epoch from clock_timestamp() - v_t0)), v_counts);

  -- (3) a first score; when every proved course has one already, one of them is emptied first
  if v_first is null then
    for x in select i from unnest(v_ids) i order by md5(i::text) limit 40 loop
      if clock_timestamp() - v_t0 > interval '70 seconds' then raise exception '(3) out of time looking for a first score: %', array_to_string(v_say, ' | '); end if;
      update catalogue.course_english_requirements q set status = 'withdrawn', overall_score = 1 where q.course_id = x.i and q.status = 'active';
      if exists (select 1 from security.admit_now_english_proofs_v1(array[x.i]) p where p.reason = 'ROW_VERIFIED' and p.test_code = 'IELTS' and p.detail ? 'companion') then v_first := x.i; exit; end if;
    end loop;
    if v_first is null then raise exception '(3) no course is proved from a companion page: % | %', array_to_string(v_say, ' | '), (select left(jsonb_agg(to_jsonb(p) - 'quote')::text, 900) from security.admit_now_english_proofs_v1(v_ids[1:3]) p); end if;
    v_say := v_say || '(3) one course was emptied for the first score'::text;
  end if;
  select k.stable_key into v_key from catalogue.courses k where k.id = v_first; select max(id) into v_ev from pipeline.admin_control_events;
  r := security.admit_now_english_v1(array[v_first], 'rolled-back test s2351', false);
  if (r->>'admitted')::int < 1 then raise exception '(3) the first score: %', left(r::text, 1200); end if;
  select q.evidence_id into v_page from catalogue.course_english_requirements q where q.course_id = v_first and q.status = 'active' and q.english_test_id = v_ielts;
  if exists (select 1 from pipeline.coverage_course_pages g where g.course_id = v_first and g.status = 'bound' and g.evidence_id = v_page) or security.entry_companion_basis_v1(v_p, v_first, v_page) is null then raise exception '(3) the score does not name its companion page'; end if;
  v_f := public.website_v3_course(v_key) #> '{item,english_requirements}'; v_z := public.zoho_v3_course(v_key) #> '{item,english_requirements}';
  if exists (select 1 from catalogue.course_english_requirements q join ref.english_tests t on t.id = q.english_test_id where q.course_id = v_first and q.status = 'active' and (
       not exists (select 1 from jsonb_array_elements(v_f) f where f->>'test_code' = t.code and (f->>'min_overall_score')::numeric is not distinct from q.overall_score and (f #>> '{subtest_scores,writing}')::numeric = (q.component_scores->>'writing')::numeric)
       or not exists (select 1 from jsonb_array_elements(v_z) f where f->>'test_code' = t.code and (f->>'min_overall_score')::numeric is not distinct from q.overall_score))) then raise exception '(3) the feeds: % / %', left(v_f::text, 500), left(v_z::text, 500); end if;
  select string_agg(t.code, ', ' order by t.code) into v_tests from catalogue.course_english_requirements q join ref.english_tests t on t.id = q.english_test_id where q.course_id = v_first and q.status = 'active';
  if (select count(*) from pipeline.admin_control_events e where e.id > v_ev and e.action = 'admit_now_english' and e.detail->>'course_id' = v_first::text)
     <> (select count(*) from catalogue.course_english_requirements q where q.course_id = v_first and q.status = 'active') then raise exception '(3) the receipts'; end if;
  v_say := v_say || format('(3) first score of %s from its companion page (%s), receipts, both feeds, at %s s', v_key, v_tests, round(extract(epoch from clock_timestamp() - v_t0)));
  -- the same course again: make the live score another document's, half a band higher, and let the page put it right
  select jsonb_agg(to_jsonb(q) order by q.id) into v_was from catalogue.course_english_requirements q where q.course_id = v_first;
  v_tests := '';
  for x in select i.i id, k.stable_key from unnest(array(select q.course_id from catalogue.course_english_requirements q where q.course_id = any (v_ids) and q.course_id <> v_first and q.status = 'active' and q.english_test_id = v_ielts order by md5(q.id::text) limit 30)) i(i) join catalogue.courses k on k.id = i.i loop
    exit when v_done >= 1 or clock_timestamp() - v_t0 > interval '90 seconds';
    v_c := clock_timestamp(); r := security.admit_now_english_replace_v1(array[x.id], 'rolled-back test s2351'); v_counts := r #>> '{rows,0,outcome}';
    if v_counts = 'UNCHANGED' then
      update catalogue.course_english_requirements q set overall_score = q.overall_score + 0.5 where q.course_id = x.id and q.status = 'active' and q.english_test_id = v_ielts;
      r := security.admit_now_english_replace_v1(array[x.id], 'rolled-back test s2351'); v_counts := r #>> '{rows,0,outcome}'; end if;
    v_tests := v_tests || ' ' || v_counts;
    continue when v_counts <> 'WOULD_REPLACE';
    select jsonb_agg(jsonb_build_array(q.id, q.overall_score, q.component_scores, q.evidence_id, q.status) order by q.id) into v_was from catalogue.course_english_requirements q where q.course_id = x.id;
    r := security.admit_now_english_replace_v1(array[x.id], 'rolled-back test s2351', false);
    if r #>> '{rows,0,outcome}' <> 'REPLACED' then raise exception '(3) replacing %: %', x.stable_key, left(r::text, 1200); end if;
    select q.evidence_id into v_page from catalogue.course_english_requirements q where q.course_id = x.id and q.status = 'active' and q.english_test_id = v_ielts;
    if security.entry_companion_basis_v1(v_p, x.id, v_page) is null then raise exception '(3) the new score is not from the companion page'; end if;
    v_say := v_say || format('(3) %s replaced from its companion page (%s), both feeds, %s ms', x.stable_key, left((r #> '{rows,0,tests}')::text, 170), round(extract(epoch from clock_timestamp() - v_c) * 1000));
    r := security.admit_now_english_put_back_v1(array(select (o->>'new_in')::bigint from jsonb_array_elements(r #> '{rows,0,receipts}') o), 'rolled-back test s2351', 'test');
    if v_was is distinct from (select jsonb_agg(jsonb_build_array(q.id, q.overall_score, q.component_scores, q.evidence_id, q.status) order by q.id) from catalogue.course_english_requirements q where q.course_id = x.id) then raise exception '(3) the way back: %', left(r::text, 600); end if;
    v_done := v_done + 1;
  end loop;
  if v_done < 1 then raise exception '(3) no live score was replaced; answers % (%)', v_tests, array_to_string(v_say, ' | '); end if;

  -- (4)
  update catalogue.course_english_requirements q set status = 'withdrawn', overall_score = 1 where q.course_id = v_first and q.status = 'active';
  if not exists (select 1 from security.admit_now_english_proofs_v1(array[v_first]) p where p.reason = 'ROW_VERIFIED' and p.detail ? 'companion') then raise exception '(4) setup: the emptied course is not proved again'; end if;
  select p.evidence_id into v_page from security.admit_now_english_proofs_v1(array[v_first]) p where p.test_code = 'IELTS';
  select i into v_other from unnest(v_ids) i where i <> v_first and security.entry_companion_basis_v1(v_p, i, v_page) is null order by md5(i::text) limit 1;
  begin
    update catalogue.course_english_requirements q set status = 'withdrawn', overall_score = 1 where q.course_id = v_other and q.status = 'active';
    if (select p.reason from security.admit_now_english_page_proofs_v1(array[v_other], v_page) p limit 1) <> 'COMPANION_NOT_PROVED' then raise exception '(4) a page of another course: %', (select jsonb_agg(to_jsonb(p) - 'quote') from security.admit_now_english_page_proofs_v1(array[v_other], v_page) p); end if;
    insert into pipeline.course_page_blocks (course_id, url, reason) select v_first, e.source_url, 'rolled-back test s2351' from pipeline.evidence_artifacts e where e.id = v_page;
    if exists (select 1 from security.admit_now_english_proofs_v1(array[v_first]) p where p.reason = 'ROW_VERIFIED') then raise exception '(4) a refused page gives a score'; end if;
    raise exception 's2351 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  begin  -- the reading without the international view: the bound page's own answer stays
    update pipeline.reader_job_results z set output = jsonb_set(z.output, '{international_view}', 'false') where z.evidence_id = v_page and z.route = 'fields_v1' and z.status = 'ok';
    update pipeline.d74_proved_candidates c set checks = c.checks || '{"international_view": false}'::jsonb where c.evidence_id = v_page and c.field = 'english';
    if exists (select 1 from security.admit_now_english_proofs_v1(array[v_first]) p where p.reason = 'ROW_VERIFIED') then raise exception '(4) a page without the international view gives a score'; end if;
    raise exception 's2351 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  v_say := v_say || '(4) a page of another course, a refused page and a page without the international view give nothing'::text;

  -- (5)
  -- a proved companion page that is not already the course's own official link
  v_job := null; v_new := v_page;
  for x in select i.i id, e.e page from unnest(v_ids) i(i) cross join lateral security.entry_companion_copies_v1(v_p, i.i) e(e) where security.entry_companion_basis_v1(v_p, i.i, e.e) is not null order by md5(i.i::text) loop
    select j.job_id into v_job from pipeline.reader_job_item_results j where j.evidence_id = x.page and j.route = 'fields_v1' and j.status = 'ok' order by j.recorded_at desc limit 1;
    perform set_config('cf.english_companion', '', true); perform set_config('cf.d74_proof_pages', x.page::text, true);
    if exists (select 1 from security.d74_course_pages_v1(v_p, v_job) p where p.evidence_id = x.page and not p.bound) then v_first := x.id; v_page := x.page; exit; end if;
    v_job := null;
  end loop;
  if v_job is null then raise exception '(5) setup: every companion page is an official link already'; end if;
  select i into v_other from unnest(v_ids) i where i <> v_first and security.entry_companion_basis_v1(v_p, i, v_page) is null order by md5(i::text) limit 1;
  select md5(coalesce(string_agg(coalesce(p.course_id::text, '-') || p.bound::text, ',' order by p.evidence_id), '')) into v_rows from security.d74_course_pages_v1(v_p, v_job) p;
  perform set_config('cf.english_companion', v_other || ':' || v_page, true);
  if v_rows is distinct from (select md5(coalesce(string_agg(coalesce(p.course_id::text, '-') || p.bound::text, ',' order by p.evidence_id), '')) from security.d74_course_pages_v1(v_p, v_job) p) then raise exception '(5) a pair that is not proved changed a row'; end if;
  perform set_config('cf.english_companion', v_first || ':' || v_page, true);
  if not exists (select 1 from security.d74_course_pages_v1(v_p, v_job) p where p.evidence_id = v_page and p.bound and p.course_id = v_first) then raise exception '(5) the proved pair is not bound'; end if;
  perform set_config('cf.english_companion', '', true); perform set_config('cf.d74_proof_pages', '', true);
  begin  -- the same course page under an address of a past year, captured later: the same page to the platform, and still a past edition
    perform security.reader_rule_set_v1('provider', v_p, 'all', 'path_year_segment', '"ignored"'::jsonb, 'rolled-back test s2351: a year at the end of an address');
    insert into pipeline.evidence_artifacts select (jsonb_populate_record(e, jsonb_build_object('id', gen_random_uuid(), 'content_hash', repeat('e', 64), 'captured_at', now(), 'evidence_group_key', null, 'capture_version', null,
        'source_url', rtrim(split_part(e.source_url, '?', 1), '/') || '/' || (security.d74_reporting_year_v1() - 2) || case when strpos(e.source_url, '?') > 0 then '?' || split_part(e.source_url, '?', 2) else '' end))).*
      from pipeline.evidence_artifacts e where e.id = v_page returning id into v_new;
    if security.d74_same_course_page_v2(v_p, (select e.source_url from pipeline.evidence_artifacts e where e.id = v_page), (select e.source_url from pipeline.evidence_artifacts e where e.id = v_new)) is not true then raise exception '(5) setup: not the same page'; end if;
    if security.admit_now_replace_guard_v2(v_page, v_new, v_first) is distinct from 'OWN_PAGE_OF_A_PAST_EDITION' then raise exception '(5) a past edition: %', security.admit_now_replace_guard_v2(v_page, v_new, v_first); end if;
    raise exception 's2351 undo this step' using errcode = 'P0099';
  exception when sqlstate 'P0099' then null; end;
  v_say := v_say || '(5) unasked or unproved, the page functions answer as before; the same page under a past year does not replace'::text;
  raise exception 'CF-DBTEST-PASSED s2351: % (% s)', array_to_string(v_say, ' | '), round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
