-- CF-247 s2226 AdmitNow-Field-AcademicEntry run 1: the course entry clause writer (COORD-S1 release 354 §1, release 356 §1, release 358 §1 (a) and
-- (b); approved name B6 AdmitNow-Field-AcademicEntry; general engine). Generic engine; no university, course, address, code, word list or amount here.
-- A course's own printed entry clause has no governed way in on demand: security.aer_container_submit_v1 reads only provider central documents into
-- provider_entry_matrix, and the old edge course-entry reader (security.enrich_entry_record_v1) is off and stays off. This adds one writer,
-- security.course_entry_clause_submit_v1(course, copy, start, length, clause, reason, preview):
--   * the copy: open (valid_to empty or later), stored with its hash, on the university's own host (security.provider_page_host_v1 = 'own');
--   * GOLD2 (RULE 0 §3; release 358 §1 (a)): the copy is the course's bound copy, or a copy of the bound address (a trailing slash set aside,
--     release 358 §1 (b)), or an open own-host copy whose own page text reading prints the course's code by itself: a code the reading reports
--     (codes[].kind) equal to an identifier of the course of the same scheme, held by exactly one active course; or, for the scheme
--     provider_course_code, the code printed as a whole word in the copy's text and held by exactly one active course of the university.
--     An exact-title binding counts only through the bound address. The row records the basis and the copy it used;
--   * offered to international students: a fields_v1 reading on the copy's own bytes, or on the course's bound copy, reports international_view true;
--   * the clause re-slices character for character from a complete page_text_v1 reading on the copy's own bytes (start and length given);
--   * then one row, one per clause (release 356 §1): kind prior_qualification, audience international, no country, every score empty; description
--     the whole clause; quote the whole clause when it fits the quote column's check (course_entry_requirements_quote_check), otherwise its opening
--     span cut at the last space within that width (both are spans of the same copy; provenance keeps the clause's start and length);
--   * live when every check holds (Platform Admin, 26 Dec 2026, decision 9: each row matches a quote on the stored page); a receipt in
--     admin_control_events (area entry) with the whole row after; the course republished (security.gdam_publish_v1, scope entry);
--   * held, written nowhere, as a named result: a manual lock (entry_requirements or all), a copy that is not open or not own host, no complete
--     page text reading, a clause that does not re-slice, a row the write fence holds for another owner;
--   * one Layer 4 item by name (field course_entry_clause, never twice pending): GOLD2 not proven on the copy, international offering not proven, an
--     offering the fields reading gives as online only (the offering-scope question first), or the course already holds another live entry row
--     (run 1 supersedes nothing; a person decides, release 354 §1);
--   * the same clause already live for the course: already (nothing written);
--   * preview: every check run, nothing written, the result says what would happen.
-- Service only. G3 untouched (no consumer object changed; the route writes the catalogue rows the consumers already read). Nothing dropped or deleted.
-- No new table, setting or job. No temporary objects. Spend: none. Renumbered above the live head (release 378 §2 order; release 380 §2 brings it forward, not waiting for step 1).
-- Replaces: nothing
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2226-course-entry-clause-submit-contract.spec.mjs; rolled-back database test supabase/tests/s2226_course_entry_clause_submit.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the new definition

do $pre$
begin
  if to_regprocedure('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)') is not null then
    raise exception 's2226 pre-check: the clause writer already exists'; end if;
  if to_regprocedure('security.provider_page_host_v1(uuid,text)') is null or to_regprocedure('security.page_text_complete_v1(uuid,text)') is null
     or to_regprocedure('security.gdam_publish_v1(uuid[],text,text)') is null then
    raise exception 's2226 pre-check: a route the writer calls is missing'; end if;
end $pre$;

create or replace function security.course_entry_clause_submit_v1(p_course uuid, p_evidence uuid, p_start integer, p_len integer, p_clause text,
                                                                  p_reason text, p_preview boolean default false)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
-- CF-247 s2226 AdmitNow-Field-AcademicEntry run 1 (release 354 §1, 356 §1, 358 §1): one course's own printed entry clause, one row, live when proven
declare
  c catalogue.courses%rowtype; e pipeline.evidence_artifacts%rowtype; v_reason text := btrim(coalesce(p_reason, ''));
  v_bound_ev uuid; v_bound_url text; v_basis text; v_code text; v_job uuid; v_text text; v_clause text; v_quote text; v_width int;
  v_intl boolean := false; v_online_only boolean := false; v_other int; v_l4 uuid; v_row jsonb; v_event bigint; v_pub jsonb; v_l4_why text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then  -- fixed: role rule
    raise exception 'service_role required' using errcode = '42501';
  end if;
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason for the write' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if p_course is null or p_evidence is null or p_start is null or p_len is null or p_start < 1 or p_len < 1 or nullif(btrim(coalesce(p_clause, '')), '') is null then
    raise exception 'INVALID_INPUT: name the course, the copy, the clause and its start and length' using errcode = '22023';
  end if;
  select * into c from catalogue.courses x where x.id = p_course;
  if c.id is null or c.lifecycle_status is distinct from 'active' then return jsonb_build_object('ok', false, 'held', 'COURSE_NOT_ACTIVE'); end if;
  if exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id and l.field in ('entry_requirements', 'all')) then
    return jsonb_build_object('ok', false, 'held', 'LOCKED');
  end if;
  -- the copy: open, stored with its hash, on the university's own host
  select * into e from pipeline.evidence_artifacts a where a.id = p_evidence;
  if e.id is null or e.storage_path is null or coalesce(e.content_hash, '') !~ '^[0-9a-f]{64}$' or (e.valid_to is not null and e.valid_to <= now()) then
    return jsonb_build_object('ok', false, 'held', 'COPY_NOT_OPEN');
  end if;
  if coalesce(security.provider_page_host_v1(c.provider_id, e.source_url), '') <> 'own' then
    return jsonb_build_object('ok', false, 'held', 'COPY_NOT_OWN_HOST');
  end if;
  -- the clause re-slices from a complete page text reading on the copy's own bytes
  if not security.page_text_complete_v1(e.id, e.content_hash) then return jsonb_build_object('ok', false, 'held', 'NO_COMPLETE_PAGE_TEXT'); end if;
  select r.job_id, r.output->>'text' into v_job, v_text from pipeline.reader_job_results r
   where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from e.content_hash
     and substr(r.output->>'text', p_start, p_len) = p_clause
   order by r.recorded_at desc, r.job_id limit 1;
  if v_job is null then return jsonb_build_object('ok', false, 'held', 'CLAUSE_NOT_ON_COPY'); end if;
  v_clause := p_clause;
  -- GOLD2 (release 358 §1 (a) and (b)): the bound copy, a copy of the bound address, or the course's own code printed on the copy by itself
  select g.evidence_id, ba.source_url into v_bound_ev, v_bound_url from pipeline.coverage_course_pages g join pipeline.evidence_artifacts ba on ba.id = g.evidence_id
   where g.course_id = c.id and g.status = 'bound' order by g.bound_at desc nulls last limit 1;
  if v_bound_ev = e.id then v_basis := 'bound_copy';
  elsif v_bound_url is not null and rtrim(regexp_replace(v_bound_url, '#.*$', ''), '/') = rtrim(regexp_replace(e.source_url, '#.*$', ''), '/') then
    v_basis := 'bound_address';
  else
    select i.scheme || ':' || i.identifier into v_code
      from pipeline.reader_job_results r cross join lateral jsonb_array_elements(coalesce(r.output->'codes', '[]'::jsonb)) k
      join catalogue.course_identifiers i on i.course_id = c.id and i.scheme = k->>'kind' and i.identifier = k->>'code'
     where r.job_id = v_job and r.evidence_id = e.id
       and (select count(distinct j.course_id) from catalogue.course_identifiers j join catalogue.courses cc on cc.id = j.course_id
             where j.scheme = i.scheme and j.identifier = i.identifier and cc.lifecycle_status = 'active') = 1
     order by i.scheme, i.identifier limit 1;
    if v_code is not null then v_basis := 'printed_code';
    else
      select i.scheme || ':' || i.identifier into v_code from catalogue.course_identifiers i
       where i.course_id = c.id and i.scheme = 'provider_course_code' and length(btrim(i.identifier)) > 0  -- fixed: the identifier scheme of a university's own course code
         and v_text ~ ('\m' || regexp_replace(i.identifier, '([^[:alnum:]])', '\\\1', 'g') || '\M')
         and (select count(distinct j.course_id) from catalogue.course_identifiers j join catalogue.courses cc on cc.id = j.course_id
               where j.scheme = i.scheme and j.identifier = i.identifier and cc.provider_id = c.provider_id and cc.lifecycle_status = 'active') = 1
       order by i.identifier limit 1;
      if v_code is not null then v_basis := 'printed_own_code'; end if;
    end if;
  end if;
  -- offered to international students: a fields reading on the copy's own bytes, or on the course's bound copy
  select exists (select 1 from pipeline.reader_job_results r join pipeline.evidence_artifacts a on a.id = r.evidence_id
                  where r.evidence_id in (e.id, v_bound_ev) and r.route = 'fields_v1' and r.status = 'ok'
                    and r.evidence_sha256 is not distinct from a.content_hash
                    and jsonb_path_exists(r.output, '$.d74_proof.rows[*].checks ? (@.international_view == true)')) into v_intl;
  -- an offering the fields reading gives as online only is the offering-scope question first (release 354 §1: held, not written)
  select exists (select 1 from pipeline.reader_job_results r join pipeline.evidence_artifacts a on a.id = r.evidence_id
                  where r.evidence_id in (e.id, v_bound_ev) and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from a.content_hash
                    and jsonb_typeof(r.output->'delivery') = 'array' and jsonb_array_length(r.output->'delivery') > 0)
     and not exists (select 1 from pipeline.reader_job_results r join pipeline.evidence_artifacts a on a.id = r.evidence_id
                      cross join lateral jsonb_array_elements_text(case when jsonb_typeof(r.output->'delivery') = 'array' then r.output->'delivery' else '[]'::jsonb end) d
                      where r.evidence_id in (e.id, v_bound_ev) and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from a.content_hash
                        and d <> 'online')
    into v_online_only;
  -- the quote: the whole clause when it fits the column's check, otherwise its opening span cut at the last space within that width
  select coalesce((regexp_match(pg_get_constraintdef(k.oid), 'length\(quote\) <= ([0-9]+)'))[1]::int, 0) into v_width
    from pg_constraint k where k.conrelid = 'catalogue.course_entry_requirements'::regclass and k.conname = 'course_entry_requirements_quote_check';
  if v_width < 1 then return jsonb_build_object('ok', false, 'held', 'QUOTE_WIDTH_UNKNOWN'); end if;
  v_quote := case when length(v_clause) <= v_width then v_clause
                  else rtrim(coalesce(substring(left(v_clause, v_width + 1) from '^(.*)[[:space:]]'), left(v_clause, v_width))) end;
  if length(v_quote) > v_width then v_quote := left(v_quote, v_width); end if;
  -- the same clause already live for the course
  if exists (select 1 from catalogue.course_entry_requirements q where q.course_id = c.id and q.status = 'active' and q.kind = 'prior_qualification'
              and q.description = v_clause) then
    return jsonb_build_object('ok', true, 'outcome', 'already', 'basis', v_basis);
  end if;
  select count(*) into v_other from catalogue.course_entry_requirements q where q.course_id = c.id and q.status = 'active';
  v_l4_why := case when v_basis is null then 'GOLD2_NOT_PROVEN_ON_COPY' when not v_intl then 'INTERNATIONAL_OFFERING_NOT_PROVEN'
                   when v_online_only then 'OFFERING_ONLINE_ONLY' when v_other > 0 then 'OTHER_LIVE_ENTRY_ROWS' end;
  if p_preview then
    return jsonb_build_object('ok', true, 'preview', true, 'outcome', case when v_l4_why is null then 'write' else 'layer4' end, 'why', v_l4_why,
                              'basis', v_basis, 'code', v_code, 'international', v_intl, 'online_only', v_online_only, 'other_live_rows', v_other, 'reading', v_job,
                              'clause_chars', length(v_clause), 'quote_chars', length(v_quote));
  end if;
  if v_l4_why is not null then
    select x.id into v_l4 from pipeline.layer4_review_items x where x.entity_type = 'course' and x.entity_id = c.id and x.field_code = 'course_entry_clause' and x.status = 'pending'
     order by x.id limit 1;
    if v_l4 is null then
      insert into pipeline.layer4_review_items (entity_type, entity_id, field_code, evidence_id, before_value, proposed_value, layer2_state, layer3_state,
                                                status, escalation_reason, change_control_ref)
      values ('course', c.id, 'course_entry_clause', e.id,
              jsonb_build_object('active_rows', v_other),
              jsonb_build_object('kind', 'prior_qualification', 'audience', 'international', 'description', v_clause, 'quote', v_quote, 'url', e.source_url,
                                 'start', p_start, 'length', p_len, 'reading', v_job, 'basis', v_basis, 'code', v_code, 'international', v_intl),
              jsonb_build_object('source', 'course entry clause writer', 'page', e.source_url, 'bound_evidence_id', v_bound_ev),
              jsonb_build_object('route', 'security.course_entry_clause_submit_v1', 'reason', v_reason),
              'pending', left('Course entry clause (s2226): ' || v_l4_why || '; a person decides before any row is written', 300), 'CF-CHG-20260915-247')
      returning id into v_l4;
    end if;
    return jsonb_build_object('ok', true, 'outcome', 'layer4', 'why', v_l4_why, 'review_item_id', v_l4, 'basis', v_basis);
  end if;
  insert into catalogue.course_entry_requirements as x (course_id, kind, audience, country_id, description, quote, source_url, evidence_id, as_at, status, provenance)
  values (c.id, 'prior_qualification', 'international', null, v_clause, v_quote, e.source_url, e.id, coalesce(e.captured_at::date, current_date), 'active',
          jsonb_build_object('route', 'security.course_entry_clause_submit_v1', 'contract', 's2226', 'field', 'entry_requirements', 'basis', v_basis, 'code', v_code,
                             'reading', v_job, 'start', p_start, 'length', p_len, 'bound_evidence_id', v_bound_ev, 'reason', v_reason))
  returning to_jsonb(x) into v_row;
  if v_row is null then return jsonb_build_object('ok', false, 'held', 'FENCED'); end if;  -- the write fence holds the course for another owner
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('entry', 'course_entry_clause_submit', v_row->>'id',
          jsonb_build_object('contract', 'course_entry_clause_submit_v1', 'table', 'catalogue.course_entry_requirements', 'row_id', v_row->>'id', 'course_id', c.id,
                             'after', v_row, 'reason', v_reason, 'evidence_id', e.id, 'basis', v_basis, 'reading', v_job,
                             'reverse', 'security.course_entry_row_withdraw_v1(array[<row id>], <reason>, <actor>, <evidence id>, <approved ref>)',
                             'decision', 'COORD-S1 release 354 §1 (B6 AdmitNow-Field-AcademicEntry); Platform Admin 26 Dec 2026 decision 9'),
          auth.uid())
  returning id into v_event;
  v_pub := security.gdam_publish_v1(array[c.id], 'courses', 'entry');
  return jsonb_build_object('ok', true, 'outcome', 'written', 'row_id', v_row->>'id', 'receipt_id', v_event, 'basis', v_basis, 'code', v_code,
                            'quote_chars', length(v_quote), 'clause_chars', length(v_clause), 'publish', v_pub);
