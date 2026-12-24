-- CF-247 s2178 Untether-Core (COORD-S1 release 162 item 2, as answered by release 164 §2 and ordered by releases 165 and 173 §3; UniScout
-- "university and offering registration", UNTETHER-01 §4 CORE; Platform Admin approval 21 Dec 2026 22:26, "Two-day marathon"): a course
-- registered on CRICOS that is absent from its university's own course index for the reporting year gets a recorded outcome, through a person.
--   * Configuration: reader rule all.offering_index_sources (per university): the university's own index pages as full addresses; an address
--     ending in "*" names every open stored copy under that address (a captured set of the university's own course pages). An address not on the
--     university's own site is refused. Nothing university-specific is in code.
--   * security.course_offering_read_v1(p_provider_id): COORD-S1 (a direct database session with no API claims) or the service role. It takes the
--     newest open stored copy of each address (every open copy under a "*" address) and the code set the reader container read from it (route
--     page_text_v1, output codes of kind cricos, with their quotes). No page text is parsed in the database. The reading is recorded with each
--     copy id, the set digest and the reporting year (security.d74_reporting_year_v1) in pipeline.course_offering_readings.
--       - Incomplete-index guard (release 164 §2, generic, no setting): a copy not read by the container, read as truncated or with a code status
--         other than read or no_code, or any active course with a value already admitted for the reporting year (an international tuition fee of
--         the year, or a dated start in the year, the coverage build's own rule) whose codes are missing from the set, marks the reading
--         incomplete: it opens no items and reports the missing codes.
--       - Otherwise one Layer 4 item per active course whose active CRICOS registrations are all absent from the set and that holds no value
--         admitted for the year (pipeline.course_offering_items, status open), carrying the university, the copy ids, the set digest and the
--         reporting year. A course that already has an open or accepted item for the year is not opened again; an open item whose course is now
--         in the set is closed as superseded.
--   * Layer 4 Inbox kind course_offering_year (pipeline.layer4_inbox_kind_hooks, no screen change): a signed-in person of rank 4 or above accepts
--     ("not offered for the reporting year (international)") or rejects (the course returns to a gap). No bulk accept (release 164 §2). Accept is
--     refused when a value for the year has been admitted since the reading.
--   * security.course_offering_outcome_release_v1(p_item_ids, p_reason): the reverse of an accept (status released; the course returns to a gap).
--   * Coverage: security.course_coverage_build_v1 shows an attribute with no admitted value of a course with an open item as not_offered_pending
--     and with an accepted item of the reporting year as not_offered_year: their own states, not a gap and not archived. The course stays active
--     (no lifecycle change, so security.course_offering_hold_v1 is not used: a suspended course leaves the coverage build, which release 162 says
--     must show the outcome). security.coverage_completeness_state maps not_offered_year to source_null and not_offered_pending to ambiguous.
--     A reading and each decision mark the provider for the next coverage build (pipeline.course_coverage_marks).
--   * Live definitions edited (read 25 Dec 2026 01:05 AEDT; the migration stops if either differs):
--       security.course_coverage_build_v1()                  definition md5 033c69bfc109b3c57db07f06a086cef8
--       security.coverage_completeness_state(text)           definition md5 1e008cc083e64cdd67ff77dedce880c1
-- No catalogue value: no university, host, address, path, course code, amount, date or year. G3 untouched: no consumer object is read or changed
-- (the coverage tables and functions are not in tests/uat/consumer-api-baseline.json). Nothing dropped or deleted. No job, schedule or setting.
-- No temporary objects in new code.
-- Replaces: security.course_coverage_build_v1 (md5 033c69bf…) and security.coverage_completeness_state (md5 1e008cc0…), in place
-- Retires: nothing (there was no route for an offering outcome; release 162 item 2)
-- Guards: tests/uat/cf-247-s2178-offering-year-contract.spec.mjs; rolled-back database test supabase/tests/s2178_offering_year.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the tables and the function definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.course_coverage_build_v1()'::regprocedure)) <> '033c69bfc109b3c57db07f06a086cef8' then
    raise exception 's2178 pre-flight: security.course_coverage_build_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.coverage_completeness_state(text)'::regprocedure)) <> '1e008cc083e64cdd67ff77dedce880c1' then
    raise exception 's2178 pre-flight: security.coverage_completeness_state differs from the definition read'; end if;
  if to_regprocedure('security.course_offering_read_v1(uuid)') is not null then
    raise exception 's2178 pre-flight: security.course_offering_read_v1 already exists'; end if;
  if exists (select 1 from pipeline.layer4_inbox_kind_hooks where kind = 'course_offering_year') then
    raise exception 's2178 pre-flight: the Inbox kind course_offering_year already exists'; end if;
