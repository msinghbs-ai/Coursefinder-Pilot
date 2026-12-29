-- CF-247 s2281 EntryRank-OwnCopiesOfCourse (COORD-S1 release 460 section 3; S1-Acceptance finding 30 Dec 2026, 03:48 section 8; author lane S1-Build-2; S1-Build
-- numbers, merges and deploys, after s2255 and s2256). Database only: the reader container is asked the same question about more copies. Generic engine:
-- no country, university, address, course code, word, amount or date is written here.
--   s2255 reads a course's entry rank only on the copy the course is bound to. A course bound to another of its own pages is held although the page that
--   prints the rank is stored. The change:
--   (1) security.course_rank_copies_v1: the bound copy and, for each other address, the newest stored copy filed under the same course. Nothing is bound
--       or rebound. An address refused or blocked for the course (security.page_refused_v1) is left out whole, with every copy of it, and so are derived
--       text files: a refusal holds by itself (S1-Acceptance 30 Dec 2026, 05:02 section 4). The list of readings to ask for and the proofs take the
--       copies from here, so the two can never differ.
--   (2) security.course_rank_copy_outcome_v1: every check of s2255 on one copy, unchanged, each copy on its own (open, own site, not a domestic view, year
--       of the address, whole text, identity, international view, audience, signed reading of exactly this copy, year of the page and of the words).
--   (3) security.admit_now_course_rank_proofs_v1: the course's answer from its copies:
--       - the bound copy must be open, read and this course's own, as before;
--       - a copy of this course that says it is closed to international students, or that cannot be checked for it, holds the course, whichever copy
--         prints the rank;
--       - a copy of this course that is read and has no signed reading yet holds the course: another rank could stand on it;
--       - copies that prove different ranks hold it by name, RANK_DIFFERS_BETWEEN_COPIES;
--       - otherwise the copy that proves the rank is the evidence: the bound one first, then the newest. The table, live and withdrawn rows as before.
--   (4) The writer names the basis (bound_copy or own_copy) in the row and in the receipt. Nothing else in it changes.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting, rule row or schedule. No temporary objects. Nothing is written by this file.
-- Replaces: security.untether_course_entry_rank_requests_v1 and security.admit_now_course_rank_proofs_v1 (s2255), security.admit_now_course_rank_v1 (two
--           places: the basis)
-- Retires: nothing (security.course_rank_page_v1 stays; nothing calls it)
-- Guards: tests/uat/cf-247-s2281-entry-rank-own-copies-contract.spec.mjs; rolled-back database test supabase/tests/s2281_entry_rank_own_copies.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if to_regprocedure('security.course_rank_page_v1(uuid,uuid,jsonb)') is null or to_regprocedure('security.admit_now_course_rank_proofs_v1(uuid[],integer)') is null then
    raise exception 's2281 pre-flight: the entry rank of s2255 is not in place'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.admit_now_course_rank_proofs_v1(uuid[],integer)'::regprocedure) is distinct from 'fda863b21cbb2c4655c08b9bd761eb71'
     or (select md5(prosrc) from pg_proc where oid = 'security.untether_course_entry_rank_requests_v1(uuid)'::regprocedure) is distinct from '9c32e66fb10ce00ac69293ceebf33ed8' then
    raise exception 's2281 pre-flight: a function is not the text of s2255 this change replaces'; end if;
  perform set_config('s2281.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

create or replace function security.course_rank_copies_v1(p_provider uuid, p_course uuid, p_keys jsonb)
returns table(evidence_id uuid, is_bound boolean, captured_at timestamptz, source_url text, content_hash text, storage_path text, valid_to timestamptz, job_id uuid, printed text, input jsonb, ref jsonb)
language sql stable security definer set search_path to ''
as $function$
  -- the bound copy, then the newest open copy of each other address filed under this course that is not refused for it; each with its newest complete page text and the question asked
  with b as materialized (select gg.evidence_id from pipeline.coverage_course_pages gg where gg.course_id = p_course and gg.status = 'bound' order by gg.bound_at desc nulls last limit 1),
  be as materialized (select e.id, true is_bound, e.source_url from b join pipeline.evidence_artifacts e on e.id = b.evidence_id),
  f as materialized (select e.id, e.evidence_type, e.source_url, e.captured_at, lower(split_part(e.source_url, '#', 1)) address from pipeline.evidence_artifacts e
     where e.entity_id = p_course and e.storage_path is not null and coalesce(e.source_url, '') <> '' and coalesce(e.content_hash, '') ~ '^[0-9a-f]{64}$' and (e.valid_to is null or e.valid_to > now())),
  -- an address refused or blocked for this course, in any spelling its copies carry
  n as materialized (select distinct f.address from f where security.page_refused_v1(p_course, f.source_url) or security.page_refused_v1(p_course, split_part(f.source_url, '#', 1))),
  o as materialized (
    select distinct on (f.address) f.id, false is_bound from f
     where f.evidence_type is distinct from 'provider_course_page_text'  -- a text derived from a page, not the page
       and not exists (select 1 from be where lower(split_part(be.source_url, '#', 1)) = f.address) and not exists (select 1 from n where n.address = f.address)
     order by f.address, f.captured_at desc nulls last, f.id),
  g as (select be.id, be.is_bound from be union all select o.id, o.is_bound from o)
  select e.id, g.is_bound, e.captured_at::timestamptz, e.source_url, e.content_hash, e.storage_path, e.valid_to::timestamptz, t.job_id, t.printed, q.input, security.untether_course_entry_rank_ref_v1(p_keys, t.printed, q.input)
    from g join pipeline.evidence_artifacts e on e.id = g.id
    left join lateral (select r.job_id, r.output ->> 'text' printed from pipeline.reader_job_results r
                        where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from e.content_hash
                          and security.page_text_complete_v1(e.id, e.content_hash)
                        order by r.recorded_at desc, r.job_id limit 1) t on nullif(t.printed, '') is not null
    cross join (select jsonb_build_object('course', p_course, 'width', coalesce((regexp_match(pg_get_constraintdef(k.oid), 'length\(quote\) <= ([0-9]+)'))[1]::int, 0)) input
                  from pg_constraint k where k.conrelid = 'catalogue.course_entry_requirements'::regclass and k.conname = 'course_entry_requirements_quote_check') q
$function$;
comment on function security.course_rank_copies_v1(uuid, uuid, jsonb) is 'CF-247 s2281: the stored copies of a course''s own pages its entry rank may stand on: the bound one and the newest of each other address filed under it.';

create or replace function security.untether_course_entry_rank_requests_v1(p_provider uuid)
returns table(evidence_id uuid, intake_id uuid, printed text, keys jsonb, input jsonb, ref jsonb, today jsonb)
language sql stable security definer set search_path to ''
as $function$
  -- every active course of the university for whose level its own table is keyed by a rank, once for each of its copies that has a page text; intake_id holds
  -- the course (the lists' shared column). today is null: the database has no reading of its own
  with k as materialized (select security.untether_course_entry_rank_keys_v1(p_provider) keys)
  select pg.evidence_id, c.id, pg.printed, k.keys, pg.input, pg.ref, null::jsonb
    from k join catalogue.courses c on k.keys is not null and c.provider_id = p_provider and c.lifecycle_status = 'active' and exists (select 1 from security.course_rank_table_v1(c.id))
    cross join lateral security.course_rank_copies_v1(p_provider, c.id, k.keys) pg  -- CF-247 s2281
   where pg.printed is not null and security.provider_page_host_v1(p_provider, pg.source_url) = 'own'
$function$;

create or replace function security.course_rank_copy_outcome_v1(p_provider uuid, p_course uuid, p_year integer, p_keys jsonb, p_build text, p_copy jsonb)
returns table(reason text, stands text, loc jsonb, info jsonb)
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2281: every check of s2255 on one stored copy (p_copy: a row of security.course_rank_copies_v1). stands: "proven" (a rank for this year), "holds" (this
-- copy is the course's own and says, or may say, something against the rank), "silent" (it proves nothing here; another copy may)
declare v_ev uuid := (p_copy->>'evidence_id')::uuid; v_url text := p_copy->>'source_url'; v_text text := p_copy->>'printed'; v_ref jsonb := p_copy->'ref'; v_aud jsonb; v_ident jsonb; v_hold text;
begin
  stands := 'silent'; loc := null; info := null;
  reason := case
    when p_copy->>'storage_path' is null or coalesce(p_copy->>'content_hash', '') !~ '^[0-9a-f]{64}$' or (p_copy->>'valid_to' is not null and (p_copy->>'valid_to')::timestamptz <= now()) then 'COPY_NOT_OPEN'
    when security.provider_page_host_v1(p_provider, v_url) is distinct from 'own' then 'LINK_NOT_OWN_HOST'
    when security.d74_domestic_course_url_v2(p_provider, v_url) then 'DOMESTIC_VIEW_SELECTED'
    -- a year in the page's own address, as a whole part of it, is the year the page is for
    when exists (select 1 from regexp_split_to_table(split_part(split_part(v_url, '#', 1), '?', 1), '/') s where s ~ '^(19|20)[0-9]{2}$' and s::int is distinct from p_year) then 'ADDRESS_OF_ANOTHER_YEAR'
    when v_text is null then 'PAGE_TEXT_NOT_READ'
  end;
  if reason is not null then return next; return; end if;
  select jsonb_build_object('n', count(*), 'this', bool_and(i.course_id = p_course)) into v_ident from security.course_identity_v2(p_provider, v_ev) i;
  if coalesce((v_ident->>'n')::int, 0) <> 1 or (v_ident->>'this')::boolean is distinct from true then reason := 'IDENTITY_NOT_THIS_COURSE'; info := v_ident; return next; return; end if;
  -- this course's own page: closed to international students (the university's own not_offered wording), or not checkable for it, holds the course
  v_aud := security.page_audience_outcome_v1(p_provider, v_ev);
  if v_aud is not null then reason := 'AUDIENCE_' || upper(coalesce(v_aud->>'outcome', 'unread')); stands := 'holds'; info := v_aud; return next; return; end if;
  -- the rank answers international students, so the page must be theirs: the newest fields reading of this copy's own bytes says so
  if (select x.output->'international_view' from pipeline.reader_job_results x where x.evidence_id = v_ev and x.route = 'fields_v1' and x.status = 'ok' and x.evidence_sha256 = p_copy->>'content_hash'
       order by x.recorded_at desc limit 1) is distinct from 'true'::jsonb then reason := 'INTERNATIONAL_VIEW_NOT_PROVED'; return next; return; end if;
  -- the container's signed reading of exactly this text, course and rule keys, on the confirmed reader build. There is no other reading
  select security.untether_course_entry_rank_shape_v1(a.answer) into loc from pipeline.untether_op_answers a
   where a.operation = 'course_entry_rank' and a.copy_digest = v_ref ->> 'copy' and a.registration = v_ref ->> 'registration' and a.rule_set_version = v_ref ->> 'rules' and a.reader_build = p_build;
  v_hold := loc->>'hold';
  if loc is null then reason := 'NO_SIGNED_READING'; stands := 'holds';
  elsif v_hold is not null then
    -- a page that prints no such words, or no year, says nothing about the rank; a rank it prints in a way that cannot be taken holds
    reason := v_hold; stands := case when v_hold = 'NO_RANK_PRINTED' or v_hold = 'PAGE_YEAR_NOT_PRINTED' then 'silent' else 'holds' end;
  elsif substr(v_text, (loc->>'start')::int, (loc->>'length')::int) is distinct from loc->>'quote' or length(loc->>'quote') > (p_copy #>> '{input,width}')::int
        or coalesce(loc->>'rank', '') !~ '^[0-9]{1,2}(\.[0-9]{1,2})?$' or loc->'audience' is distinct from p_keys #> '{aer.course_rank_audience,0}' then reason := 'SIGNED_READING_NOT_ON_COPY'; stands := 'holds';
  elsif loc->'page_years' <> '[]'::jsonb and loc->'page_years' is distinct from jsonb_build_array(p_year) then reason := 'PAGE_OF_ANOTHER_YEAR';
  elsif exists (select 1 from jsonb_array_elements(loc->'near_years') y where y is distinct from to_jsonb(p_year)) then reason := 'RANK_OF_ANOTHER_YEAR';
  else reason := null; stands := 'proven';
  end if;
  return next;
end $function$;
comment on function security.course_rank_copy_outcome_v1(uuid, uuid, integer, jsonb, text, jsonb) is 'CF-247 s2281: what one stored copy of a course''s own page proves about its entry rank: proven, silent or holds, with the reason.';

create or replace function security.admit_now_course_rank_proofs_v1(p_courses uuid[], p_year integer)
returns table (course_id uuid, provider_id uuid, evidence_id uuid, job_id uuid, url text, start_at integer, quote_length integer, quote text, printed_rank text, band text, audience text, reason text, detail jsonb)
language plpgsql
stable
set search_path = ''
as $p$
declare r record; pg record; z record; v_loc jsonb; v_info jsonb; v_reason text; v_keys jsonb; v_bands text[]; v_live text[]; v_back jsonb; v_seen jsonb; v_ranks numeric[]; v_build text := security.reader_build_intended_v1() ->> 'build';
begin
  for r in
    select x.id rid, c.id, c.provider_id pid, c.lifecycle_status
      from (select distinct u id from unnest(coalesce(p_courses, '{}'::uuid[])) u where u is not null) x left join catalogue.courses c on c.id = x.id
     order by c.provider_id, x.id
  loop
    v_loc := null; v_info := null; v_bands := null; v_live := null; v_back := null; v_seen := '[]'; v_ranks := '{}';
    select null::uuid evidence_id, null::boolean is_bound, null::text source_url, null::uuid job_id, null::jsonb ref, null::text reason, null::text stands, null::jsonb loc, null::jsonb info into pg;
    v_keys := security.untether_course_entry_rank_keys_v1(r.pid);
    v_reason := case
      when r.id is null then 'COURSE_UNKNOWN'
      when r.lifecycle_status is distinct from 'active' then 'COURSE_NOT_ACTIVE'
      when v_keys is null then 'RANK_RULES_NOT_SET'
      when exists (select 1 from pipeline.manual_locks m where (m.entity = 'course' and m.entity_id = r.id or m.entity = 'provider' and m.entity_id = r.pid) and m.field in ('entry_requirements', 'all')) then 'MANUAL_LOCK'
      when not exists (select 1 from pipeline.coverage_course_pages g where g.course_id = r.id and g.status = 'bound') then 'NO_BOUND_PAGE'
    end;
    if v_reason is null then
      -- CF-247 s2281: the bound copy first, then the newest of each other address; the first one that proves the rank is the evidence
      for z in select k.evidence_id, k.is_bound, k.source_url, k.job_id, k.ref, o.reason, o.stands, o.loc, o.info
                 from security.course_rank_copies_v1(r.pid, r.id, v_keys) k cross join lateral security.course_rank_copy_outcome_v1(r.pid, r.id, p_year, v_keys, v_build, to_jsonb(k)) o
                order by k.is_bound desc, k.captured_at desc nulls last, k.evidence_id loop
        v_seen := v_seen || jsonb_build_object('evidence_id', z.evidence_id, 'bound', z.is_bound, 'stands', z.stands, 'reason', z.reason, 'rank', z.loc->>'rank');
        if z.stands = 'proven' then v_ranks := v_ranks || (z.loc->>'rank')::numeric; end if;
        -- the copy the answer is about: one that holds, before one that proves, before the bound one
        if pg.stands is null or pg.stands <> 'holds' and z.stands = 'holds' or pg.stands = 'silent' and z.stands = 'proven' then pg := z; end if;
        -- the page of record must be readable and this course's own, whatever another copy says
        if z.is_bound and z.stands = 'silent' and z.loc is null and z.reason <> 'INTERNATIONAL_VIEW_NOT_PROVED' then pg := z; exit; end if;
      end loop;
      v_loc := pg.loc; v_info := pg.info;
      v_reason := case when pg.stands <> 'proven' then pg.reason
                       when (select count(distinct n) from unnest(v_ranks) n) > 1 then 'RANK_DIFFERS_BETWEEN_COPIES' end;
    end if;
    if v_reason is null then
      -- the same university's own table at exactly this rank; the band is kept as the table writes it
      select array_agg(distinct b.band) into v_bands from security.course_rank_table_v1(r.id) b where b.band::numeric = (v_loc->>'rank')::numeric;
      if coalesce(cardinality(v_bands), 0) <> 1 then v_reason := 'RANK_NOT_ON_OWN_TABLE';
      else
        select array_agg(distinct q.benchmark_band) into v_live from catalogue.course_entry_requirements q
         where q.course_id = r.id and q.status = 'active' and q.benchmark_band is not null and q.audience in ('international', 'all');
        -- a rank taken back stays out, on this copy and on any other: it comes back only by the restore route, which is a decision with its own receipt.
        -- Another rank printed later is another reading and is judged on its own
        select jsonb_agg(q.id order by q.updated_at desc) into v_back from catalogue.course_entry_requirements q
         where q.course_id = r.id and q.status <> 'active' and q.provenance->>'contract' = 's2255' and q.benchmark_band = v_bands[1];
        v_reason := case when v_live = v_bands then 'BAND_ALREADY_LIVE' when v_live is not null then 'ANOTHER_BAND_LIVE' when v_back is not null then 'RANK_WITHDRAWN_BEFORE' else 'ROW_VERIFIED' end;
      end if;
    end if;
    course_id := r.rid; provider_id := r.pid; evidence_id := pg.evidence_id; job_id := pg.job_id; url := pg.source_url;
    start_at := (v_loc->>'start')::int; quote_length := (v_loc->>'length')::int; quote := v_loc->>'quote'; printed_rank := v_loc->>'rank'; band := case when cardinality(v_bands) = 1 then v_bands[1] end;
    audience := v_loc->>'audience'; reason := v_reason;
    detail := case when v_info is not null then v_info when v_reason = 'ANOTHER_BAND_LIVE' then jsonb_build_object('live', to_jsonb(v_live)) when v_reason = 'RANK_WITHDRAWN_BEFORE' then jsonb_build_object('withdrawn_rows', v_back)
                   when v_loc is not null then (v_loc - 'quote') || jsonb_build_object('answer', pg.ref || jsonb_build_object('operation', 'course_entry_rank', 'reader_build', v_build), 'basis', case when pg.is_bound then 'bound_copy' else 'own_copy' end) end;
    if jsonb_array_length(v_seen) > 1 then detail := coalesce(detail, '{}'::jsonb) || jsonb_build_object('copies', v_seen); end if;
    return next;
  end loop;
end $p$;

-- the writer: the basis of the copy the rank stands on, in the row and in the receipt
do $edit$
declare v_def text := pg_get_functiondef('security.admit_now_course_rank_v1(uuid[],integer,text)'::regprocedure); a constant text := $a$'basis', 'bound_copy'$a$;
begin
  if (length(v_def) - length(replace(v_def, a, ''))) / length(a) <> 2 then raise exception 's2281: the basis is not found exactly twice in the writer'; end if;
  execute replace(v_def, a, $b$'basis', coalesce(item.detail->>'basis', 'bound_copy')$b$);
end $edit$;

revoke all on function security.course_rank_copies_v1(uuid, uuid, jsonb), security.course_rank_copy_outcome_v1(uuid, uuid, integer, jsonb, text, jsonb), security.untether_course_entry_rank_requests_v1(uuid),
  security.admit_now_course_rank_proofs_v1(uuid[], integer), security.admit_now_course_rank_v1(uuid[], integer, text) from public, anon, authenticated;

do $post$
begin
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('security', 'public', 'pipeline') and p.proname <> 'course_rank_page_v1' and p.prosrc ~ 'course_rank_page_v1\s*\(') then
    raise exception 's2281 read-back: a function still takes the bound copy only'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2281.cron') then raise exception 's2281 read-back: the active jobs changed'; end if;
end $post$;
