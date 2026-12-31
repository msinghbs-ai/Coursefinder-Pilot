-- CF-247 s2179 (COORD-S1 release 162 item 2 with releases 174 §2 and 175): s2178's cases with the index rows written from the container and read
-- back, freshness by digest, and the outcome as a course-level absence row of a registered class, rolled back. The universities
-- are picked at run time from live rows: the two with the most open stored copies the reader container read in the last three days (page_text_v1,
-- codes read). No university, address, course code, amount or year is written here.
--   (p) proof on live rows: each picked university's reader rule all.offering_index_sources is set (inside the transaction) to the address under
--       which most of those copies sit, with a trailing *; the reading is reported (state, codes, copies, registered courses absent, absent with a
--       value of the year, items opened). An incomplete reading opens no items.
--   (a) a request with API claims and no service role is refused (42501).
--   (b) an address off the university's own site is refused and opens nothing (no_index).
--   Fixture on the first university: one clone of one of its copies, with a container reading whose codes are every code of its courses with a
--   value of the year and every other code but four:
--   (c) the reading is complete and opens exactly four items, each with the copy id, the set digest and the reporting year; a second reading
--       opens none.
--   (d) an open item whose code enters the set is superseded.
--   (e) a code of a course with a value of the year leaves the set: the reading is incomplete, names the course and opens nothing.
--   (f) a decision needs a signed-in reviewer (rank 4): no claims and a rank 3 user are refused.
--   (g) accept and reject by a rank 4 reviewer; one event each; a settled item cannot be decided again.
--   (h) the coverage build shows the accepted course as not_offered_year and the open one as not_offered_pending, and every admitted value stays
--       admitted.
--   (i) release reverses an accept; a rejected item is not released.
--   (j) each item keeps one absence row (field offering): open -> not_offered_pending, accepted -> not_offered_year, rejected, superseded and
--       released -> resolved; the fixture copy's index row is written from the container result (index_version 2).
--   (k) an index row whose digest differs from the stored copy marks the reading incomplete.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare
  v_yr int := security.d74_reporting_year_v1();
  pv uuid[]; pfx text[]; p uuid; i int; x jsonb; r jsonb; proof text[] := '{}';
  src pipeline.evidence_artifacts; rj pipeline.reader_job_results; fx uuid; fx_url text;
  adm text[]; keep text[]; drop4 uuid[]; dcodes text[]; it bigint[]; n int; v_op uuid; v_cur uuid; d jsonb; ev0 bigint;
  out text[] := '{}';