end $pre$;

-- 1. Configuration key
insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('all', 'offering_index_sources', 'Course index pages (offering for the reporting year)',
   'The university''s own course index as full addresses (a sitemap or course finder data). An address ending in * takes every open stored copy under it (a captured set of the university''s own course pages). The reader container''s code set of their stored copies is the set of courses offered for the reporting year; a registered course missing from it opens a Layer 4 item. An address not on the university''s own site is refused. Set per university.',
   'text_list', null, 0, 'addresses', 'security.course_offering_read_v1 (s2178)', true, 58, 'CF-247 s2178 (release 162 item 2)')
on conflict (field, rule_key) do nothing;

-- 2. Readings and items
create table pipeline.course_offering_readings (
  id bigint generated always as identity primary key,
  provider_id uuid not null references catalogue.providers(id),
  reporting_year integer not null,
  audience text not null default 'international' check (audience = 'international'),
  state text not null check (state in ('complete', 'incomplete', 'no_index')),
  sources jsonb not null,
  copies jsonb not null,
  set_digest text,
  code_count integer not null,
  courses_registered integer not null default 0,
  courses_absent integer not null default 0,
  missing_admitted jsonb not null default '[]'::jsonb,
  items_opened integer not null default 0,
  items_superseded integer not null default 0,
  read_by text not null,
  read_at timestamptz not null default now(),
  event_id bigint
);
comment on table pipeline.course_offering_readings is 'CF-247 s2178 (release 162 item 2): each reading of a university''s own course index for the reporting year: the stored copies read (container page_text_v1 codes), the set digest, the incomplete-index guard result and the Layer 4 items it opened. Kept; never deleted.';
create index course_offering_readings_provider on pipeline.course_offering_readings (provider_id, read_at desc);

create table pipeline.course_offering_items (
  id bigint generated always as identity primary key,
  reading_id bigint not null references pipeline.course_offering_readings(id),
  provider_id uuid not null references catalogue.providers(id),
  course_id uuid not null references catalogue.courses(id),
  reporting_year integer not null,
  codes text[] not null,
  copy_ids uuid[] not null,
  set_digest text not null,
  status text not null default 'open' check (status in ('open', 'accepted', 'rejected', 'released', 'superseded')),
  opened_at timestamptz not null default now(),
  decided_by uuid,
  decided_at timestamptz,
  reason text,
  event_id bigint
);
comment on table pipeline.course_offering_items is 'CF-247 s2178 (release 162 item 2, release 164 §2): one Layer 4 item per registered course absent from its university''s own course index for the reporting year. A person accepts (not offered for the reporting year, international) or rejects (back to a gap); release reverses an accept. Kept; never deleted.';
create unique index course_offering_items_one_live on pipeline.course_offering_items (course_id, reporting_year) where status in ('open', 'accepted');
create index course_offering_items_open on pipeline.course_offering_items (provider_id, opened_at) where status = 'open';

revoke all on pipeline.course_offering_readings, pipeline.course_offering_items from public, anon, authenticated;

