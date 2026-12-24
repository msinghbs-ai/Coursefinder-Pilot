-- CF-247 s2179 Untether-Core (COORD-S1 release 162 item 2 as answered by releases 174 §2 and 175; a fix inside the approved item, MANDATE §4;
-- Platform Admin approval 21 Dec 2026 22:26, "Two-day marathon"). s2178 (#2535) was built before releases 174 and 175 reached the mailbox; this
-- aligns it with them:
--   * Index rows (release 175 §1): the reading writes (or replaces) each copy's pipeline.page_cricos_index row from the reader container's
--     page_text_v1 result (reader_version naming the container reader, evidence_sha256 the result's digest, not_truncated from text_truncated and
--     codes_status, index_version 2 = codes read by the container) and reads the code set back from those rows. A copy is fresh only when its
--     row's evidence_sha256 equals the stored copy's own digest. A missing result, a row not not_truncated, or a digest mismatch counts as
--     incomplete, so the incomplete-index guard (release 164 §2) trips; the copies with no container result are listed (unread_copies). No page
--     text is parsed in the database and no schedule is added (the page-cricos-index job stays as it is).
--   * Outcome (release 174 §2, release 175 §2): two classes are registered in pipeline.field_absence_classes, not_offered_pending ("Not offered,
--     awaiting Layer 4") and not_offered_year ("Not offered for the reporting year (international)"), each with its label, meaning, coverage_state
--     and reeval_trigger. Each item keeps one course-level absence row (pipeline.course_field_absence, field 'offering', with the item id, the
--     index copy, the set digest and the reporting year): open -> not_offered_pending; accepted -> not_offered_year; rejected, superseded or
--     released -> the row is resolved (resolved_at), so the course is a gap again. security.course_offering_absence_sync_v1(item) is the one writer.
--   * Coverage: course_coverage_build_v1 takes the state from that absence row's class (coverage_state), no longer from the item table.
--   * Unchanged from s2178: lifecycle_status is never changed; course_offering_hold_v1 is not called; the Layer 4 kind is a
--     layer4_inbox_kind_hooks row; one item per absent course with copy id, set digest and year; people decide; release reverses an accept.
--   * Live definitions replaced (read 25 Dec 2026 01:08 AEDT; the migration stops if any differs):
--       security.course_coverage_build_v1()                                   definition md5 3bd0837d12c3f22437e0f30eda3b33a2
--       security.course_offering_read_v1(uuid)                                definition md5 8374480d7622f520d8fdf5a00016d132
--       security.layer4_course_offering_inbox_decide_v1(text,text,text,text)  definition md5 805ad1776e941226aef6f933b29167fe
--       security.course_offering_outcome_release_v1(bigint[],text)            definition md5 aff9af5bc20028cce6ad241205bc3cfd
-- No catalogue value: no university, host, address, path, course code, amount, date or year. G3 untouched (no consumer object). Nothing dropped
-- or deleted. No job, schedule or setting. No temporary objects in new code.
-- Replaces: security.course_offering_read_v1, security.layer4_course_offering_inbox_decide_v1, security.course_offering_outcome_release_v1 and
--   security.course_coverage_build_v1 (the s2178 offering join), in place
-- Retires: the s2178 coverage read of pipeline.course_offering_items (replaced by the registered absence classes)
-- Guards: tests/uat/cf-247-s2179-offering-absence-contract.spec.mjs; rolled-back database test supabase/tests/s2179_offering_absence.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the tables and the function definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.course_coverage_build_v1()'::regprocedure)) <> '3bd0837d12c3f22437e0f30eda3b33a2' then
    raise exception 's2179 pre-flight: security.course_coverage_build_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.course_offering_read_v1(uuid)'::regprocedure)) <> '8374480d7622f520d8fdf5a00016d132' then
    raise exception 's2179 pre-flight: security.course_offering_read_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.layer4_course_offering_inbox_decide_v1(text,text,text,text)'::regprocedure)) <> '805ad1776e941226aef6f933b29167fe' then
    raise exception 's2179 pre-flight: security.layer4_course_offering_inbox_decide_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.course_offering_outcome_release_v1(bigint[],text)'::regprocedure)) <> 'aff9af5bc20028cce6ad241205bc3cfd' then
    raise exception 's2179 pre-flight: security.course_offering_outcome_release_v1 differs from the definition read'; end if;
  if exists (select 1 from pipeline.field_absence_classes where code in ('not_offered_pending', 'not_offered_year')) then
    raise exception 's2179 pre-flight: the offering absence classes already exist'; end if;
end $pre$;

-- 1. The two registered classes
insert into pipeline.field_absence_classes (code, label, meaning, verified_negative, coverage_state, reeval_trigger, sort, active) values
  ('not_offered_pending', 'Not offered, awaiting Layer 4',
   'The course''s CRICOS code is missing from the university''s own course index for the reporting year (a reading of absence, not the university''s statement). A person decides in Layer 4; until then the course is not counted as a gap. Settled by the decision or by the next reading of the index.',
   false, 'not_offered_pending', 'none', 9, true),
  ('not_offered_year', 'Not offered for the reporting year (international)',
   'A person accepted that the university''s own course index for the reporting year does not offer the course to international students. The course stays active and on the register; the outcome is released by a person or replaced by the next accepted reading.',
   true, 'not_offered_year', 'none', 10, true);

