-- Guards: CF-247 s2292 Outcome-NotForInternationalStatement (COORD-S1 releases 241 §5, 353 §2 (a), 468 §1). Run after its own migration, then rolled back.
-- The cases are the ones the releases name: three diplomas whose university's own country guide closes the diploma level to some countries, and four courses
-- whose own page prints that it is not for international students. The words are configuration, set here inside the rolled-back transaction.
--   (a) no rule: nothing is read; a wrong entry stops the reading by name; a caller with API claims and no service role is refused.
--   (b) the three diplomas: one item each, one statement per printed country, India and Nepal among them, each country from ref.countries, with the guide's own
--       row; a bachelor of the same university gets none; a second call opens none.
--   (c) the four page cases: one item each with the right scope, the words standing in the signed text of the stored copy named.
--   (d) nothing else changes: no fee, English score, start, entry row, link, page or lifecycle of any of these courses, and no country row of the university.
--   (e) the words leave the page: the open item closes; other words: the item is replaced; the bound copy without the words and another copy with them:
--       the item says so; a copy whose address is of another year is not taken.
--   (f) decisions: only a signed-in person of rank 4; the live values against the words are listed; accept takes none of them down; the same words do not open
--       the item again after an accept or a reject; release reverses an accept.
--   (g) the Inbox hooks answer through the Inbox's own caller, and no other kind changes.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's answer limit
do $t$
declare
  c_guide constant text[] := array['109401M', '109402K', '121313K']; c_page constant text[] := array['0101676', '103217D', '084708B', '120185K'];
  c_words constant text := 'international=course is not available for entry to international students|student_visa=not available for international students intending to study on a student visa|international=offered to domestic students only|international=limited to domestic students only';
  g uuid[]; pg uuid[]; al uuid[]; gp uuid; q uuid; x record; r jsonb; d jsonb; it bigint[]; n int; k int; v_before text; v_after text; v_kinds text; out text[] := '{}'; v_cur uuid; v_op uuid; v_ev uuid; v_fx uuid; v_text text; v_j pipeline.reader_job_results; v_t0 timestamptz := clock_timestamp();