-- 3. The reading
create or replace function security.course_offering_read_v1(p_provider_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_yr integer := security.d74_reporting_year_v1();
  v_rule jsonb;
  v_hosts text[];
  v_sources jsonb := '[]'::jsonb;
  v_copies jsonb := '[]'::jsonb;
  v_codes text[] := '{}';
  v_incomplete text[] := '{}';
  v_missing jsonb := '[]'::jsonb;
  v_digest text;
  v_state text;
  v_reading bigint;
  v_event bigint;
  v_opened integer := 0;
  v_superseded integer := 0;
  v_copy_ids uuid[];
  v_registered integer := 0;
  v_absent integer := 0;
  a text; v_host text; v_prefix boolean; v_addr text;
  cp record;
begin
  if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then
    if coalesce(auth.role(), '') <> 'service_role' then raise exception 'COORD-S1 or the service role required' using errcode = '42501'; end if;
  end if;
  if p_provider_id is null or not exists (select 1 from catalogue.providers p where p.id = p_provider_id) then
    raise exception 'INVALID_INPUT: name the university' using errcode = '22023';
  end if;
  v_rule := security.reader_rule_v1(p_provider_id, 'all', 'offering_index_sources', '[]'::jsonb);
  select coalesce(array_agg(lower(regexp_replace(h, '^www[.]', ''))), '{}') into v_hosts from unnest(security.provider_hosts_v1(p_provider_id)) h where coalesce(btrim(h), '') <> '';

  for a in select btrim(x) from jsonb_array_elements_text(case when jsonb_typeof(v_rule) = 'array' then v_rule else '[]'::jsonb end) x where coalesce(btrim(x), '') <> '' loop
    v_prefix := right(a, 1) = '*';
    v_addr := case when v_prefix then left(a, length(a) - 1) else a end;
    v_host := lower(substring(v_addr from '^https?://(?:www[.])?([^/?#:]+)'));
    if v_host is null or not exists (select 1 from unnest(v_hosts) h where v_host = h or v_host like '%.' || h) then
      v_sources := v_sources || jsonb_build_array(jsonb_build_object('address', a, 'result', 'refused: not on the university''s own site'));
      continue;
    end if;
    v_copy_ids := array(
      select z.id from (
        select distinct on (e.source_url) e.id, e.source_url, e.created_at
          from pipeline.evidence_artifacts e
         where e.valid_to is null
           and case when v_prefix  -- the address index (lower(source_url) text_pattern_ops)
                    then lower(e.source_url) like replace(replace(replace(lower(v_addr), '\', '\\'), '%', '\%'), '_', '\_') || '%'
                    else lower(e.source_url) = lower(v_addr) end
           and lower(substring(e.source_url from '^https?://(?:www[.])?([^/?#:]+)')) = v_host
         order by e.source_url, e.created_at desc, e.id) z order by z.source_url);
    v_sources := v_sources || jsonb_build_array(jsonb_build_object('address', a, 'copies', coalesce(cardinality(v_copy_ids), 0),
                   'result', case when coalesce(cardinality(v_copy_ids), 0) = 0 then 'no open stored copy' else 'read' end));
    if coalesce(cardinality(v_copy_ids), 0) = 0 then
      v_incomplete := v_incomplete || ('no open stored copy of ' || a);
      continue;
    end if;
    for cp in
      select x.eid, r.status, r.output
        from unnest(v_copy_ids) x(eid)
        left join lateral (select r0.status, r0.output from pipeline.reader_job_results r0
                            where r0.evidence_id = x.eid and r0.route = 'page_text_v1' order by r0.recorded_at desc, r0.reader_version desc limit 1) r on true
    loop
      if cp.status is distinct from 'ok' then
        v_incomplete := v_incomplete || ('copy ' || cp.eid::text || ' not read by the container');
      elsif coalesce(cp.output->>'text_truncated', 'false') <> 'false' then
        v_incomplete := v_incomplete || ('copy ' || cp.eid::text || ' read as truncated');
      elsif coalesce(cp.output->>'codes_status', '') not in ('read', 'no_code') then
        v_incomplete := v_incomplete || ('copy ' || cp.eid::text || ' code status ' || coalesce(cp.output->>'codes_status', 'none'));
      else
        v_codes := v_codes || array(select upper(btrim(c->>'code')) from jsonb_array_elements(case when jsonb_typeof(cp.output->'codes') = 'array' then cp.output->'codes' else '[]'::jsonb end) c
                                     where c->>'kind' = 'cricos' and coalesce(btrim(c->>'code'), '') <> '');
      end if;
      v_copies := v_copies || jsonb_build_array(jsonb_build_object('evidence_id', cp.eid, 'status', coalesce(cp.status, 'not read'),
                    'codes_status', cp.output->>'codes_status',
                    'codes', coalesce((select jsonb_agg(distinct upper(btrim(c->>'code'))) from jsonb_array_elements(case when jsonb_typeof(cp.output->'codes') = 'array' then cp.output->'codes' else '[]'::jsonb end) c
                                        where c->>'kind' = 'cricos'), '[]'::jsonb)));
    end loop;
  end loop;

  select coalesce(array_agg(distinct x order by x), '{}') into v_codes from unnest(v_codes) x;
  v_digest := case when jsonb_array_length(v_copies) > 0 then encode(sha256(convert_to(array_to_string(v_codes, ','), 'UTF8')), 'hex') end;

  -- the courses: active, with active CRICOS registrations; admitted = a value of the reporting year (the coverage build's rule)
  with co as (
    select c.id, array_agg(distinct upper(btrim(r.registration_code))) regs,
           (exists (select 1 from catalogue.course_fees f where f.course_id = c.id and f.status = 'active' and f.fee_type = 'provider_current_tuition'
                      and f.audience = 'international' and f.fee_year = v_yr)
            or exists (select 1 from catalogue.course_intakes i where i.course_id = c.id and coalesce(i.status, 'active') = 'active'
                         and i.intake_year = v_yr and i.start_date is not null)) admitted
      from catalogue.courses c
      join catalogue.course_registrations r on r.course_id = c.id and r.status = 'active' and lower(r.scheme) = 'cricos' and coalesce(btrim(r.registration_code), '') <> ''
     where c.provider_id = p_provider_id and c.lifecycle_status = 'active'
     group by c.id)
  select coalesce(jsonb_agg(jsonb_build_object('course_id', co.id, 'codes', to_jsonb(co.regs)) order by co.id) filter (where co.admitted and not co.regs && v_codes), '[]'::jsonb),
         count(*), count(*) filter (where not co.regs && v_codes)
    into v_missing, v_registered, v_absent
    from co;

  v_state := case when jsonb_array_length(v_copies) = 0 then 'no_index'
                  when cardinality(v_incomplete) > 0 or jsonb_array_length(v_missing) > 0 then 'incomplete'
                  else 'complete' end;

  insert into pipeline.course_offering_readings (provider_id, reporting_year, state, sources, copies, set_digest, code_count, courses_registered, courses_absent, missing_admitted, read_by)
  values (p_provider_id, v_yr, v_state, v_sources, v_copies, v_digest, cardinality(v_codes), v_registered, v_absent,
          case when cardinality(v_incomplete) > 0 then v_missing || jsonb_build_array(jsonb_build_object('incomplete', to_jsonb(v_incomplete))) else v_missing end,
          security.session_actor_v1())
  returning id into v_reading;

  if v_state = 'complete' then
    v_copy_ids := array(select (c->>'evidence_id')::uuid from jsonb_array_elements(v_copies) c);
    -- an open item whose course is now in the set: superseded
    with s as (
      update pipeline.course_offering_items i set status = 'superseded', decided_at = now(), reason = 'in the index of reading ' || v_reading
       where i.provider_id = p_provider_id and i.reporting_year = v_yr and i.status = 'open'
         and exists (select 1 from catalogue.course_registrations r where r.course_id = i.course_id and r.status = 'active' and lower(r.scheme) = 'cricos'
                       and upper(btrim(r.registration_code)) = any (v_codes))
      returning 1)
    select count(*) into v_superseded from s;
    with co as (
      select c.id, array_agg(distinct upper(btrim(r.registration_code))) regs
        from catalogue.courses c
        join catalogue.course_registrations r on r.course_id = c.id and r.status = 'active' and lower(r.scheme) = 'cricos' and coalesce(btrim(r.registration_code), '') <> ''
       where c.provider_id = p_provider_id and c.lifecycle_status = 'active'
         and not exists (select 1 from catalogue.course_fees f where f.course_id = c.id and f.status = 'active' and f.fee_type = 'provider_current_tuition'
                           and f.audience = 'international' and f.fee_year = v_yr)
         and not exists (select 1 from catalogue.course_intakes i where i.course_id = c.id and coalesce(i.status, 'active') = 'active'
                           and i.intake_year = v_yr and i.start_date is not null)
         and not exists (select 1 from pipeline.course_offering_items i where i.course_id = c.id and i.reporting_year = v_yr and i.status in ('open', 'accepted'))
       group by c.id),
    ins as (
      insert into pipeline.course_offering_items (reading_id, provider_id, course_id, reporting_year, codes, copy_ids, set_digest)
      select v_reading, p_provider_id, co.id, v_yr, co.regs, v_copy_ids, v_digest from co where not co.regs && v_codes
      returning 1)
    select count(*) into v_opened from ins;
  end if;

  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('courses', 'course_offering_read', p_provider_id::text,
          jsonb_build_object('decision', 'COORD-S1 release 162 item 2 (release 164 §2)', 'reading_id', v_reading, 'provider_id', p_provider_id,
                             'reporting_year', v_yr, 'state', v_state, 'set_digest', v_digest, 'codes', cardinality(v_codes),
                             'copies', jsonb_array_length(v_copies), 'missing_admitted', jsonb_array_length(v_missing),
                             'items_opened', v_opened, 'items_superseded', v_superseded, 'actor', security.session_actor_v1()), null)
  returning id into v_event;
  update pipeline.course_offering_readings set items_opened = v_opened, items_superseded = v_superseded, event_id = v_event where id = v_reading;
  if v_opened + v_superseded > 0 then
    insert into pipeline.course_coverage_marks (provider_id, source) values (p_provider_id, 'course_offering_read');
  end if;

  return jsonb_build_object('ok', true, 'reading_id', v_reading, 'provider_id', p_provider_id, 'reporting_year', v_yr, 'state', v_state,
                            'set_digest', v_digest, 'codes', cardinality(v_codes), 'copies', jsonb_array_length(v_copies), 'sources', v_sources,
                            'courses_registered', v_registered, 'courses_absent', v_absent,
                            'incomplete', to_jsonb(v_incomplete), 'missing_admitted', v_missing,
                            'items_opened', v_opened, 'items_superseded', v_superseded, 'event_id', v_event);
end $function$;
comment on function security.course_offering_read_v1(uuid) is
  'CF-247 s2178 (release 162 item 2): reads the university''s own course index (reader rule all.offering_index_sources) from the container''s page_text_v1 codes of its open stored copies; with the incomplete-index guard, opens one Layer 4 item per registered course absent from the set for the reporting year. COORD-S1 or the service role.';
revoke all on function security.course_offering_read_v1(uuid) from public, anon, authenticated;
grant execute on function security.course_offering_read_v1(uuid) to service_role;

-- 4. The Layer 4 Inbox kind
create or replace function security.layer4_course_offering_kind_v1()
returns jsonb
language sql
immutable
set search_path to ''
as $function$
  select '{"label": "Course not in the university''s offering for the reporting year", "order": 39, "choices": [
     {"key": "accept", "label": "Not offered for the reporting year (international)", "rank": 4, "returns": "Recorded with the index copy and set digest; coverage shows the course as not offered for the year, not as a gap"},
     {"key": "reject", "label": "Offered: keep it a gap", "rank": 4, "returns": "The item closes and the course stays a gap until its values are admitted"}]}'::jsonb
$function$;

create or replace function security.layer4_course_offering_inbox_counts_v1()
returns jsonb
language sql
stable
security definer
set search_path to ''
as $function$
  with o as (select * from pipeline.course_offering_items where status = 'open')
  select jsonb_build_object('kind', 'course_offering_year', 'n', (select count(*) from o), 'oldest', (select min(o.opened_at) from o),
    'late', (select count(*) from o where o.opened_at < now() - make_interval(days => security.pipeline_num_v1('layer4.target_days', 7)::int)),
    'by_provider', coalesce((select jsonb_agg(jsonb_build_object('provider_id', z.provider_id, 'n', z.n, 'oldest', z.oldest) order by z.oldest)
                               from (select o.provider_id, count(*) n, min(o.opened_at) oldest from o group by 1) z), '[]'::jsonb))
$function$;

create or replace function security.layer4_course_offering_inbox_page_v1(p_args jsonb)
returns jsonb
language sql
stable
security definer
set search_path to ''
as $function$
  with o as (select i.* from pipeline.course_offering_items i
              where i.status = 'open' and (nullif(p_args->>'provider_id', '') is null or i.provider_id = (p_args->>'provider_id')::uuid)),
  x as (select o.* from o
         where nullif(p_args->>'after_ref', '') is null or (o.opened_at, o.id::text) > ((p_args->>'after_at')::timestamptz, p_args->>'after_ref')
         order by o.opened_at, o.id::text
         limit least(greatest(coalesce((p_args->>'limit')::int, 50), 1), 200))  -- fixed: page size bounds, as the Inbox's own
  select jsonb_build_object('kind', 'course_offering_year',
    'before', case when nullif(p_args->>'after_ref', '') is not null then
                (select count(*) from o where (o.opened_at, o.id::text) <= ((p_args->>'after_at')::timestamptz, p_args->>'after_ref')) end,
    'items', coalesce((select jsonb_agg(jsonb_build_object('kind', 'course_offering_year', 'ref', x.id::text, 'provider_id', x.provider_id,
           'provider', (select coalesce(p.display_name, p.canonical_name) from catalogue.providers p where p.id = x.provider_id),
           'subject', coalesce((select coalesce(nullif(c.display_title, ''), c.canonical_title) from catalogue.courses c where c.id = x.course_id), 'Course')
                      || ' · ' || array_to_string(x.codes, ', ') || ' · ' || x.reporting_year,
           'why', 'Its CRICOS code is not in the university''s own course index for ' || x.reporting_year || ' (reading ' || x.reading_id || ')',
           'suggestion', 'Accept if the university does not offer it to international students for the year',
           'created_at', x.opened_at,
           'late', x.opened_at < now() - make_interval(days => security.pipeline_num_v1('layer4.target_days', 7)::int)) order by x.opened_at, x.id::text) from x), '[]'::jsonb))
$function$;

create or replace function security.layer4_course_offering_inbox_detail_v1(p_ref text)
returns jsonb
language sql
stable
security definer
set search_path to ''
as $function$
  select jsonb_build_object(
    'sections', jsonb_build_array(
      jsonb_build_object('key', 'course', 'title', 'Course', 'body', jsonb_build_object(
        'Course', coalesce(nullif(c.display_title, ''), c.canonical_title), 'CRICOS', array_to_string(i.codes, ', '), 'Reporting year', i.reporting_year,
        'University', (select coalesce(p.display_name, p.canonical_name) from catalogue.providers p where p.id = i.provider_id))),
      jsonb_build_object('key', 'index', 'title', 'The university''s own course index', 'body', jsonb_build_object(
        'Reading', i.reading_id, 'Read at', r.read_at, 'Set digest', i.set_digest, 'Codes in the index', r.code_count,
        'Stored copies (evidence)', to_jsonb(i.copy_ids), 'Addresses', r.sources)),
      jsonb_build_object('key', 'rule', 'title', 'The rule',
        'body', 'A code missing from an index is a reading of absence, not the university''s statement. A person decides. Accept records "not offered for the reporting year (international)"; reject keeps the course a gap. Nothing is deleted and an accept can be released.')),
    'actions', jsonb_build_array(jsonb_build_object('key', 'accept', 'allowed', true), jsonb_build_object('key', 'reject', 'allowed', true)))
    from pipeline.course_offering_items i
    join pipeline.course_offering_readings r on r.id = i.reading_id
    left join catalogue.courses c on c.id = i.course_id
   where i.id::text = p_ref and i.status = 'open'
$function$;

create or replace function security.layer4_course_offering_inbox_decide_v1(p_ref text, p_choice text, p_value text, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare i pipeline.course_offering_items; v_ev bigint; v_status text; v_admitted boolean;
        v_reason text := coalesce(nullif(btrim(coalesce(p_reason, '')), ''), 'Layer 4 Inbox: ' || p_choice);
begin
  -- Layer 4 decisions are made by people: a signed-in user of rank 4 or above
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 4 then raise exception 'a signed-in reviewer is required' using errcode = '42501'; end if;
  if p_choice not in ('accept', 'reject') then raise exception 'unknown choice %', p_choice using errcode = '22023'; end if;
  select * into i from pipeline.course_offering_items where id::text = p_ref and status = 'open' for update;
  if not found then
    return jsonb_build_object('ok', false, 'kind', 'course_offering_year', 'choice', p_choice, 'ref', p_ref, 'request', 'This item has already been settled; refresh the Inbox.');
  end if;
  v_admitted := exists (select 1 from catalogue.course_fees f where f.course_id = i.course_id and f.status = 'active' and f.fee_type = 'provider_current_tuition'
                          and f.audience = 'international' and f.fee_year = i.reporting_year)
             or exists (select 1 from catalogue.course_intakes x where x.course_id = i.course_id and coalesce(x.status, 'active') = 'active'
                          and x.intake_year = i.reporting_year and x.start_date is not null);
  if p_choice = 'accept' and v_admitted then
    update pipeline.course_offering_items set status = 'superseded', decided_at = now(), reason = 'a value of the reporting year was admitted after the reading' where id = i.id;
    return jsonb_build_object('ok', false, 'kind', 'course_offering_year', 'choice', p_choice, 'ref', p_ref,
                              'request', 'A value for the reporting year has been admitted since this reading, so the course is offered; the item is closed.');
  end if;
  v_status := case p_choice when 'accept' then 'accepted' else 'rejected' end;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('layer4', 'inbox_decide', 'course_offering_year:' || p_ref,
          jsonb_build_object('kind', 'course_offering_year', 'ref', p_ref, 'choice', p_choice, 'reason', v_reason, 'course_id', i.course_id, 'provider_id', i.provider_id,
                             'reporting_year', i.reporting_year, 'codes', to_jsonb(i.codes), 'copy_ids', to_jsonb(i.copy_ids), 'set_digest', i.set_digest,
                             'outcome', case when p_choice = 'accept' then 'not offered for the reporting year (international)' else 'gap' end,
                             'reverse', case when p_choice = 'accept' then format('select security.course_offering_outcome_release_v1(array[%s]::bigint[], <reason>)', i.id) end),
          auth.uid())
  returning id into v_ev;
  update pipeline.course_offering_items set status = v_status, decided_by = auth.uid(), decided_at = now(), reason = v_reason, event_id = v_ev where id = i.id;
  insert into pipeline.course_coverage_marks (provider_id, source) values (i.provider_id, 'course_offering_decide');
  return jsonb_build_object('ok', true, 'kind', 'course_offering_year', 'choice', p_choice, 'ref', p_ref, 'event_id', v_ev,
                            'returns', case when p_choice = 'accept' then 'Recorded: not offered for the reporting year (international).' else 'Recorded: the course stays a gap.' end);
end $function$;

revoke all on function security.layer4_course_offering_inbox_counts_v1(), security.layer4_course_offering_inbox_page_v1(jsonb),
                       security.layer4_course_offering_inbox_detail_v1(text), security.layer4_course_offering_inbox_decide_v1(text, text, text, text)
  from public, anon;

insert into pipeline.layer4_inbox_kind_hooks (kind, mode, kind_fn, counts_fn, page_fn, detail_fn, decide_fn, enabled, owner, note) values
  ('course_offering_year', 'kind', 'security.layer4_course_offering_kind_v1()', 'security.layer4_course_offering_inbox_counts_v1()',
   'security.layer4_course_offering_inbox_page_v1(jsonb)', 'security.layer4_course_offering_inbox_detail_v1(text)',
   'security.layer4_course_offering_inbox_decide_v1(text,text,text,text)', true, 'UniScout offering registration (CF-247 s2178)',
   'Registered courses absent from the university''s own course index for the reporting year (COORD-S1 release 162 item 2, release 164 §2)');

-- 5. The reverse of an accept
create or replace function security.course_offering_outcome_release_v1(p_item_ids bigint[], p_reason text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare v_res jsonb := '[]'::jsonb; x bigint; i pipeline.course_offering_items; v_ev bigint;
begin
  if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then
    if coalesce(auth.role(), '') <> 'service_role' and (auth.uid() is null or coalesce(security.current_role_rank(), 0) < 4) then
      raise exception 'a reviewer, COORD-S1 or the service role is required' using errcode = '42501'; end if;
  end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason for the release' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  foreach x in array coalesce(p_item_ids, '{}'::bigint[]) loop
    select * into i from pipeline.course_offering_items where id = x for update;
    if i.id is null then v_res := v_res || jsonb_build_array(jsonb_build_object('item_id', x, 'released', false, 'why', 'unknown'));
    elsif i.status <> 'accepted' then v_res := v_res || jsonb_build_array(jsonb_build_object('item_id', x, 'released', false, 'why', 'not accepted (' || i.status || ')'));
    else
      insert into pipeline.admin_control_events (area, action, target, detail, actor)
      values ('courses', 'course_offering_outcome_release', i.course_id::text,
              jsonb_build_object('item_id', i.id, 'course_id', i.course_id, 'provider_id', i.provider_id, 'reporting_year', i.reporting_year,
                                 'before', 'accepted', 'after', 'released', 'reason', left(btrim(p_reason), 500), 'actor', security.session_actor_v1()), auth.uid())
      returning id into v_ev;
      update pipeline.course_offering_items set status = 'released', reason = left(btrim(p_reason), 500), event_id = v_ev, decided_at = now() where id = i.id;
      insert into pipeline.course_coverage_marks (provider_id, source) values (i.provider_id, 'course_offering_release');
      v_res := v_res || jsonb_build_array(jsonb_build_object('item_id', x, 'released', true, 'event_id', v_ev));
    end if;
    i := null;
  end loop;
  return jsonb_build_object('ok', true, 'items', v_res);
end $function$;
comment on function security.course_offering_outcome_release_v1(bigint[], text) is
  'CF-247 s2178 (release 162 item 2): the reverse of an accepted offering item: the course returns to a gap, logged.';
revoke all on function security.course_offering_outcome_release_v1(bigint[], text) from public, anon;
grant execute on function security.course_offering_outcome_release_v1(bigint[], text) to service_role, authenticated;

-- 6. Coverage: two states of their own
do $cov$
declare d text := pg_get_functiondef('security.course_coverage_build_v1()'::regprocedure);
        a1 text := E'\n      when a.has then ''admitted''\n';
        a2 text := E'left join _site s on s.provider_id=c.provider_id\n';
begin
  if (length(d) - length(replace(d, a1, ''))) / length(a1) <> 1 then raise exception 's2178: the admitted branch is not found once'; end if;
  if (length(d) - length(replace(d, a2, ''))) / length(a2) <> 1 then raise exception 's2178: the site join is not found once'; end if;
  d := replace(d, a1, a1 || E'      when o.state is not null then o.state  -- s2178 (release 162 item 2): not offered for the reporting year (accepted) or awaiting Layer 4\n');
  d := replace(d, a2, a2 || E'  left join lateral (select case when x.status = ''accepted'' then ''not_offered_year'' else ''not_offered_pending'' end state\n'
                          || E'                       from pipeline.course_offering_items x where x.course_id = c.course_id and x.reporting_year = v_yr and x.status in (''open'', ''accepted'')\n'
                          || E'                      order by (x.status = ''accepted'') desc limit 1) o on true  -- s2178: the course''s offering outcome for the reporting year\n');
  execute d;
end $cov$;

create or replace function security.coverage_completeness_state(p_state text)
 returns text
 language sql
 immutable parallel safe
 set search_path to 'pg_catalog'
as $function$
  select case p_state
    when 'admitted' then 'present'
    when 'not_on_page' then 'source_null'
    when 'missing_l1' then 'source_null'
    when 'candidate' then 'ambiguous'
    when 'awaiting_l3' then 'ambiguous'
    when 'in_review' then 'ambiguous'
    when 'other_year' then 'stale'      -- s2168: a value held for another year or audience
    when 'undated' then 'ambiguous'     -- s2168: an intake label with no start date
    when 'not_offered_year' then 'source_null'      -- s2178: not in the university's offering for the reporting year (a person accepted)
    when 'not_offered_pending' then 'ambiguous'     -- s2178: absent from the index, awaiting Layer 4
    else 'not_yet_enriched' end
$function$;

-- 7. Register
insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('table', 'pipeline.course_offering_readings', 'L4 admit', 'Admission', 'Readings of a university''s own course index for the reporting year (release 162 item 2)', 'active', '{}'::text[], 's2178', 'COORD-S1 release 162 item 2'),
  ('table', 'pipeline.course_offering_items', 'L4 admit', 'Admission', 'Layer 4 items: registered courses absent from the university''s course index for the year', 'active', '{}'::text[], 's2178', 'COORD-S1 release 164 §2'),
  ('function', 'security.course_offering_read_v1', 'L4 admit', 'Admission', 'Reads the course index (container codes) with the incomplete-index guard; opens Layer 4 items', 'active', '{}'::text[], 's2178', 'COORD-S1 release 162 item 2'),
  ('function', 'security.course_offering_outcome_release_v1', 'L4 admit', 'Admission', 'The reverse of an accepted offering item', 'active', '{}'::text[], 's2178', 'COORD-S1 release 162 item 2'),
  ('function', 'security.layer4_course_offering_inbox_decide_v1', 'L4 admit', 'Admission', 'Layer 4 Inbox kind course_offering_year: accept or reject, by a person', 'active', '{}'::text[], 's2178', 'COORD-S1 release 164 §2')
on conflict do nothing;

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.course_coverage_build_v1()'::regprocedure);
begin
  if position('when o.state is not null then o.state' in d) = 0 or position('pipeline.course_offering_items x where x.course_id = c.course_id' in d) = 0 then
    raise exception 's2178 read-back: the coverage build'; end if;
  if security.coverage_completeness_state('not_offered_year') <> 'source_null' or security.coverage_completeness_state('not_offered_pending') <> 'ambiguous'
     or security.coverage_completeness_state('other_year') <> 'stale' then
    raise exception 's2178 read-back: coverage_completeness_state'; end if;
  if not exists (select 1 from pipeline.reader_rule_keys where field = 'all' and rule_key = 'offering_index_sources') then
    raise exception 's2178 read-back: the reader rule key'; end if;
end $rb$;
