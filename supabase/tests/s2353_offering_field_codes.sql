-- Guards: CF-247 s2353 PageCodes-LabelByPrintedText (COORD-S1 release 621). Run after its own migration, then rolled back. The universities are picked at run time from live rows, as in s2178. No university,
-- address, course code, amount or year is written here.
--   (p) on live rows, two universities with the most copies read: every copy's record holds the codes of both readings; the courses absent now are the courses absent by the text reading alone less those whose code
--       only the field reading has; never one more; a copy without a field reading is named and holds the reading, and nothing is opened.
--   Fixture on the first university: one clone of one of its copies, whose text reading has every code but those of four courses without a value of the year:
--   (a) without a field reading, and with one of other bytes or a failed one: incomplete, the copy is named, no item;
--   (b) with a field reading that has the codes of three of the four, one each in its codes, its label list and its single code, one of them with a small letter: complete, exactly the fourth course gets an item;
--   (d) the fourth course is bound to an older copy of the same address, whose readings have its code: no course is absent, its item is superseded;
--   (c) a code of a course with a value of the year that only the field reading has: still complete; without it: incomplete, as before.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_yr int := security.d74_reporting_year_v1(); v_t0 timestamptz := clock_timestamp(); v_say text := '';
  pv uuid[]; pfx text[]; p uuid; i int; r jsonb; src pipeline.evidence_artifacts; rj pipeline.reader_job_results; fx uuid; fx_url text; rd pipeline.course_offering_readings;
  adm text[]; keep text[]; drop4 uuid[]; dcodes text[]; three text[]; v_adm1 text; v_old int; v_new int; v_nof int; v_dif int; v_old_copy uuid;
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
  if coalesce(cardinality(pv), 0) < 1 then raise exception 's2353 setup: no university with copies read by the container in three days'; end if;

  -- (p)
  for i in 1 .. cardinality(pv) loop
    perform security.reader_rule_set_v1('provider', pv[i], 'all', 'offering_index_sources', jsonb_build_array(pfx[i] || '*'), 's2353 rolled-back proof');
    r := security.course_offering_read_v1(pv[i]);
    select x.* into rd from pipeline.course_offering_readings x where x.id = (r ->> 'reading_id')::bigint;
    with c as materialized (select (z ->> 'evidence_id')::uuid e, array(select jsonb_array_elements_text(z -> 'codes')) t, array(select jsonb_array_elements_text(z -> 'field_codes')) f,
                                   (z ->> 'evidence_id') = any (select jsonb_array_elements_text(r -> 'copies_without_field_reading')) nof, z ->> 'status' = 'ok' and coalesce((z ->> 'not_truncated')::boolean, false) and coalesce((z ->> 'fresh')::boolean, false) used
                              from jsonb_array_elements(rd.copies) z),
    t as (select array(select distinct k from c, unnest(c.t) k where c.used) a, array(select distinct k from c, unnest(c.t || c.f) k where c.used) b),
    co as (select x.id, array_agg(distinct upper(btrim(g.registration_code))) regs from catalogue.courses x join catalogue.course_registrations g on g.course_id = x.id and g.status = 'active' and lower(g.scheme) = 'cricos' and coalesce(btrim(g.registration_code), '') <> ''
            where x.provider_id = pv[i] and x.lifecycle_status = 'active' group by x.id)
    select (select count(*) from co, t where not co.regs && t.a), (select count(*) from co, t where not co.regs && t.b), (select count(*) from co, t where not co.regs && t.a and co.regs && t.b),
           (select count(*) from c where c.nof) into v_old, v_new, v_dif, v_nof;
    if v_new <> (r ->> 'courses_absent')::int or v_old - v_new <> v_dif or v_new > v_old then raise exception '(p) absent: % by the text reading, % by both, the route says %', v_old, v_new, r ->> 'courses_absent'; end if;
    if v_nof > 0 and (r ->> 'state' is distinct from 'incomplete' or position('has no field reading' in (r ->> 'incomplete')) = 0) then raise exception '(p) % copies without a field reading do not hold it: %', v_nof, r ->> 'state'; end if;
    if r ->> 'state' <> 'complete' and (r ->> 'items_opened')::int <> 0 then raise exception '(p) an incomplete reading opened items'; end if;
    v_say := v_say || format('%s%s of %s courses absent by the text reading alone on the copies that both readings cover, %s by both, %s of %s copies without a field reading, %s', case when i > 1 then '; ' else '' end, v_old, r ->> 'courses_registered', v_new, v_nof, r ->> 'copies', r ->> 'state');
  end loop;
  p := pv[1];

  -- fixture: one clone of one of its read copies, with its own container reading
  select e.* into src from pipeline.evidence_artifacts e join pipeline.reader_job_results r2 on r2.evidence_id = e.id and r2.route = 'page_text_v1' and r2.status = 'ok'
   where e.valid_to is null and left(e.source_url, length(pfx[1])) = pfx[1] order by e.created_at desc, e.id limit 1;
  select r2.* into rj from pipeline.reader_job_results r2 where r2.evidence_id = src.id and r2.route = 'page_text_v1' and r2.status = 'ok' order by r2.recorded_at desc limit 1;
  fx_url := src.source_url || case when position('?' in src.source_url) > 0 then '&' else '?' end || 's2353-fixture=' || gen_random_uuid();
  insert into pipeline.evidence_artifacts (entity_id, source_id, evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata)
  values (src.entity_id, src.source_id, src.evidence_type, fx_url, src.storage_path, src.content_hash, src.mime_type, now(), '{"s2353_fixture": true}')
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
  perform security.reader_rule_set_v1('provider', p, 'all', 'offering_index_sources', jsonb_build_array(fx_url), 's2353 rolled-back test');
  select array_agg(z.k order by z.id) into three from (select g.course_id id, min(upper(btrim(g.registration_code))) k from catalogue.course_registrations g where g.course_id = any (drop4[1:3]) and g.status = 'active' and lower(g.scheme) = 'cricos' group by 1) z;

  -- (a)
  r := security.course_offering_read_v1(p);
  if r ->> 'state' <> 'incomplete' or r -> 'copies_without_field_reading' <> jsonb_build_array(fx) or (r ->> 'items_opened')::int <> 0 then raise exception '(a) no field reading: %', r; end if;
  insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, evidence_sha256)
  values (fx, 'fields_v1', 's2353-test', rj.job_id, 'ok', jsonb_build_object('ok', true, 'cricos_codes', to_jsonb(three)), repeat('0', 64));
  r := security.course_offering_read_v1(p);
  if r ->> 'state' <> 'incomplete' or r -> 'copies_without_field_reading' <> jsonb_build_array(fx) then raise exception '(a) a field reading of other bytes counts: %', r; end if;
  update pipeline.reader_job_results x set evidence_sha256 = src.content_hash, status = 'failed' where x.evidence_id = fx and x.route = 'fields_v1';
  r := security.course_offering_read_v1(p);
  if r ->> 'state' <> 'incomplete' or r -> 'copies_without_field_reading' <> jsonb_build_array(fx) then raise exception '(a) a failed field reading counts: %', r; end if;

  -- (b)
  update pipeline.reader_job_results x set status = 'ok', output = jsonb_build_object('ok', true, 'cricos_codes', jsonb_build_array(lower(three[1])), 'cricos_label_list', jsonb_build_array(three[2]), 'cricos', three[3]) where x.evidence_id = fx and x.route = 'fields_v1';
  r := security.course_offering_read_v1(p);
  if r ->> 'state' <> 'complete' or (r ->> 'items_opened')::int <> 1 or jsonb_array_length(r -> 'copies_without_field_reading') <> 0
     or not exists (select 1 from pipeline.course_offering_items oi where oi.reading_id = (r ->> 'reading_id')::bigint and oi.course_id = drop4[4] and oi.status = 'open')
     or not (select x.copies -> 0 -> 'field_codes' @> to_jsonb(three) from pipeline.course_offering_readings x where x.id = (r ->> 'reading_id')::bigint) then raise exception '(b) both readings: %', r; end if;

  -- (c)
  if coalesce(cardinality(adm), 0) > 0 then
    select k into v_adm1 from unnest(adm) k where (select count(*) from catalogue.course_registrations g join catalogue.courses c on c.id = g.course_id and c.provider_id = p and c.lifecycle_status = 'active' where g.status = 'active' and upper(btrim(g.registration_code)) = k) = 1
       and (select count(distinct upper(btrim(h.registration_code))) from catalogue.course_registrations g join catalogue.course_registrations h on h.course_id = g.course_id and h.status = 'active' and lower(h.scheme) = 'cricos' where g.status = 'active' and upper(btrim(g.registration_code)) = k) = 1 order by k limit 1;
    if v_adm1 is null then raise exception 's2353 setup: no code of one course with a value of the year'; end if;
    update pipeline.reader_job_results x set output = jsonb_set(x.output, '{codes}', (select jsonb_agg(e) from jsonb_array_elements(x.output -> 'codes') e where e ->> 'code' <> v_adm1)) where x.evidence_id = fx and x.route = 'page_text_v1';
    r := security.course_offering_read_v1(p);
    if r ->> 'state' <> 'incomplete' or jsonb_array_length(r -> 'missing_admitted') <> 1 then raise exception '(c) a course with a value that neither reading has: %', r; end if;
    update pipeline.reader_job_results x set output = jsonb_set(x.output, '{cricos_codes}', x.output -> 'cricos_codes' || to_jsonb(v_adm1)) where x.evidence_id = fx and x.route = 'fields_v1';
    r := security.course_offering_read_v1(p);
    if r ->> 'state' <> 'complete' or (r ->> 'items_opened')::int <> 0 then raise exception '(c) a course with a value that only the field reading has: %', r; end if;
  end if;

  -- (d)
  insert into pipeline.evidence_artifacts (entity_id, source_id, evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, created_at, metadata)
  values (src.entity_id, src.source_id, src.evidence_type, fx_url, src.storage_path, src.content_hash, src.mime_type, now() - interval '9 days', now() - interval '9 days', '{"s2353_fixture": true}') returning id into v_old_copy;
  insert into pipeline.reader_job_results (evidence_id, route, reader_version, job_id, status, output, evidence_sha256)
  values (v_old_copy, 'page_text_v1', rj.reader_version, rj.job_id, 'ok', '{"ok": true, "codes_status": "no_code", "text_truncated": false, "codes": []}'::jsonb, src.content_hash),
         (v_old_copy, 'fields_v1', 's2353-test', rj.job_id, 'ok', jsonb_build_object('ok', true, 'cricos_codes', (select jsonb_agg(distinct upper(btrim(g.registration_code))) from catalogue.course_registrations g where g.course_id = drop4[4] and g.status = 'active' and lower(g.scheme) = 'cricos')), src.content_hash);
  r := security.course_offering_read_v1(p);
  if (r ->> 'courses_absent')::int <> 1 or (r ->> 'copies')::int <> 1 then raise exception '(d) an older copy that no course is bound to counts: %', r; end if;
  insert into pipeline.coverage_course_pages as b (course_id, provider_id, evidence_id, url, status, basis) values (drop4[4], p, v_old_copy, fx_url, 'bound', 'manual')  -- a page set by hand: the made-up copy has no text for the binding checks
    on conflict (course_id) do update set evidence_id = excluded.evidence_id, url = excluded.url, status = excluded.status, basis = excluded.basis;
  if not exists (select 1 from pipeline.coverage_course_pages b where b.course_id = drop4[4] and b.status = 'bound' and b.evidence_id = v_old_copy) then raise exception 's2353 setup: the older copy is not bound'; end if;
  r := security.course_offering_read_v1(p);
  if r ->> 'state' <> 'complete' or (r ->> 'courses_absent')::int <> 0 or (r ->> 'copies')::int <> 2 or (r ->> 'items_opened')::int <> 0 or exists (select 1 from pipeline.course_offering_items oi where oi.course_id = drop4[4] and oi.status = 'open') then raise exception '(d) the copy a course is bound to: %', r; end if;
  raise exception 'CF-DBTEST-PASSED s2353: %; without a field reading of the same bytes nothing is opened; three codes that only the field reading has open no item, the fourth course gets one; a value of the year is not contradicted; the copy a course is bound to at the same address counts, any other older copy does not; % s', v_say, round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