-- 2. The one writer of the course-level absence row
create or replace function security.course_offering_absence_sync_v1(p_item_id bigint)
returns text
language plpgsql
security definer
set search_path to ''
as $function$
declare i pipeline.course_offering_items; v_class text;
begin
  select * into i from pipeline.course_offering_items where id = p_item_id;
  if i.id is null then return 'unknown'; end if;
  v_class := case i.status when 'open' then 'not_offered_pending' when 'accepted' then 'not_offered_year' end;
  if v_class is null then
    update pipeline.course_field_absence set resolved_at = now(), reason = left(coalesce(reason, '') || ' | ' || i.status || ' (item ' || i.id || ')', 500)
     where course_id = i.course_id and field = 'offering' and item_id = i.id and resolved_at is null;
    return 'resolved';
  end if;
  insert into pipeline.course_field_absence as a (course_id, field, absence_class, evidence_id, content_hash, reader_version, confidence, reason,
                                                  next_eligible_at, reeval_trigger, item_id, classified_at, resolved_at, reporting_year)
  values (i.course_id, 'offering', v_class, i.copy_ids[1], null, null, null,
          left(format('course index reading %s, set digest %s, %s cop%s', i.reading_id, i.set_digest, cardinality(i.copy_ids),
                      case when cardinality(i.copy_ids) = 1 then 'y' else 'ies' end), 500),
          null, 'none', i.id, now(), null, i.reporting_year)
  on conflict (course_id, field) do update set absence_class = excluded.absence_class, evidence_id = excluded.evidence_id, content_hash = null,
    reader_version = null, confidence = null, reason = excluded.reason, next_eligible_at = null, reeval_trigger = excluded.reeval_trigger,
    item_id = excluded.item_id, classified_at = now(), resolved_at = null, reporting_year = excluded.reporting_year;
  return v_class;
end $function$;
comment on function security.course_offering_absence_sync_v1(bigint) is
  'CF-247 s2179 (release 174 §2): keeps the course-level absence row (field offering) of an offering item: open -> not_offered_pending, accepted -> not_offered_year, otherwise resolved. Called by the reading, the Layer 4 decision and the release; not callable directly.';
revoke all on function security.course_offering_absence_sync_v1(bigint) from public, anon, authenticated, service_role;

-- 3. The reading: index rows from the container, set read back from them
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
  v_unread uuid[] := '{}';
  v_new bigint[] := '{}';
  v_old bigint[] := '{}';
  ix pipeline.page_cricos_index;
  y bigint;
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
      select x.eid, e.content_hash copy_sha, r.status, r.output, r.reader_version, r.evidence_sha256, r.recorded_at
        from unnest(v_copy_ids) x(eid)
        join pipeline.evidence_artifacts e on e.id = x.eid
        left join lateral (select r0.status, r0.output, r0.reader_version, r0.evidence_sha256, r0.recorded_at from pipeline.reader_job_results r0
                            where r0.evidence_id = x.eid and r0.route = 'page_text_v1' order by r0.recorded_at desc, r0.reader_version desc limit 1) r on true
    loop
      ix := null;
      if cp.status is null then
        v_incomplete := v_incomplete || ('copy ' || cp.eid::text || ' not read by the container');
        v_unread := v_unread || cp.eid;
      else
        -- release 175 §1: the container's result is written as the copy's index row (index_version 2: codes read by the container, not parsed in
        -- the database), and the set is read back from that row
        insert into pipeline.page_cricos_index as k (evidence_id, reader_version, evidence_sha256, status, recorded_at, codes, single_code, not_truncated, index_version, indexed_at)
        select cp.eid, cp.reader_version, cp.evidence_sha256, cp.status, cp.recorded_at, z.codes, case when cardinality(z.codes) = 1 then z.codes[1] end,
               cp.status = 'ok' and coalesce(cp.output->>'text_truncated', 'false') = 'false' and coalesce(cp.output->>'codes_status', '') in ('read', 'no_code'),
               2, now()
          from (select coalesce(array_agg(distinct upper(btrim(c->>'code')) order by upper(btrim(c->>'code'))), '{}') codes
                  from jsonb_array_elements(case when cp.status = 'ok' and jsonb_typeof(cp.output->'codes') = 'array' then cp.output->'codes' else '[]'::jsonb end) c
                 where c->>'kind' = 'cricos' and coalesce(btrim(c->>'code'), '') <> '') z
        on conflict (evidence_id, reader_version) do update set
          evidence_sha256 = excluded.evidence_sha256, status = excluded.status, recorded_at = excluded.recorded_at, codes = excluded.codes,
          single_code = excluded.single_code, not_truncated = excluded.not_truncated, index_version = excluded.index_version, indexed_at = now();
        select k.* into ix from pipeline.page_cricos_index k where k.evidence_id = cp.eid and k.reader_version = cp.reader_version;
        if ix.evidence_sha256 is distinct from cp.copy_sha then
          v_incomplete := v_incomplete || ('copy ' || cp.eid::text || ' index row digest differs from the stored copy');
        elsif ix.status is distinct from 'ok' then
          v_incomplete := v_incomplete || ('copy ' || cp.eid::text || ' not read by the container (' || coalesce(ix.status, 'none') || ')');
          v_unread := v_unread || cp.eid;
        elsif ix.not_truncated is not true then
          v_incomplete := v_incomplete || ('copy ' || cp.eid::text || ' read as truncated or its codes not readable');
        else
          v_codes := v_codes || coalesce(ix.codes, '{}');
        end if;
      end if;
      v_copies := v_copies || jsonb_build_array(jsonb_build_object('evidence_id', cp.eid, 'status', coalesce(ix.status, cp.status, 'not read'),
                    'reader_version', ix.reader_version, 'fresh', ix.evidence_sha256 is not distinct from cp.copy_sha and ix.evidence_sha256 is not null,
                    'not_truncated', ix.not_truncated, 'codes', coalesce(to_jsonb(ix.codes), '[]'::jsonb)));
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
      returning i.id)
    select coalesce(array_agg(s.id), '{}') into v_old from s;
    v_superseded := cardinality(v_old);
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
      returning id)
    select coalesce(array_agg(ins.id), '{}') into v_new from ins;
    v_opened := cardinality(v_new);
    -- release 174 §2: each item's outcome is a course-level absence row of a registered class
    foreach y in array v_old || v_new loop perform security.course_offering_absence_sync_v1(y); end loop;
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
                            'incomplete', to_jsonb(v_incomplete), 'unread_copies', to_jsonb(v_unread), 'missing_admitted', v_missing,
                            'items_opened', v_opened, 'items_superseded', v_superseded, 'event_id', v_event);