end $function$;

comment on function security.course_entry_clause_submit_v1(uuid, uuid, integer, integer, text, text, boolean) is 'CF-247 s2226 AdmitNow-Field-AcademicEntry run 1 (COORD-S1 release 354 §1, 356 §1, 358 §1): writes one course''s own printed entry clause as one prior_qualification row (audience international, no country, no score), live when the copy is open and own host, GOLD2 holds on it (bound copy, bound address with a trailing slash set aside, or the course''s own code printed on the copy by itself), a fields reading proves the international offering and the clause re-slices from a complete page text reading of the copy''s own bytes; otherwise held by name or one Layer 4 item (course_entry_clause). Receipt in admin_control_events; reversed by security.course_entry_row_withdraw_v1. Preview writes nothing.';
revoke all on function security.course_entry_clause_submit_v1(uuid, uuid, integer, integer, text, text, boolean) from public, anon, authenticated;
grant execute on function security.course_entry_clause_submit_v1(uuid, uuid, integer, integer, text, text, boolean) to service_role;

do $rb$
declare f text := (select p.prosrc from pg_proc p where p.oid = 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)'::regprocedure);
begin
  if has_function_privilege('anon', 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', 'execute')
     or has_function_privilege('authenticated', 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', 'execute') then
    raise exception 's2226 read-back: the clause writer is open'; end if;
  if position('substr(r.output->>''text'', p_start, p_len) = p_clause' in f) = 0 or position('''prior_qualification'', ''international'', null' in f) = 0
     or position('rtrim(regexp_replace(v_bound_url, ''#.*$'', ''''), ''/'')' in f) = 0 or position('''course_entry_clause''' in f) = 0 then
    raise exception 's2226 read-back: the clause writer is not the s2226 one'; end if;
end $rb$;
