-- CF-247 s2291 EntryClause-SameChecksAsRank (COORD-S1 release 467 section 4 (a); finding of 30 Dec 2026, 07:00; author lane S1-Build-2; S1-Build numbers, merges
-- and deploys). Database only: the reader container is asked the same question about more copies. Generic engine: no country, university, address, course
-- code, phrase, amount or date is written here.
--   The entry clause route (s2226, s2256) never asked whether the page closes the course to international students, nor whether its address is the
--   domestic view, and it read the bound copy only. The rank route has all three (s2255, s2281). The change:
--   (1) security.entry_clause_copies_v1: the copies of security.course_rank_copies_v1 (the bound one, and the newest of each other address filed under the
--       course that is not refused or blocked for it), each with what the container is asked about it.
--   (2) security.entry_clause_copy_outcome_v1: every check on one copy, each copy on its own. The checks of the bound copy stand as before, in their
--       order; new for every copy: open today, not a domestic view, not closed to international students. Another copy must also prove the course and the
--       international view, and brings no clause when its address names a year, because a clause is asked for no year.
--   (3) security.admit_now_entry_clause_proofs_v1 and the list of readings take the copies from (1):
--       - the bound page stays the page of record: not open, not own, not this course, a domestic view or not read holds the course;
--       - a copy of this course that says it is closed, or cannot be checked for it, holds the course; so does one that is read and not signed yet;
--       - a bound page whose clause cannot be taken holds as before; one that prints no such heading or clause says nothing, and another copy may;
--       - two copies with different clauses hold it by name, CLAUSE_DIFFERS_BETWEEN_COPIES (spaces and line ends do not count);
--       - otherwise the bound copy that prints the clause is the evidence, then the newest.
--   (4) security.course_entry_clause_submit_v1, the writer, refuses by itself a domestic view and any own copy that closes the course, whoever calls it.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting, rule row or schedule. No temporary objects. Nothing is written by this file.
-- Replaces: security.untether_entry_clause_requests_v1 (md5 d0d05037), security.admit_now_entry_clause_proofs_v1 (dbee42b9), security.course_entry_clause_submit_v1
--           (f32e524c, one place)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2291-entry-clause-same-checks-contract.spec.mjs; rolled-back database test supabase/tests/s2291_entry_clause_same_checks.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare r record;
begin
  if to_regprocedure('security.course_rank_copies_v1(uuid,uuid,jsonb)') is null then raise exception 's2291 pre-flight: the list of copies of s2281 is not in place'; end if;
  for r in select * from (values
      ('security.untether_entry_clause_requests_v1(uuid)', 'd0d05037f19163bf1e3fd36681aaac98'),
      ('security.admit_now_entry_clause_proofs_v1(uuid[])', 'dbee42b9c950b533a09e102dc5c45b1b'),
      ('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', 'f32e524c07bf0b067875cfe485d3e81d')) v(f, m) loop
    if (select md5(prosrc) from pg_proc where oid = r.f::regprocedure) is distinct from r.m then raise exception 's2291 pre-flight: % is not the live definition this change replaces', r.f; end if;
  end loop;
  perform set_config('s2291.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

create or replace function security.entry_clause_copies_v1(p_provider uuid, p_course uuid, p_keys jsonb)
returns table(evidence_id uuid, is_bound boolean, captured_at timestamptz, source_url text, content_hash text, storage_path text, valid_to timestamptz, job_id uuid, printed text, input jsonb, ref jsonb)
language sql stable security definer set search_path to ''
as $function$
  -- the copies of s2281, with the question of an entry clause reading: the course, and the page's own headings and links
  select z.evidence_id, z.is_bound, z.captured_at, z.source_url, z.content_hash, z.storage_path, z.valid_to, z.job_id, z.printed, q.input, security.untether_entry_clause_ref_v1(p_keys, z.printed, q.input)
    from security.course_rank_copies_v1(p_provider, p_course, null) z
    left join lateral (select r.output from pipeline.reader_job_results r where r.job_id = z.job_id and r.evidence_id = z.evidence_id and r.route = 'page_text_v1' and r.status = 'ok'
                          and r.output ->> 'text' = z.printed order by r.recorded_at desc limit 1) t on z.job_id is not null
    left join lateral (select security.untether_entry_clause_input_v1(p_course, t.output) input) q on t.output is not null
$function$;
comment on function security.entry_clause_copies_v1(uuid, uuid, jsonb) is 'CF-247 s2291: the stored copies of a course''s own pages its entry clause may stand on, each with the question asked of the reader container.';

create or replace function security.untether_entry_clause_requests_v1(p_provider uuid)
returns table(evidence_id uuid, intake_id uuid, printed text, keys jsonb, input jsonb, ref jsonb, today jsonb)
language sql stable security definer set search_path to ''
as $function$
  -- every active course of the university whose entry requirements are still open to the clause writer, once for each of its copies that has a complete page
  -- text; intake_id holds the course (the lists' shared column). today is null: the database has no reading of its own
  with k as materialized (select security.untether_entry_clause_keys_v1(p_provider) keys)
  select z.evidence_id, c.id, z.printed, k.keys, z.input, z.ref, null::jsonb
    from k join catalogue.courses c on k.keys is not null and c.provider_id = p_provider and c.lifecycle_status = 'active'
    cross join lateral security.entry_clause_copies_v1(p_provider, c.id, k.keys) z  -- CF-247 s2291
   where coalesce(z.printed, '') <> '' and security.provider_page_host_v1(p_provider, z.source_url) = 'own'
     and not exists (select 1 from catalogue.course_entry_requirements q2 where q2.course_id = c.id and q2.status = 'active' and security.entry_audience_meets_v1(q2.audience, 'international')
                        and q2.provenance ->> 'contract' is distinct from 's2255')
$function$;

create or replace function security.entry_clause_copy_outcome_v1(p_provider uuid, p_course uuid, p_keys jsonb, p_build text, p_copy jsonb)
returns table(reason text, stands text, loc jsonb, info jsonb)
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2291: every check on one stored copy (p_copy: a row of security.entry_clause_copies_v1). stands: "proven" (its clause can be taken), "holds" (this
-- copy is the course's own and says, or may say, something against it), "silent" (it proves nothing here; another copy may)
declare v_ev uuid := (p_copy->>'evidence_id')::uuid; v_bound boolean := (p_copy->>'is_bound')::boolean; v_url text := p_copy->>'source_url'; v_text text := p_copy->>'printed'; v_ref jsonb := p_copy->'ref';
        v_aud jsonb; v_ident jsonb; v_fee jsonb;
begin
  stands := 'silent'; loc := null; info := null;
  reason := case
    when p_copy->>'storage_path' is null or coalesce(p_copy->>'content_hash', '') !~ '^[0-9a-f]{64}$' then 'RETAINED_HASH_MISMATCH'
    when p_copy->>'valid_to' is not null and (p_copy->>'valid_to')::timestamptz <= now() then 'COPY_NOT_OPEN'
    when security.provider_page_host_v1(p_provider, v_url) is distinct from 'own' then 'LINK_NOT_OWN_HOST'
    when security.d74_domestic_course_url_v2(p_provider, v_url) then 'DOMESTIC_VIEW_SELECTED'
    -- a clause is asked for no year, so another copy at an address that names one is not taken for the course's present page
    when not v_bound and exists (select 1 from regexp_split_to_table(split_part(split_part(v_url, '#', 1), '?', 1), '/') s where s ~ '^(19|20)[0-9]{2}$') then 'ADDRESS_NAMES_A_YEAR'
  end;
  if reason is not null then return next; return; end if;
  select jsonb_build_object('n', count(*), 'this', bool_and(i.course_id = p_course)) into v_ident from security.course_identity_v2(p_provider, v_ev) i;
  if coalesce((v_ident->>'n')::int, 0) <> 1 or (v_ident->>'this')::boolean is distinct from true then reason := 'IDENTITY_NOT_THIS_COURSE'; info := v_ident; return next; return; end if;
  if coalesce(v_text, '') = '' then reason := 'PAGE_TEXT_NOT_READ'; return next; return; end if;
  -- this course's own page: closed to international students (the university's own not_offered wording), or not checkable for it, holds the course
  v_aud := security.page_audience_outcome_v1(p_provider, v_ev);
  if v_aud is not null then reason := 'AUDIENCE_' || upper(coalesce(v_aud->>'outcome', 'unread')); stands := 'holds'; info := v_aud; return next; return; end if;
  if not v_bound and (select x.output->'international_view' from pipeline.reader_job_results x where x.evidence_id = v_ev and x.route = 'fields_v1' and x.status = 'ok' and x.evidence_sha256 = p_copy->>'content_hash'
                       order by x.recorded_at desc limit 1) is distinct from 'true'::jsonb then reason := 'INTERNATIONAL_VIEW_NOT_PROVED'; return next; return; end if;
  -- CF-247 s2237, s2256: the rule keys, then the container's signed reading of exactly this text, course and rule rows, on the confirmed reader build; the
  -- database reads no page and has no other reading. Its clause must stand at its place in the stored text
  v_fee := security.reader_rule_v1(p_provider, 'aer', 'clause_fee_line_patterns', null);
  if jsonb_typeof(v_fee) is distinct from 'array' or not exists (select 1 from jsonb_array_elements_text(v_fee) x where btrim(x) <> '') then reason := 'FEE_LINE_RULE_NOT_SET'; stands := 'holds'; return next; return; end if;
  select security.untether_entry_clause_shape_v1(a.answer) into loc from pipeline.untether_op_answers a
   where a.operation = 'entry_clause' and a.copy_digest = v_ref->>'copy' and a.registration = v_ref->>'registration' and a.rule_set_version = v_ref->>'rules' and a.reader_build = p_build;
  reason := case
    when jsonb_typeof(security.reader_rule_v1(p_provider, 'aer', 'heading_sections', null)) is distinct from 'array' then 'NO_ENTRY_SECTION_RULE'
    when p_keys is null then 'FOOTNOTE_RULE_NOT_SET'
    when loc is null then 'NO_SIGNED_READING'
    when loc->>'reason' is distinct from 'CLAUSE_FOUND' then loc->>'reason'
    when substr(v_text, (loc->>'start')::int, (loc->>'length')::int) is distinct from loc->>'clause' then 'SIGNED_READING_NOT_ON_COPY'
  end;
  stands := case when reason is null then 'proven'
                 -- a page without such a heading or clause says nothing; another copy whose clause cannot be taken whole says nothing against the bound one
                 when reason = 'NO_START_HEADING' or reason = 'NO_ENTRY_CLAUSE' then 'silent'
                 when not v_bound and loc is not null and reason <> 'SIGNED_READING_NOT_ON_COPY' then 'silent' else 'holds' end;
  return next;
end $function$;
comment on function security.entry_clause_copy_outcome_v1(uuid, uuid, jsonb, text, jsonb) is 'CF-247 s2291: what one stored copy of a course''s own page proves about its entry clause: proven, silent or holds, with the reason.';

create or replace function security.admit_now_entry_clause_proofs_v1(p_courses uuid[])
returns table(course_id uuid, provider_id uuid, evidence_id uuid, job_id uuid, url text, start_at integer, clause_length integer, clause text, reason text, detail jsonb)
language plpgsql stable set search_path to ''
as $function$
declare r record; pg record; z record; v_reason text; v_keys jsonb; v_seen jsonb; v_clauses text[]; v_build text := security.reader_build_intended_v1() ->> 'build';
        v_aud constant text := 'international';  -- CF-247 s2254: the audience security.course_entry_clause_submit_v1 writes
begin
  for r in
    select x.id rid, c.id, c.provider_id pid, c.lifecycle_status
      from (select distinct u id from unnest(coalesce(p_courses, '{}'::uuid[])) u where u is not null) x left join catalogue.courses c on c.id = x.id
     order by c.provider_id, x.id
  loop
    v_seen := '[]'; v_clauses := '{}';
    select null::uuid evidence_id, null::boolean is_bound, null::text source_url, null::uuid job_id, null::text reason, null::text stands, null::jsonb loc, null::jsonb info into pg;
    v_reason := case
      when r.id is null then 'COURSE_UNKNOWN'
      when r.lifecycle_status is distinct from 'active' then 'COURSE_NOT_ACTIVE'
      when exists (select 1 from catalogue.course_entry_requirements q where q.course_id = r.id and q.status = 'active'
                      and security.entry_audience_meets_v1(q.audience, v_aud) and q.provenance->>'contract' is distinct from 's2255') then 'ENTRY_ALREADY_LIVE'  -- CF-247 s2254
      when exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = r.id and m.field in ('entry_requirements', 'all')) then 'MANUAL_LOCK'
      when exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = r.id and i.field_code = 'course_entry_clause' and i.status = 'pending') then 'LAYER4_PENDING'
      when not exists (select 1 from pipeline.coverage_course_pages g where g.course_id = r.id and g.status = 'bound') then 'NO_BOUND_PAGE'
    end;
    if v_reason is null then
      v_keys := security.untether_entry_clause_keys_v1(r.pid);
      -- CF-247 s2291: the bound copy first, then the newest of each other address; the first one that proves the clause is the evidence
      for z in select k.evidence_id, k.is_bound, k.source_url, k.job_id, o.reason, o.stands, o.loc, o.info
                 from security.entry_clause_copies_v1(r.pid, r.id, v_keys) k cross join lateral security.entry_clause_copy_outcome_v1(r.pid, r.id, v_keys, v_build, to_jsonb(k)) o
                order by k.is_bound desc, k.captured_at desc nulls last, k.evidence_id loop
        v_seen := v_seen || jsonb_build_object('evidence_id', z.evidence_id, 'bound', z.is_bound, 'stands', z.stands, 'reason', coalesce(z.reason, 'CLAUSE_FOUND'));
        if z.stands = 'proven' then v_clauses := v_clauses || btrim(regexp_replace(z.loc->>'clause', '[[:space:]]+', ' ', 'g')); end if;
        -- the copy the answer is about: one that holds, before one that proves, before the bound one
        if pg.stands is null or pg.stands <> 'holds' and z.stands = 'holds' or pg.stands = 'silent' and z.stands = 'proven' then pg := z; end if;
        -- the page of record must be readable and this course's own, whatever another copy says
        if z.is_bound and z.stands = 'silent' and z.loc is null then exit; end if;
      end loop;
      v_reason := case when pg.stands <> 'proven' then pg.reason
                       when (select count(distinct x) from unnest(v_clauses) x) > 1 then 'CLAUSE_DIFFERS_BETWEEN_COPIES' else 'ROW_VERIFIED' end;
    end if;
    course_id := r.rid; provider_id := r.pid; evidence_id := pg.evidence_id; job_id := pg.job_id; url := pg.source_url;
    start_at := (pg.loc->>'start')::int; clause_length := (pg.loc->>'length')::int; clause := pg.loc->>'clause'; reason := v_reason;
    detail := case when pg.info is not null then pg.info when pg.loc is not null then pg.loc - 'clause' end;
    if jsonb_array_length(v_seen) > 1 then detail := coalesce(detail, '{}'::jsonb) || jsonb_build_object('copies', v_seen); end if;
    return next;
  end loop;