end $function$;


-- 4. The decision and the release keep the absence row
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
    perform security.course_offering_absence_sync_v1(i.id);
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
  perform security.course_offering_absence_sync_v1(i.id);  -- s2179 (release 174 §2): accept -> not_offered_year; reject -> the row is resolved
  insert into pipeline.course_coverage_marks (provider_id, source) values (i.provider_id, 'course_offering_decide');
  return jsonb_build_object('ok', true, 'kind', 'course_offering_year', 'choice', p_choice, 'ref', p_ref, 'event_id', v_ev,
                            'returns', case when p_choice = 'accept' then 'Recorded: not offered for the reporting year (international).' else 'Recorded: the course stays a gap.' end);
end $function$;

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
      perform security.course_offering_absence_sync_v1(i.id);  -- s2179: the absence row is resolved
      insert into pipeline.course_coverage_marks (provider_id, source) values (i.provider_id, 'course_offering_release');
      v_res := v_res || jsonb_build_array(jsonb_build_object('item_id', x, 'released', true, 'event_id', v_ev));
    end if;
    i := null;
  end loop;
  return jsonb_build_object('ok', true, 'items', v_res);
end $function$;

-- 5. Coverage: the state comes from the absence row's registered class
do $cov$
declare d text := pg_get_functiondef('security.course_coverage_build_v1()'::regprocedure);
        o text := E'  left join lateral (select case when x.status = ''accepted'' then ''not_offered_year'' else ''not_offered_pending'' end state\n'
               || E'                       from pipeline.course_offering_items x where x.course_id = c.course_id and x.reporting_year = v_yr and x.status in (''open'', ''accepted'')\n'
               || E'                      order by (x.status = ''accepted'') desc limit 1) o on true  -- s2178: the course''s offering outcome for the reporting year\n';
        n text := E'  left join lateral (select k.coverage_state state from pipeline.course_field_absence x join pipeline.field_absence_classes k on k.code = x.absence_class\n'
               || E'                      where x.course_id = c.course_id and x.field = ''offering'' and x.resolved_at is null and x.reporting_year = v_yr\n'
               || E'                        and k.coverage_state is not null) o on true  -- s2179 (release 174 §2): the course-level offering absence and its class''s coverage state\n';
begin
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's2179: the s2178 offering join is not found once'; end if;
  execute replace(d, o, n);
end $cov$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.course_offering_absence_sync_v1', 'L4 admit', 'Admission', 'The one writer of the course-level offering absence row (registered classes)', 'active', '{}'::text[], 's2179', 'COORD-S1 release 174 §2')
on conflict do nothing;

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.course_coverage_build_v1()'::regprocedure);
        r text := pg_get_functiondef('security.course_offering_read_v1(uuid)'::regprocedure);
begin
  if position('pipeline.course_offering_items' in d) > 0 or position('x.field = ''offering'' and x.resolved_at is null' in d) = 0 then
    raise exception 's2179 read-back: the coverage build'; end if;
  if position('insert into pipeline.page_cricos_index' in r) = 0 or position('course_offering_absence_sync_v1' in r) = 0 then
    raise exception 's2179 read-back: the reading'; end if;
  if (select count(*) from pipeline.field_absence_classes where code in ('not_offered_pending', 'not_offered_year') and active) <> 2 then
    raise exception 's2179 read-back: the classes'; end if;
end $rb$;