begin
  -- pick
  with c as materialized (
    select e.id, lower(substring(e.source_url from '^https?://(?:www[.])?([^/?#:]+)')) host, substring(e.source_url from '^(https?://[^/]+/[^/?#]+/)') pfx
      from pipeline.evidence_artifacts e
      join pipeline.reader_job_results rr on rr.evidence_id = e.id and rr.route = 'page_text_v1' and rr.status = 'ok' and rr.output->>'codes_status' = 'read'
     where e.valid_to is null and e.created_at > now() - interval '3 days'),
  h as (select c.host, count(distinct c.id) n, (select c2.pfx from c c2 where c2.host = c.host and c2.pfx is not null group by c2.pfx order by count(*) desc, c2.pfx limit 1) pfx
          from c group by c.host),
  z as (select pr.id pid, h.n, h.pfx from h
          join catalogue.providers pr on lower(substring(pr.website from '^https?://(?:www[.])?([^/?#:]+)')) = h.host
         where h.pfx is not null
           and exists (select 1 from catalogue.courses co join catalogue.course_registrations g on g.course_id = co.id and g.status = 'active' and lower(g.scheme) = 'cricos'
                        where co.provider_id = pr.id and co.lifecycle_status = 'active')
         order by h.n desc, pr.id limit 2)
  select array_agg(z.pid order by z.n desc, z.pid), array_agg(z.pfx order by z.n desc, z.pid) into pv, pfx from z;
  if coalesce(cardinality(pv), 0) < 1 then raise exception 'test setup: no university with copies read by the container in three days'; end if;

  -- (p) proof on live rows
  for i in 1 .. cardinality(pv) loop
    perform security.reader_rule_set_v1('provider', pv[i], 'all', 'offering_index_sources', jsonb_build_array(pfx[i] || '*'), 's2179 rolled-back proof (release 165)');
    r := security.course_offering_read_v1(pv[i]);
    if (r->>'state') = 'incomplete' and (r->>'items_opened')::int <> 0 then raise exception '(p) an incomplete reading opened items: %', r; end if;
    proof := proof || format('%s: %s, %s codes from %s copies under %s*, %s of %s registered courses absent, %s with a value of %s, items %s',
      (select coalesce(pr.display_name, pr.canonical_name) from catalogue.providers pr where pr.id = pv[i]), r->>'state', r->>'codes', r->>'copies', pfx[i],
      r->>'courses_absent', r->>'courses_registered',
      jsonb_array_length(coalesce(r->'missing_admitted', '[]'::jsonb)), v_yr, r->>'items_opened');
  end loop;
  out := array_append(out, 'p proof on live rows: ' || array_to_string(proof, ' | '));
  p := pv[1];
  -- the proof's own items (if a reading was complete) are left as they are; the fixture below uses its own copy and reading

  -- (a) API claims without the service role
  perform set_config('request.jwt.claims', json_build_object('role', 'authenticated')::text, true);
  begin perform security.course_offering_read_v1(p); raise exception '(a) an authenticated caller was not refused';
  exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.role', '', true);
  out := array_append(out, 'a API claims without the service role refused');

  -- (b) an address off the university's own site
  perform security.reader_rule_set_v1('provider', p, 'all', 'offering_index_sources', '["https://s2179-not-the-university.invalid/courses"]'::jsonb, 's2179 rolled-back test (b)');
  r := security.course_offering_read_v1(p);
  if r->>'state' <> 'no_index' or (r->>'items_opened')::int <> 0 or r->'sources'->0->>'result' not like 'refused%' then raise exception '(b) an off-site address was not refused: %', r; end if;
  out := array_append(out, 'b an address off the university''s own site is refused (no_index, nothing opened)');

  -- fixture: one clone of one of its read copies, with its own container reading
  select e.* into src from pipeline.evidence_artifacts e join pipeline.reader_job_results r2 on r2.evidence_id = e.id and r2.route = 'page_text_v1' and r2.status = 'ok'
   where e.valid_to is null and left(e.source_url, length(pfx[1])) = pfx[1] order by e.created_at desc, e.id limit 1;
  select r2.* into rj from pipeline.reader_job_results r2 where r2.evidence_id = src.id and r2.route = 'page_text_v1' and r2.status = 'ok' order by r2.recorded_at desc limit 1;
  fx_url := src.source_url || case when position('?' in src.source_url) > 0 then '&' else '?' end || 's2179-fixture=' || gen_random_uuid();
  insert into pipeline.evidence_artifacts (entity_id, source_id, evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata)
  values (src.entity_id, src.source_id, src.evidence_type, fx_url, src.storage_path, src.content_hash, src.mime_type, now(), '{"s2179_fixture": true}')
  returning id into fx;
  -- codes of courses with a value of the year; four courses without one are left out
  select coalesce(array_agg(distinct upper(btrim(g.registration_code))), '{}') into adm
    from catalogue.courses c join catalogue.course_registrations g on g.course_id = c.id and g.status = 'active' and lower(g.scheme) = 'cricos'
   where c.provider_id = p and c.lifecycle_status = 'active'
     and (exists (select 1 from catalogue.course_fees f where f.course_id = c.id and f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.audience = 'international' and f.fee_year = v_yr)
          or exists (select 1 from catalogue.course_intakes t where t.course_id = c.id and coalesce(t.status, 'active') = 'active' and t.intake_year = v_yr and t.start_date is not null));
  select array_agg(z.id order by z.id) into drop4 from (
    select c.id from catalogue.courses c join catalogue.course_registrations g on g.course_id = c.id and g.status = 'active' and lower(g.scheme) = 'cricos'
     where c.provider_id = p and c.lifecycle_status = 'active'
       and not exists (select 1 from catalogue.course_fees f where f.course_id = c.id and f.status = 'active' and f.fee_type = 'provider_current_tuition' and f.audience = 'international' and f.fee_year = v_yr)
       and not exists (select 1 from catalogue.course_intakes t where t.course_id = c.id and coalesce(t.status, 'active') = 'active' and t.intake_year = v_yr and t.start_date is not null)
       and not exists (select 1 from pipeline.course_offering_items oi where oi.course_id = c.id and oi.status in ('open', 'accepted'))
     group by c.id having not array_agg(upper(btrim(g.registration_code))) && adm order by c.id limit 4) z;
  if coalesce(cardinality(drop4), 0) <> 4 then raise exception 'test setup: fewer than four courses without a value of the year'; end if;
  select coalesce(array_agg(distinct upper(btrim(g.registration_code))), '{}') into dcodes from catalogue.course_registrations g where g.course_id = any (drop4) and g.status = 'active' and lower(g.scheme) = 'cricos';
  select coalesce(array_agg(distinct upper(btrim(g.registration_code))), '{}') into keep
    from catalogue.courses c join catalogue.course_registrations g on g.course_id = c.id and g.status = 'active' and lower(g.scheme) = 'cricos'
   where c.provider_id = p and c.lifecycle_status = 'active' and not (c.id = any (drop4)) and not (upper(btrim(g.registration_code)) = any (dcodes));
  insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, evidence_sha256)
  values (fx, 'page_text_v1', rj.reader_version, rj.job_id, 'ok',
          jsonb_build_object('ok', true, 'codes_status', 'read', 'text_truncated', false,
                             'codes', (select jsonb_agg(jsonb_build_object('code', k, 'kind', 'cricos', 'quote', 'CRICOS ' || k)) from unnest(keep) k)),
          src.content_hash);
  -- CF-247 s2353: the route asks for the field reading of the same bytes too; here it has no code of its own
  insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, evidence_sha256)
  values (fx, 'fields_v1', 's2353-no-code', rj.job_id, 'ok', '{"ok": true, "cricos_codes": []}'::jsonb, src.content_hash);
  perform security.reader_rule_set_v1('provider', p, 'all', 'offering_index_sources', jsonb_build_array(fx_url), 's2179 rolled-back test (c)');

  -- (c) complete: exactly four items with the copy, digest and year; a second reading opens none
  r := security.course_offering_read_v1(p);
  select array_agg(oi.id order by oi.course_id) into it from pipeline.course_offering_items oi where oi.reading_id = (r->>'reading_id')::bigint;
  if r->>'state' <> 'complete' or (r->>'items_opened')::int <> 4 or coalesce(cardinality(it), 0) <> 4
     or exists (select 1 from pipeline.course_offering_items oi where oi.id = any (it) and (oi.copy_ids <> array[fx] or oi.set_digest is distinct from r->>'set_digest'
                  or oi.reporting_year <> v_yr or oi.status <> 'open' or not (oi.course_id = any (drop4))))
     or not exists (select 1 from pipeline.admin_control_events a where a.action = 'course_offering_read' and a.detail->>'reading_id' = r->>'reading_id') then
    raise exception '(c) the complete reading did not open the four items: %', r; end if;
  r := security.course_offering_read_v1(p);
  if (r->>'items_opened')::int <> 0 then raise exception '(c) a second reading opened items again: %', r; end if;
  if (select count(*) from pipeline.course_field_absence a join pipeline.course_offering_items oi on oi.id = a.item_id
       where oi.id = any (it) and a.field = 'offering' and a.absence_class = 'not_offered_pending' and a.resolved_at is null and a.reporting_year = v_yr and a.evidence_id = fx) <> 4
     or not exists (select 1 from pipeline.page_cricos_index k where k.evidence_id = fx and k.index_version = 2 and k.not_truncated and k.evidence_sha256 = src.content_hash) then
    raise exception '(j) the open items have no not_offered_pending absence rows or the index row was not written'; end if;
  out := array_append(out, 'c a complete reading opens one item per absent course (copy, digest, year); a second reading opens none');

  -- (d) the first item's code enters the set: superseded
  update pipeline.reader_job_results set output = jsonb_set(output, '{codes}', output->'codes' || (select jsonb_agg(jsonb_build_object('code', upper(btrim(g.registration_code)), 'kind', 'cricos', 'quote', 'x'))
            from catalogue.course_registrations g join pipeline.course_offering_items oi on oi.course_id = g.course_id where oi.id = it[1] and g.status = 'active' and lower(g.scheme) = 'cricos'))
   where evidence_id = fx and route = 'page_text_v1';
  r := security.course_offering_read_v1(p);
  if (r->>'items_superseded')::int <> 1 or (select status from pipeline.course_offering_items where id = it[1]) <> 'superseded' then raise exception '(d) the item in the set was not superseded: %', r; end if;
  if exists (select 1 from pipeline.course_field_absence a where a.item_id = it[1] and a.field = 'offering' and a.resolved_at is null) then raise exception '(j) a superseded item kept its absence row'; end if;
  out := array_append(out, 'd an open item whose code enters the set is superseded');

  -- (e) the guard: a code of a course with a value of the year leaves the set
  if cardinality(adm) > 0 then
    update pipeline.reader_job_results set output = jsonb_set(output, '{codes}', (select coalesce(jsonb_agg(c), '[]'::jsonb) from jsonb_array_elements(output->'codes') c where c->>'code' <> adm[1]))
     where evidence_id = fx and route = 'page_text_v1';
    select count(*) into n from pipeline.course_offering_items;
    r := security.course_offering_read_v1(p);
    if r->>'state' <> 'incomplete' or (r->>'items_opened')::int <> 0 or jsonb_array_length(r->'missing_admitted') < 1 or (select count(*) from pipeline.course_offering_items) <> n
       or not exists (select 1 from jsonb_array_elements(r->'missing_admitted') m where m->'codes' ? adm[1]) then
      raise exception '(e) the incomplete-index guard did not hold: %', r; end if;
    out := array_append(out, 'e a course with a value of the year missing from the set marks the reading incomplete; nothing opened');
  else
    out := array_append(out, 'e (no course of the university holds a value of the year: guard case not reachable on this pick)');
  end if;

  -- (f) decisions are made by people of rank 4 or above
  begin perform security.layer4_course_offering_inbox_decide_v1(it[2]::text, 'accept', null, 'no claims'); raise exception '(f) a decision without a signed-in user was not refused';
  exception when insufficient_privilege then null; end;
  select ur.user_id into v_cur from security.user_roles ur join security.roles ro on ro.code = ur.role_code
   where ro.status = 'active' and coalesce(ro.access_rank, ro.rank) = 3 and (ur.expires_at is null or ur.expires_at > now()) order by ur.user_id limit 1;
  select ur.user_id into v_op from security.user_roles ur join security.roles ro on ro.code = ur.role_code
   where ro.status = 'active' and coalesce(ro.access_rank, ro.rank) = 4 and (ur.expires_at is null or ur.expires_at > now()) order by ur.user_id limit 1;
  if v_op is null then raise exception 'test setup: no rank 4 reviewer'; end if;
  if v_cur is not null then
    perform set_config('request.jwt.claims', json_build_object('sub', v_cur, 'role', 'authenticated')::text, true);
    begin perform security.layer4_course_offering_inbox_decide_v1(it[2]::text, 'accept', null, 'rank 3'); raise exception '(f) a rank 3 decision was not refused';
    exception when insufficient_privilege then null; end;
  end if;
  out := array_append(out, 'f a decision needs a signed-in reviewer of rank 4');

  -- (g) accept and reject; one event each; no second decision
  perform set_config('request.jwt.claims', json_build_object('sub', v_op, 'role', 'authenticated')::text, true);
  select coalesce(max(id), 0) into ev0 from pipeline.admin_control_events;
  d := security.layer4_course_offering_inbox_decide_v1(it[2]::text, 'accept', null, 's2179 test accept');
  if not (d->>'ok')::boolean or (select status from pipeline.course_offering_items where id = it[2]) <> 'accepted' then raise exception '(g) accept: %', d; end if;
  d := security.layer4_course_offering_inbox_decide_v1(it[3]::text, 'reject', null, 's2179 test reject');
  if not (d->>'ok')::boolean or (select status from pipeline.course_offering_items where id = it[3]) <> 'rejected' then raise exception '(g) reject: %', d; end if;
  if (select count(*) from pipeline.admin_control_events a where a.id > ev0 and a.action = 'inbox_decide' and a.target like 'course_offering_year:%') <> 2 then raise exception '(g) not one event per decision'; end if;
  d := security.layer4_course_offering_inbox_decide_v1(it[2]::text, 'reject', null, 'again');
  if (d->>'ok')::boolean then raise exception '(g) a settled item was decided again: %', d; end if;
  if (security.layer4_course_offering_inbox_counts_v1()->>'n')::int < 1 or security.layer4_course_offering_inbox_detail_v1(it[4]::text) is null
     or jsonb_array_length(security.layer4_course_offering_inbox_page_v1(jsonb_build_object('provider_id', p))->'items') < 1 then raise exception '(g) the Inbox hooks do not list the open item'; end if;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true); perform set_config('request.jwt.claim.role', '', true);
  if not exists (select 1 from pipeline.course_field_absence a where a.item_id = it[2] and a.field = 'offering' and a.absence_class = 'not_offered_year' and a.resolved_at is null)
     or exists (select 1 from pipeline.course_field_absence a where a.item_id = it[3] and a.field = 'offering' and a.resolved_at is null) then
    raise exception '(j) accept or reject did not move the absence row'; end if;
  out := array_append(out, 'g accept and reject by a rank 4 reviewer, one event each; a settled item is not decided again; the Inbox hooks list the open item');

  -- (h) coverage: the build takes the marked provider first (the other marks are set aside inside this rolled-back transaction)
  delete from pipeline.course_coverage_marks where provider_id <> p;  -- test only: rolled back
  if not exists (select 1 from pipeline.course_coverage_marks where provider_id = p) then insert into pipeline.course_coverage_marks (provider_id, source) values (p, 's2179 test'); end if;
  perform security.course_coverage_build_v1();
  if exists (select 1 from pipeline.course_attribute_coverage v join pipeline.course_offering_items oi on oi.course_id = v.course_id
              where oi.id = it[2] and v.state not in ('admitted', 'not_offered_year', 'missing_l1')) then raise exception '(h) the accepted course shows a gap'; end if;
  if not exists (select 1 from pipeline.course_attribute_coverage v join pipeline.course_offering_items oi on oi.course_id = v.course_id where oi.id = it[2] and v.state = 'not_offered_year')
     or not exists (select 1 from pipeline.course_attribute_coverage v join pipeline.course_offering_items oi on oi.course_id = v.course_id where oi.id = it[4] and v.state = 'not_offered_pending')
     or exists (select 1 from pipeline.course_attribute_coverage v join pipeline.course_offering_items oi on oi.course_id = v.course_id where oi.id = it[3] and v.state in ('not_offered_year', 'not_offered_pending')) then
    raise exception '(h) the coverage states are not shown'; end if;
  out := array_append(out, 'h coverage shows not_offered_year (accepted) and not_offered_pending (open); a rejected course stays a gap');

  -- (i) release
  r := security.course_offering_outcome_release_v1(array[it[2], it[3]], 's2179 test release');
  if (select status from pipeline.course_offering_items where id = it[2]) <> 'released' or (select status from pipeline.course_offering_items where id = it[3]) <> 'rejected'
     or (r->'items'->1->>'released')::boolean then raise exception '(i) release: %', r; end if;
  if exists (select 1 from pipeline.course_field_absence a where a.item_id = it[2] and a.field = 'offering' and a.resolved_at is null) then raise exception '(j) a released item kept its absence row'; end if;
  out := array_append(out, 'i release reverses an accept; a rejected item is not released');
  out := array_append(out, 'j each item keeps one absence row of a registered class: pending, then not_offered_year, resolved on reject, supersede and release; the index row is written from the container');

  -- (k) an index row whose digest differs from the stored copy
  update pipeline.reader_job_results set evidence_sha256 = 's2179-not-the-copy' where evidence_id = fx and route = 'page_text_v1';
  r := security.course_offering_read_v1(p);
  if r->>'state' <> 'incomplete' or (r->>'items_opened')::int <> 0 or not exists (select 1 from jsonb_array_elements_text(r->'incomplete') m where m like '%digest differs%') then
    raise exception '(k) a digest mismatch did not mark the reading incomplete: %', r; end if;
  out := array_append(out, 'k an index row whose digest differs from the stored copy marks the reading incomplete');

  raise exception 'CF-DBTEST-PASSED s2179_offering_absence: % checks: %', cardinality(out), array_to_string(out, '; ');
end $t$;