end $function$;

-- the writer holds by itself, whoever calls it
do $edit$
declare v_def text := pg_get_functiondef('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)'::regprocedure);
  a constant text := $a$  -- the clause re-slices from a complete page text reading on the copy's own bytes
$a$;
begin
  if (length(v_def) - length(replace(v_def, a, ''))) / length(a) <> 1 then raise exception 's2291: the place in the writer is not found exactly once'; end if;
  execute replace(v_def, a, $b$  -- CF-247 s2291: not from a domestic view, not from an address refused for the course, and not when this copy, or an own copy of the course that proves
  -- it, closes the course to international students or cannot be checked for that
  if security.d74_domestic_course_url_v2(c.provider_id, e.source_url) then return jsonb_build_object('ok', false, 'held', 'DOMESTIC_VIEW_SELECTED'); end if;
  if security.page_refused_v1(c.id, e.source_url) then return jsonb_build_object('ok', false, 'held', 'PAGE_REFUSED'); end if;
  if security.page_audience_outcome_v1(c.provider_id, e.id) is not null or exists (
       select 1 from security.entry_clause_copies_v1(c.provider_id, c.id, null) k cross join lateral security.entry_clause_copy_outcome_v1(c.provider_id, c.id, null, null, to_jsonb(k)) o
        where o.stands = 'holds' and o.reason like 'AUDIENCE\_%') then
    return jsonb_build_object('ok', false, 'held', 'AUDIENCE_NOT_OFFERED');
  end if;
$b$ || a);
end $edit$;

revoke all on function security.entry_clause_copies_v1(uuid, uuid, jsonb), security.entry_clause_copy_outcome_v1(uuid, uuid, jsonb, text, jsonb), security.untether_entry_clause_requests_v1(uuid),
  security.admit_now_entry_clause_proofs_v1(uuid[]) from public, anon, authenticated;

do $post$
begin
  if (select prosrc from pg_proc where oid = 'security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)'::regprocedure) not like '%entry_clause_copy_outcome_v1%' then
    raise exception 's2291 read-back: the writer does not check the copies'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2291.cron') then raise exception 's2291 read-back: the active jobs changed'; end if;
end $post$;