begin
  select array_agg(c.id order by z.registration_code) into g from catalogue.course_registrations z join catalogue.courses c on c.id = z.course_id and c.lifecycle_status = 'active' where z.status = 'active' and z.registration_code = any (c_guide);
  select array_agg(c.id order by z.registration_code) into pg from catalogue.course_registrations z join catalogue.courses c on c.id = z.course_id and c.lifecycle_status = 'active' where z.status = 'active' and z.registration_code = any (c_page);
  if cardinality(g) <> 3 or cardinality(pg) <> 4 then raise exception 's2292 setup: the cases are not all active: %, %', cardinality(g), cardinality(pg); end if;
  al := g || pg; select provider_id into gp from catalogue.courses where id = g[1];
  v_kinds := (select md5(string_agg(h::text, '|' order by h.kind)) from pipeline.layer4_inbox_kind_hooks h where h.kind <> 'course_not_international');

  -- everything the item must leave alone, for (d)
  select md5(concat_ws('#',
    (select string_agg(t::text, '|' order by t.id) from catalogue.course_fees t where t.course_id = any (al)), (select string_agg(t::text, '|' order by t.id) from catalogue.course_english_requirements t where t.course_id = any (al)),
    (select string_agg(t::text, '|' order by t.id) from catalogue.course_intakes t where t.course_id = any (al)), (select string_agg(t::text, '|' order by t.id) from catalogue.course_entry_requirements t where t.course_id = any (al)),
    (select string_agg(t::text, '|' order by t.id) from catalogue.provider_entry_matrix t where t.provider_id = gp), (select string_agg(t::text, '|' order by t.id) from catalogue.course_links t where t.course_id = any (al)),
    (select string_agg(t::text, '|' order by t.course_id) from pipeline.coverage_course_pages t where t.course_id = any (al)), (select string_agg(t.id || t.lifecycle_status, '|' order by t.id) from catalogue.courses t where t.id = any (al)))) into v_before;

  -- (a)
  if security.course_not_international_read_v1(gp, g)->>'state' <> 'no_rule' then raise exception '(a) a university with no rule was read'; end if;
  perform security.reader_rule_set_v1('provider', gp, 'all', 'not_international_statements', '["country/ZZ=not available", "everyone=closed", "country/=closed", "no words"]'::jsonb, 'rolled-back test s2292');
  r := security.course_not_international_open_v1(gp, g, 'rolled-back test s2292');
  if r->>'state' <> 'rule_invalid' or jsonb_array_length(r->'faults') <> 4 or exists (select 1 from pipeline.course_not_international_items) then raise exception '(a) wrong entries were not all refused: %', r; end if;
  begin perform security.reader_rule_set_v1('provider', gp, 'all', 'not_international_statements', '["international=(open"]'::jsonb, 'rolled-back test s2292'); raise exception '(a) a broken expression was saved';
  exception when sqlstate '22023' then null; end;
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated')::text, true);
  begin perform security.course_not_international_open_v1(gp, g, 'rolled-back test s2292'); raise exception '(a) an authenticated caller was not refused'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.role', '', true);
  out := out || 'a no rule, 4 wrong entries, a broken expression and a caller with no right are refused'::text;

  -- (b)
  perform security.reader_rule_set_v1('provider', gp, 'all', 'not_international_statements', '["country/DP=Diploma Entry: Diploma pathway is not available"]'::jsonb, 'rolled-back test s2292');
  select c.id into q from catalogue.courses c join ref.study_levels l on l.id = c.study_level_id where c.provider_id = gp and c.lifecycle_status = 'active' and l.short_code = 'BA' order by c.id limit 1;
  r := security.course_not_international_open_v1(gp, g || q, 'rolled-back test s2292');
  if (r->>'opened')::int <> 3 then raise exception '(b) not one item for each diploma: %', r; end if;
  if exists (select 1 from pipeline.course_not_international_items i where i.course_id = q) then raise exception '(b) a bachelor got an item from the diploma words'; end if;
  for x in select i.id, i.course_id, i.status, array_agg(y.iso_alpha2::text order by y.iso_alpha2::text) iso, bool_and(s.scope = 'country' and s.level_codes = array['DP'] and strpos(s.quote, y.name) > 0 and strpos(s.quote, s.words) > 0
                     and exists (select 1 from pipeline.evidence_artifacts e where e.id = s.evidence_id and e.content_hash = s.content_hash and e.source_url = s.source_url)) good
             from pipeline.course_not_international_items i join pipeline.course_not_international_statements s on s.item_id = i.id join ref.countries y on y.id = s.country_id where i.course_id = any (g) group by i.id loop
    if not x.good or not (x.iso @> array['IN', 'NP']) then raise exception '(b) the statements are not the guide''s own rows: %', to_jsonb(x); end if; out := out || format('b item: %s', array_to_string(x.iso, ' ')); end loop;
  if (security.course_not_international_open_v1(gp, g, 'rolled-back test s2292')->>'opened')::int <> 0 then raise exception '(b) a second call opened items again'; end if;
  out := out || format('b three diplomas, one item each; countries not known: %s', r->>'countries_not_known');

  -- (c)
  for x in select distinct c.provider_id pid from catalogue.courses c where c.id = any (pg) loop
    perform security.reader_rule_set_v1('provider', x.pid, 'all', 'not_international_statements', to_jsonb(string_to_array(c_words, '|')), 'rolled-back test s2292');
    r := security.course_not_international_open_v1(x.pid, array(select c.id from catalogue.courses c where c.id = any (pg) and c.provider_id = x.pid), 'rolled-back test s2292');
    if (r->>'opened')::int <> 1 then raise exception '(c) not one item: %', r; end if; end loop;
  for x in select z.registration_code code, s.*, i.bound_copy_silent from pipeline.course_not_international_statements s join pipeline.course_not_international_items i on i.id = s.item_id
             join catalogue.course_registrations z on z.course_id = s.course_id and z.status = 'active' and z.registration_code = any (c_page) loop
    if x.scope <> (case x.code when '103217D' then 'student_visa' else 'international' end) or x.bound_copy_silent or not exists (
         select 1 from pipeline.reader_job_results j where j.evidence_id = x.evidence_id and j.route = 'page_text_v1' and j.status = 'ok' and j.evidence_sha256 = x.content_hash and strpos(j.output->>'text', x.words) > 0 and strpos(j.output->>'text', x.quote) > 0) then
      raise exception '(c) the statement is not the page''s own: %', to_jsonb(x); end if;
    out := out || format('c %s %s "%s" proved by %s, view %s', x.code, x.scope, x.words, x.basis->>'identity', x.basis->>'international_view'); end loop;

  -- (e) on the first page case
  select c.provider_id into q from catalogue.courses c where c.id = pg[1];
  select s.evidence_id into v_ev from pipeline.course_not_international_statements s where s.course_id = pg[1];
  perform security.reader_rule_set_v1('provider', q, 'all', 'not_international_statements', '["international=words that no page prints"]'::jsonb, 'rolled-back test s2292');
  r := security.course_not_international_open_v1(q, array[pg[1]], 'rolled-back test s2292');
  if r->'courses'->0->>'outcome' not like 'closed:%' or exists (select 1 from pipeline.course_not_international_items i where i.course_id = pg[1] and i.status = 'open') then raise exception '(e) the item stayed open without its words: %', r; end if;
  perform security.reader_rule_set_v1('provider', q, 'all', 'not_international_statements', '["international=not available for entry to international students"]'::jsonb, 'rolled-back test s2292');
  r := security.course_not_international_open_v1(q, array[pg[1]], 'rolled-back test s2292');
  perform security.reader_rule_set_v1('provider', q, 'all', 'not_international_statements', '["international=course is not available for entry to international students"]'::jsonb, 'rolled-back test s2292');
  r := security.course_not_international_open_v1(q, array[pg[1]], 'rolled-back test s2292');
  if (r->>'opened')::int <> 1 or (select count(*) from pipeline.course_not_international_items i where i.course_id = pg[1] and i.status = 'open') <> 1 then raise exception '(e) other words did not replace the item: %', r; end if;
  -- the same page stored at two more addresses of the course: one of an earlier year, one plain; then the bound copy loses the words
  select j.* into v_j from pipeline.reader_job_results j where j.evidence_id = v_ev and j.route = 'page_text_v1' and j.status = 'ok' order by j.recorded_at desc limit 1;
  for k in 1 .. 2 loop
    insert into pipeline.evidence_artifacts (entity_id, source_id, evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata)
    select pg[1], e.source_id, e.evidence_type, case k when 1 then regexp_replace(e.source_url, '^(https?://[^/]+/)', '\12019/') else e.source_url || '/s2292-fixture' end, e.storage_path, e.content_hash, e.mime_type, now(), e.metadata || '{"s2292_fixture": true}'
      from pipeline.evidence_artifacts e where e.id = v_ev returning id into v_fx;
    insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, evidence_sha256) values (v_fx, 'page_text_v1', v_j.reader_version, v_j.job_id, 'ok', v_j.output, v_j.evidence_sha256);
    insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, fenced) values (v_j.job_id, v_fx, 'page_text_v1', v_j.reader_version, 'new', 'ok', true);
  end loop;
  update pipeline.reader_job_results j set output = jsonb_set(j.output, '{text}', to_jsonb(regexp_replace(j.output->>'text', 'not available for entry to', 'open to', 'g'))) where j.evidence_id = v_ev and j.route = 'page_text_v1' and j.status = 'ok';
  r := security.course_not_international_read_v1(q, array[pg[1]])->'courses'->0;
  if not (r->>'bound_copy_silent')::boolean or r->'statements'->0->>'evidence_id' <> v_fx::text or not exists (select 1 from jsonb_array_elements(r->'not_taken') y where y.value->>'why' = 'ADDRESS_OF_ANOTHER_YEAR') then
    raise exception '(e) the bound copy is silent and another copy speaks: %', r; end if;
  update pipeline.reader_job_results j set output = v_j.output where j.evidence_id = v_ev and j.route = 'page_text_v1' and j.reader_version = v_j.reader_version;
  out := out || 'e words gone: closed; other words: replaced; another copy speaks while the bound one is silent: said; another year''s address not taken'::text;

  -- (f)
  select array_agg(i.id order by array_position(al, i.course_id)) into it from pipeline.course_not_international_items i where i.status = 'open' and i.course_id = any (al);
  if cardinality(it) <> 7 then raise exception '(f) not seven open items: %', it; end if;
  begin perform security.layer4_course_not_international_inbox_decide_v1(it[4]::text, 'accept', null, 'no claims'); raise exception '(f) a decision without a person was not refused'; exception when insufficient_privilege then null; end;
  select ur.user_id into v_cur from security.user_roles ur join security.roles ro on ro.code = ur.role_code where ro.status = 'active' and coalesce(ro.access_rank, ro.rank) = 3 and (ur.expires_at is null or ur.expires_at > now()) order by ur.user_id limit 1;
  select ur.user_id into v_op from security.user_roles ur join security.roles ro on ro.code = ur.role_code where ro.status = 'active' and coalesce(ro.access_rank, ro.rank) >= 4 and (ur.expires_at is null or ur.expires_at > now()) order by coalesce(ro.access_rank, ro.rank), ur.user_id limit 1;
  if v_op is null then raise exception 's2292 setup: no reviewer of rank 4'; end if;
  if v_cur is not null then
    perform set_config('request.jwt.claims', json_build_object('sub', v_cur, 'role', 'authenticated')::text, true);
    begin perform security.layer4_course_not_international_inbox_decide_v1(it[4]::text, 'accept', null, 'rank 3'); raise exception '(f) a decision of rank 3 was not refused'; exception when insufficient_privilege then null; end;
  end if;
  perform set_config('request.jwt.claims', json_build_object('sub', v_op, 'role', 'authenticated')::text, true);
  d := security.course_not_international_conflicts_v1(it[4]); n := jsonb_array_length(d);
  if n < 1 or security.course_not_international_conflicts_v1(it[1]) @> '[{"Field": "Fee"}]'::jsonb then raise exception '(f) the live values against the words: page case %, country case %', d, security.course_not_international_conflicts_v1(it[1]); end if;

  -- (g) while the items are open
  d := security.layer4_inbox_hook_call_v1('security.layer4_course_not_international_inbox_page_v1', jsonb_build_object('provider_id', gp), null);
  if d ? 'error' or jsonb_array_length(d->'items') <> 3 or d->'items'->0->>'why' not like '%India%Nepal%' then raise exception '(g) the page of the Inbox: %', d; end if;
  d := security.layer4_inbox_hook_call_v1('security.layer4_course_not_international_inbox_detail_v1', null, it[4]::text);
  if d ? 'error' or jsonb_array_length(d->'sections') <> 4 or jsonb_array_length(d->'actions') <> 2 then raise exception '(g) the detail of the Inbox: %', d; end if;
  if (security.layer4_course_not_international_inbox_counts_v1()->>'n')::int <> 7 or not security.layer4_inbox_hooks_v1()->'kinds'->'course_not_international' ? 'choices'
     or security.layer4_inbox_hook_counts_v1(security.layer4_inbox_hooks_v1(), 'course_not_international')->'items'->0->>'n' <> '7' then raise exception '(g) the Inbox does not count or name the kind'; end if;
  if v_kinds is distinct from (select md5(string_agg(h::text, '|' order by h.kind)) from pipeline.layer4_inbox_kind_hooks h where h.kind <> 'course_not_international') then raise exception '(g) another Inbox kind changed'; end if;
  out := out || 'g the Inbox lists, counts and shows the items through its own hooks'::text;

  d := security.layer4_course_not_international_inbox_decide_v1(it[1]::text, 'accept', null, 'rolled-back test');
  d := security.layer4_course_not_international_inbox_decide_v1(it[4]::text, 'accept', null, 'rolled-back test');
  if not (d->>'ok')::boolean or d->>'returns' not like '%stay until they are withdrawn%' then raise exception '(f) accept: %', d; end if;
  d := security.layer4_course_not_international_inbox_decide_v1(it[5]::text, 'reject', null, 'rolled-back test');
  if (security.layer4_course_not_international_inbox_decide_v1(it[5]::text, 'accept', null, 'again')->>'ok')::boolean then raise exception '(f) a settled item was decided again'; end if;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true); perform set_config('request.jwt.claim.role', '', true);
  r := security.course_not_international_open_v1(gp, array[g[1]], 'rolled-back test s2292');
  if r->'courses'->0->>'outcome' <> 'already decided on the same words' then raise exception '(f) an accepted item opened again: %', r; end if;
  select i.course_id into v_fx from pipeline.course_not_international_items i where i.id = it[5];
  r := security.course_not_international_open_v1((select c.provider_id from catalogue.courses c where c.id = v_fx), array[v_fx], 'rolled-back test s2292');
  if r->'courses'->0->>'outcome' <> 'already decided on the same words' then raise exception '(f) a rejected item opened again: %', r; end if;
  r := security.course_not_international_release_v1(array[it[1], it[5]], 'rolled-back test s2292');
  if not (r->'items'->0->>'released')::boolean or (r->'items'->1->>'released')::boolean then raise exception '(f) release: %', r; end if;
  if (security.course_not_international_open_v1(gp, array[g[1]], 'rolled-back test s2292')->>'opened')::int <> 1 then raise exception '(f) a released item cannot open again'; end if;
  out := out || format('f decided by a person of rank 4 only; %s kinds of live value listed against the words of the first page case; the same words do not open again; release works', n);

  -- (d) after everything above
  select md5(concat_ws('#',
    (select string_agg(t::text, '|' order by t.id) from catalogue.course_fees t where t.course_id = any (al)), (select string_agg(t::text, '|' order by t.id) from catalogue.course_english_requirements t where t.course_id = any (al)),
    (select string_agg(t::text, '|' order by t.id) from catalogue.course_intakes t where t.course_id = any (al)), (select string_agg(t::text, '|' order by t.id) from catalogue.course_entry_requirements t where t.course_id = any (al)),
    (select string_agg(t::text, '|' order by t.id) from catalogue.provider_entry_matrix t where t.provider_id = gp), (select string_agg(t::text, '|' order by t.id) from catalogue.course_links t where t.course_id = any (al)),
    (select string_agg(t::text, '|' order by t.course_id) from pipeline.coverage_course_pages t where t.course_id = any (al)), (select string_agg(t.id || t.lifecycle_status, '|' order by t.id) from catalogue.courses t where t.id = any (al)))) into v_after;
  if v_after is distinct from v_before then raise exception '(d) a value, link, page or status changed'; end if;
  out := out || 'd no fee, English, start, entry row, link, page or status changed'::text;
  -- the whole university at once, read only
  v_t0 := clock_timestamp(); r := security.course_not_international_read_v1(gp, null);
  out := out || format('whole university: %s courses read, %s with words, %s ms', jsonb_array_length(r->'courses'), (select count(*) from jsonb_array_elements(r->'courses') y where y.value->'statements' <> '[]'::jsonb), round(extract(epoch from clock_timestamp() - v_t0) * 1000));

  raise exception 'CF-DBTEST-PASSED s2292_not_for_international_statement: %', array_to_string(out, '; ');
end $t$;
