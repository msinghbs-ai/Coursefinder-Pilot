-- CF-247 s2340 AdmitNow-FeePageByExactTitle (COORD-S1 release 569 section 2; author lane S1-Build-2; S1-Build numbers, merges and deploys). Database only. Generic engine: no university, address,
-- code, amount or year is written here.
--   Some universities print the fee on a second page of the course, declared by the fees version (page_view), and that page prints no register code. The fee writer took such a page only by its
--   printed register code, so a proved fee could not be written. Start dates already accept the course by any step of the one identity check (s2240).
--   (1) security.fee_view_named_course_v1: the course a stored fee page names, only when the page prints no register code of any course and the one identity check (security.course_identity_outcome_v2)
--       matches one active course by the university's own code or its exact, unique name. "Prints no code" is asked three ways, and each must hold: the reading carries none; the signed text of the same
--       stored bytes lists none; and no word of that text is the registration of another course, of any university, in the country's register. No signed text, or a country with no register: no answer.
--   (2) security.field_view_bound_course_v1 (fees only): the page's address must belong to the bound page of exactly one course, as before, and that course must be the one the page names. A page
--       that prints any register code goes the old way: its code must be the course's own. Start dates are not changed.
--   (3) security.reader_job_admit_fees_v1: a name or own-code proof counts on such a page too. A fee taken this way is held by name for every answer of the level check but OK (a whole-course price
--       whose range is not set is held FEE_LEVEL_BAND_MISSING, as the D74 proof holds it). Fees of every other page are judged exactly as before. The note of the fee row says how the course was named.
--   Version, signature, own host, international view, audience, locks, fence, year and newest-copy checks all stand unchanged.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, no setting, no rule row, no temporary objects. Nothing is written or switched on by this file. Spend: none.
-- Replaces: security.field_view_bound_course_v1 (md5 2946c857) and security.reader_job_admit_fees_v1 (md5 3fd32490), each the live text with only the marked places changed
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2340-fee-page-by-exact-title-contract.spec.mjs; rolled-back database test supabase/tests/s2340_fee_page_by_exact_title.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.field_view_bound_course_v1(text,uuid,uuid,jsonb)'::regprocedure)) is distinct from '2946c85769cfa556ec7d9620f4eb9903'
     or md5(pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure)) is distinct from '3fd32490511783044be8c133f1c402b9' then
    raise exception 's2340 pre-flight: the fee writer is not the live definition this change reads'; end if;
  if md5(pg_get_functiondef('security.course_identity_outcome_v2(uuid,uuid)'::regprocedure)) is distinct from '2970453732e470e2f4e64b1bd67006aa' then
    raise exception 's2340 pre-flight: the identity check is not the live definition this change reads'; end if;
  if exists (select 1 from catalogue.course_registrations cr where cr.registration_code <> upper(btrim(cr.registration_code)) or cr.scheme <> lower(cr.scheme)) then
    raise exception 's2340 pre-flight: a register code is not stored trimmed and in capitals, so the word check would miss it'; end if;
end $pre$;

create function security.fee_view_named_course_v1(p_provider uuid, p_evidence uuid, p_output jsonb)
returns uuid
language plpgsql stable security definer set search_path to ''
as $function$
-- CF-247 s2340: the course a stored fee page names by the university's own code or its exact, unique name, when the page prints no register code of any course; else null
declare v_schemes text[] := security.course_register_schemes_v1(p_provider); v_list jsonb; v_hash text; v_text jsonb; v_words text[]; o record;
begin
  if p_provider is null or p_evidence is null or jsonb_typeof(p_output) is distinct from 'object' or coalesce(cardinality(v_schemes), 0) = 0 then return null; end if;
  -- the reading prints no register code
  if nullif(btrim(coalesce(security.read_register_code_v1(p_provider, p_output), '')), '') is not null then return null; end if;
  v_list := security.read_register_code_list_v1(p_provider, p_output);
  if coalesce(jsonb_typeof(v_list), 'null') <> 'null' and v_list <> '[]'::jsonb then return null; end if;
  -- the signed text of the same stored bytes lists none
  select e.content_hash into v_hash from pipeline.evidence_artifacts e where e.id = p_evidence and e.storage_path is not null and e.content_hash is not null;
  if v_hash is null then return null; end if;
  select r.output into v_text from pipeline.reader_job_results r
   where r.evidence_id = p_evidence and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 = v_hash
     and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route and i.result_reader_version = r.reader_version and i.fenced)
   order by r.recorded_at desc limit 1;
  if nullif(btrim(coalesce(v_text ->> 'text', '')), '') is null then return null; end if;
  if exists (select 1 from jsonb_array_elements(case when jsonb_typeof(v_text -> 'codes') = 'array' then v_text -> 'codes' else '[]'::jsonb end) x
              where lower(x ->> 'kind') = any (v_schemes)) then return null; end if;
  -- the course by the one identity check: the own code (step 2) or the exact, unique name (step 3)
  select i.outcome, i.course_id, i.step into o from security.course_identity_outcome_v2(p_provider, p_evidence) i limit 1;
  if o.outcome is distinct from 'matched' or o.course_id is null or coalesce(o.step, 0) not in (2, 3) then return null; end if;
  -- no word of the text is the registration of another course, printed without its label; a shorter number can be a year, a postcode or an amount
  -- (codes are stored trimmed and in capitals; the lookup index on scheme and code answers)
  v_words := array(select distinct w from regexp_split_to_table(upper(v_text ->> 'text'), '[^A-Z0-9]+') w where length(w) >= 6);  -- fixed: shortest code told apart from a plain number
  if exists (select 1 from catalogue.course_registrations cr where cr.scheme = any (v_schemes) and cr.registration_code = any (v_words)
                and not exists (select 1 from catalogue.course_registrations own
                                 where own.course_id = o.course_id and own.scheme = cr.scheme and own.registration_code = cr.registration_code)) then return null; end if;
  return o.course_id;
end $function$;
comment on function security.fee_view_named_course_v1(uuid, uuid, jsonb) is 'CF-247 s2340: the course a stored fee page names by the university''s own code or its exact, unique name (security.course_identity_outcome_v2, step 2 or 3), only when the page prints no register code of any course; otherwise null.';
revoke all on function security.fee_view_named_course_v1(uuid, uuid, jsonb) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION security.field_view_bound_course_v1(p_module text, p_job uuid, p_evidence uuid, p_output jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a pipeline.evidence_artifacts; v_prov uuid; v_act int; v_act_sha text; v_pv jsonb; v_mp jsonb; v_yr text; v_path text; v_hits uuid[]; v_named uuid;
begin
  if p_module is null or p_module not in ('fees', 'intakes') or p_job is null or p_evidence is null or p_output is null then return null; end if;
  -- a fee read without a fee object names no course for the fee writers
  if p_module = 'fees' and jsonb_typeof(p_output -> 'fee') is distinct from 'object' then return null; end if;
  -- the view's marker: the read reports the international view
  if p_output -> 'international_view' is distinct from 'true'::jsonb then return null; end if;
  -- a copy that is itself a bound page takes the unchanged route
  if exists (select 1 from pipeline.coverage_course_pages b where b.evidence_id = p_evidence and b.status = 'bound') then return null; end if;
  select * into a from pipeline.evidence_artifacts e where e.id = p_evidence;
  if a.id is null or a.content_hash is null or nullif(btrim(coalesce(a.source_url, '')), '') is null then return null; end if;
  -- a fenced (signed) item of this copy in this job, whose result is a successful read of these exact stored bytes
  if not exists (select 1 from pipeline.reader_job_items it
                   join pipeline.reader_job_results r on r.evidence_id = it.evidence_id and r.route = it.route and r.reader_version = it.result_reader_version
                  where it.job_id = p_job and it.evidence_id = p_evidence and it.fenced
                    and r.status = 'ok' and r.evidence_sha256 = a.content_hash) then
    return null;
  end if;
  -- the university: the copy's own entity (a university, or a course of it)
  v_prov := coalesce((select p.id from catalogue.providers p where p.id = a.entity_id),
                     (select c.provider_id from catalogue.courses c where c.id = a.entity_id));
  if v_prov is null then return null; end if;
  -- the switched-on version of the module, its declared view, and the job's manifest under it (number or the same full digest)
  select s.active_version, encode(sha256(convert_to(v.mapping::text, 'UTF8')), 'hex'), v.mapping -> 'page_view' into v_act, v_act_sha, v_pv
    from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions v on v.provider_id = s.provider_id and v.version = s.active_version
   where s.provider_id = v_prov and s.module = p_module and s.active_version is not null;
  if v_act is null or jsonb_typeof(v_pv) is distinct from 'object' or coalesce(v_pv ->> 'type', '') not in ('data_path', 'query') then return null; end if;
  select x into v_mp from pipeline.reader_job_manifests m,
         jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) x
   where m.job_id = p_job and x ->> 'provider_id' = v_prov::text limit 1;
  if v_mp is null or not (v_mp ->> 'mapping_version' = v_act::text or v_mp ->> 'mapping_sha256' = v_act_sha) then return null; end if;
  if security.provider_page_host_v1(v_prov, a.source_url) is distinct from 'own' then return null; end if;
  if v_pv ->> 'type' = 'query' and not security.page_view_declared_v1(v_prov, a.source_url) then return null; end if;
  v_yr := coalesce(security.reader_rule_v1(v_prov, 'all', 'path_year_segment', to_jsonb('exact'::text)) #>> '{}', 'exact');
  v_path := regexp_replace(lower(coalesce(substring(split_part(split_part(a.source_url, '#', 1), '?', 1) from '^https?://[^/?#]+(/[^?#]*)'), '')), '/+$', '');
  -- CF-247 s2340: a declared fee page that prints no register code of any course names its course by the one identity check (the university's own
  -- code or the exact, unique name)
  if p_module = 'fees' then v_named := security.fee_view_named_course_v1(v_prov, p_evidence, p_output); end if;
  select array_agg(distinct g.course_id) into v_hits
    from pipeline.coverage_course_pages g
    join catalogue.courses c on c.id = g.course_id
    cross join lateral (select substring(case when v_yr = 'ignored' then regexp_replace(b.p, '/20[0-9]{2}$', '') else b.p end  -- fixed: a year path segment is four digits
                                         from '/([^/]+)$') s
                          from (select regexp_replace(lower(coalesce(substring(split_part(split_part(g.url, '#', 1), '?', 1) from '^https?://[^/?#]+(/[^?#]*)'), '')), '/+$', '') p) b) sl
   where g.provider_id = v_prov and g.status = 'bound' and g.evidence_id is distinct from p_evidence
     and sl.s is not null and position('/' || sl.s || '/' in v_path || '/') > 0
     and security.d74_same_course_page_v2(v_prov, g.url, a.source_url)
     and (v_pv ->> 'type' <> 'data_path' or v_path ~ coalesce(security.page_view_data_path_rx_v1(v_pv ->> 'template', sl.s), '^$.'))
     and case when p_module = 'fees'
              then nullif(btrim(coalesce(c.course_code, '')), '') is not null
                   and (upper(coalesce(p_output ->> 'cricos', '')) = upper(btrim(c.course_code)) or v_named is not null)
              else security.intake_read_names_course_v1(g.course_id, c.course_code, p_output, g.url) end;
  if coalesce(cardinality(v_hits), 0) <> 1 then return null; end if;
  -- CF-247 s2340: the one course whose page this address belongs to must be the very course the page names; an address of two courses names none
  if v_named is not null and v_hits[1] is distinct from v_named then return null; end if;
  return v_hits[1];
end $function$;

CREATE OR REPLACE FUNCTION security.reader_job_admit_fees_v1(p_job uuid, p_fence jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- the trusted caller's step after a fields job: each reading whose fee was found and whose printed register code is the course's own becomes a row for the native
-- GDAM writer (Stage 3: C26 period, C27 VET, C28 proof, locks, fence, C29, C30); the container never writes canonical data
-- s1604: each row carries the time its page was read (read_at), so a value written after it is kept
-- CF-247 s2151 (release 115b): a reading with year_basis fee_schedule (the page prints no year) is written only when the university's registered fee
-- list proves the year (security.fee_page_schedule_year_v1), marked indicative; both evidence ids are kept in pipeline.fee_page_year_proofs
declare j pipeline.reader_jobs%rowtype; v_rows jsonb; v_held jsonb; v_out jsonb;
begin
  select * into j from pipeline.reader_jobs x where x.id = p_job;
  if j.id is null or j.route not in ('fields_v1', 'crawl_page', 'reparse') then raise exception 'INVALID_INPUT: a fields job is required' using errcode = '22023'; end if;
  perform security.typed_job_record_v1(p_job);  -- CF-247 s1966 part 2: the typed outcomes of the job, recorded once
  with base as (
    select r.output, r.evidence_id, r.recorded_at, g.course_id, c.provider_id, c.course_code, g.bound_evidence_id, g.bound_url,
           (r.output->'fee'->>'year_basis') is not distinct from 'fee_schedule' sy,
           -- CF-247 s2224 stage 5 (release 347 §2): the identity outcome acts first. Only "matched" for this very course goes on: a contradiction or an
           -- ambiguity is held and no proof is refused, each with its named reason; an empty identity is never matched and no single printed code is
           -- read in its place. A name or own-code match (step 2 or 3) counts only on the course's bound page itself (stage 3, release 337 §2), or
           -- (CF-247 s2340) on its declared fee page when that page prints no register code of any course (security.fee_view_named_course_v1).
           -- T20.4 (release 385 §2): a university whose country has no active admission row goes on to the writer, which holds it
           -- COUNTRY_NOT_CONFIGURED and writes nothing, the same reason and order as D74 (country first); identity is not read for it here
           case when (select security.provider_country_currency_v1(c.provider_id)) is null then null
                when idn.id_outcome is null then 'IDENTITY_REFUSED:no_identity_outcome'
                when idn.id_outcome = 'hold' then 'IDENTITY_HELD:' || coalesce(idn.id_reason, '')
                when idn.id_outcome is distinct from 'matched' then 'IDENTITY_REFUSED:' || coalesce(idn.id_reason, '')
                when idn.id_course is distinct from g.course_id then 'IDENTITY_HELD:identity_names_another_course'
                when idn.id_step > 1 and r.evidence_id is distinct from g.bound_evidence_id and not nm.by_name then 'IDENTITY_REFUSED:name_proof_not_on_bound_page' end id_block,
           nm.by_name,
           -- CF-247 s2182 T09, stage 5 (release 347 §3): read with the fees settings version that is active; otherwise held by name, never left out unlisted
           coalesce(security.d74_job_mapping_active_v1(c.provider_id, p_job, 'fees'), false) map_ok,
           -- CF-247 s1966 part 2; s2224 stage 6 (release 349 §1): a reading the typed check does not admit is listed by name (TYPED_HELD), never
           -- left out unlisted
           coalesce(security.typed_allows_v1(p_job, r.evidence_id, g.course_id, c.provider_id, 'fees', 1, r.output->'fee'->>'amount'), false) typed_ok
      from pipeline.reader_job_item_results r
      -- CF-247 s2167 (release 147): the course's bound page, or the bound page whose switched-on fees view this signed copy is
      join lateral (select g0.course_id, g0.evidence_id bound_evidence_id, g0.url bound_url
                      from pipeline.coverage_course_pages g0 where g0.evidence_id = r.evidence_id and g0.status = 'bound'
                    union all
                    (select g1.course_id, g1.evidence_id, g1.url
                       from (select security.field_view_bound_course_v1('fees', r.job_id, r.evidence_id, r.output) cid) vw
                       join pipeline.coverage_course_pages g1 on g1.course_id = vw.cid and g1.status = 'bound'
                      order by g1.bound_at desc nulls last limit 1)) g on true
      join catalogue.courses c on c.id = g.course_id
      -- CF-247 s2224 stage 3 (release 337 §2, 344 §2), stage 5 (release 347 §2): the identity outcome of the stored copy, steps 1 to 3
      -- (security.course_identity_outcome_v2: one row, matched, hold or refuse)
      left join lateral (select o.outcome id_outcome, o.reason id_reason, o.course_id id_course, o.step id_step
                           from security.course_identity_outcome_v2(c.provider_id, r.evidence_id) o limit 1) idn on true
      -- CF-247 s2340: a copy other than the bound page is tied to a course only by security.field_view_bound_course_v1. When its reading carries no register code, that function gave the course by
      -- security.fee_view_named_course_v1: the page names it by its own code or exact name and prints no register code of any course
      cross join lateral (select coalesce(idn.id_step > 1, false) and r.evidence_id is distinct from g.bound_evidence_id
                                 and nullif(btrim(coalesce(security.read_register_code_v1(c.provider_id, r.output), '')), '') is null by_name) nm
     where r.job_id = p_job and r.status = 'ok' and r.output->'fee' is not null and jsonb_typeof(r.output->'fee') = 'object'
       and (r.output->'fee'->>'year') ~ '^[0-9]{4}$'
       -- CF-247 s2183 T10: a reading whose year or amount has not the form D74 accepts is left out and listed (malformed_readings), never corrected
       and (r.output->'fee'->>'amount' is null or r.output->'fee'->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$')
       and (jsonb_typeof(p_fence->'scope_courses') is distinct from 'array' or p_fence->'scope_courses' ? g.course_id::text)  -- CF-247 s2117: the write scope
  ), chk0 as (
    select b.*, case when b.sy then security.fee_page_schedule_year_v1(b.provider_id, b.course_id, (b.output->'fee'->>'year')::int,
                                                                       case when b.output->'fee'->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (b.output->'fee'->>'amount')::numeric end) end ck,
           -- CF-247 s2182 T07 (b): the level band D74 asks (security.d74_fee_level_reason_v2); a fee outside it is held, never written
           -- CF-247 s2340: its answer is kept, so that a fee page read by name is held for every answer but OK
           security.d74_fee_level_reason_v2(b.course_id, case when b.output->'fee'->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (b.output->'fee'->>'amount')::numeric end,
                                            coalesce(b.output->>'fee_period', 'year')) level_reason,
           -- CF-247 s2224 stage 4 (release 346 §1), stage 6 (release 349 §1): the audience check of the course's signed bound page (rule key
           -- all.audience_patterns, label not_offered; configuration): every outcome but null is held with a named reason, never written
           security.page_audience_outcome_v1(b.provider_id, b.bound_evidence_id) aud
      from base b
  ), chk as (
    select k0.*,
           case when k0.aud is null then null
                when k0.aud->>'outcome' = 'hold' then 'AUDIENCE_PATTERN_INVALID:' || coalesce(k0.aud->>'detail', '')
                when k0.aud->>'outcome' = 'unread' then 'AUDIENCE_UNREAD:' || coalesce(k0.aud->>'reason', '')
                -- a declared international view (a copy other than the bound page, claiming the international view) that the signed course page contradicts
                when k0.evidence_id is distinct from k0.bound_evidence_id
                  then 'INTERNATIONAL_VIEW_CONTRADICTED:bound page ' || coalesce(k0.bound_evidence_id::text, '') || ' prints: ' || coalesce(k0.aud->>'words', '')
                else 'NOT_OFFERED_TO_INTERNATIONAL:bound page ' || coalesce(k0.bound_evidence_id::text, '') || ' prints: ' || coalesce(k0.aud->>'words', '') end no_offer,
           coalesce(k0.level_reason = 'FEE_OUTSIDE_LEVEL_BAND', false) or (k0.by_name and k0.level_reason is distinct from 'OK') off_level
      from chk0 k0
  )
  select coalesce(jsonb_agg(jsonb_build_object('course_id', k.course_id, 'fee_year', (k.output->'fee'->>'year')::int, 'amount', (k.output->'fee'->>'amount')::numeric,
           'period', coalesce(k.output->>'fee_period', 'year'), 'source_id', security.coverage_sweep_source(k.provider_id), 'evidence_id', k.evidence_id,
           'row_text', k.output->'fee'->>'quote', 'source_fee_key', lower(coalesce(nullif(btrim(security.read_register_code_v1(k.provider_id, k.output)), ''), btrim(k.course_code))) || ':international:' || coalesce(k.output->'fee'->>'year', '') || ':' || coalesce(k.output->>'fee_period', 'year') || ':page',
           'read_at', k.recorded_at, 'bound_evidence_id', k.bound_evidence_id,
           'notes', case when k.evidence_id is distinct from k.bound_evidence_id
                         then 'declared fees view of the bound page ' || coalesce(k.bound_url, '') || ' (evidence ' || coalesce(k.bound_evidence_id::text, '')
                              || '), read from the stored copy ' || k.evidence_id::text || ' | ' else '' end
                    || case when k.by_name then 'the fee page prints no register code; its own course code or exact name names the course | ' else '' end
                    || case when k.sy then 'indicative: the course page prints no year; year ' || (k.output->'fee'->>'year') || ' from the university''s fee list '
                                        || (k.ck->>'schedule_key') || ' (evidence ' || (k.ck->>'schedule_evidence_id') || '), which prints the same amount | ' else '' end
                    || 'reader container job ' || p_job::text || ' (' || j.reader_version || '): ' || coalesce(k.output->'fee'->>'quote', ''),
           'year_from_schedule', case when k.sy then k.ck end)) filter (where k.id_block is null and k.map_ok and k.no_offer is null and k.typed_ok and not k.off_level and (not k.sy or coalesce((k.ck->>'ok')::boolean, false))), '[]'::jsonb),
         coalesce(jsonb_agg(jsonb_build_object('course_id', k.course_id, 'evidence_id', k.evidence_id, 'amount', k.output->'fee'->>'amount',
                                               'reason', case when k.id_block is not null then split_part(k.id_block, ':', 1) when not k.map_ok then 'MAPPING_VERSION_NOT_ACTIVE'
                                                              when k.no_offer is not null then split_part(k.no_offer, ':', 1) when not k.typed_ok then 'TYPED_HELD'
                                                              when k.off_level then coalesce(k.level_reason, 'FEE_LEVEL_BAND_MISSING') else k.ck->>'reason' end,
                                               'detail', case when k.id_block is not null then substr(k.id_block, strpos(k.id_block, ':') + 1)
                                                              when not k.map_ok then 'the job was not read with the university''s active fees settings version'
                                                              when k.no_offer is not null then substr(k.no_offer, strpos(k.no_offer, ':') + 1)
                                                              when not k.typed_ok then 'the typed check did not admit this reading' else k.ck->>'detail' end))
                  filter (where k.id_block is not null or not k.map_ok or k.no_offer is not null or not k.typed_ok or k.off_level or k.sy and not coalesce((k.ck->>'ok')::boolean, false)), '[]'::jsonb)
    into v_rows, v_held
    from chk k;
  v_out := security.native_fee_admit_v1(v_rows, p_fence, 'reader_job:' || p_job::text);
  insert into pipeline.fee_page_year_proofs as p (fee_id, course_id, fee_year, amount, page_evidence_id, schedule_key, schedule_evidence_id, job_id)
  select distinct on ((x->>'fee_id')::uuid) (x->>'fee_id')::uuid, (w->>'course_id')::uuid, (w->>'fee_year')::int, (w->>'amount')::numeric, (w->>'evidence_id')::uuid,
         w->'year_from_schedule'->>'schedule_key', (w->'year_from_schedule'->>'schedule_evidence_id')::uuid, p_job
    from jsonb_array_elements(coalesce(v_out->'rows', '[]'::jsonb)) x
    join jsonb_array_elements(v_rows) w on w->>'course_id' = x->>'course_id' and w->>'source_fee_key' = x->>'source_fee_key'
   where jsonb_typeof(w->'year_from_schedule') = 'object' and x->>'outcome' in ('admitted', 'unchanged') and x->>'fee_id' is not null
   order by (x->>'fee_id')::uuid, (w->>'evidence_id')
  on conflict (fee_id) do update set amount = excluded.amount, page_evidence_id = excluded.page_evidence_id, schedule_key = excluded.schedule_key,
                                     schedule_evidence_id = excluded.schedule_evidence_id, job_id = excluded.job_id, recorded_at = now();
  -- CF-247 s2167 (release 147): the rows read from a declared view name both the view copy and the bound page
  return v_out || jsonb_build_object('page_fee_year_held', v_held,
    -- CF-247 s2183 T10: the readings left out because their year or amount is malformed; the other readings of the job go on
    'malformed_readings', coalesce((select jsonb_agg(r.evidence_id order by r.evidence_id) from pipeline.reader_job_item_results r
       where r.job_id = p_job and r.status = 'ok' and jsonb_typeof(r.output->'fee') = 'object' and (r.output->'fee'->>'year') is not null
         and (r.output->'fee'->>'year' !~ '^[0-9]{4}$' or r.output->'fee'->>'amount' !~ '^[0-9]{1,9}([.][0-9]{1,2})?$')), '[]'::jsonb),
    -- CF-247 s2182 T09: the universities whose readings were not made with their active fees version, so none of their fees was written
    'mapping_version_held', coalesce((select jsonb_agg(distinct m->>'provider_id') from pipeline.reader_job_manifests mf
        cross join lateral jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) m
       where mf.job_id = p_job and pg_input_is_valid(m->>'provider_id', 'uuid')
         and not security.d74_job_mapping_active_v1((m->>'provider_id')::uuid, p_job, 'fees')), '[]'::jsonb),
    'declared_view_rows', coalesce((select jsonb_agg(jsonb_build_object('course_id', w->>'course_id', 'view_evidence_id', w->>'evidence_id',
                                                                        'bound_evidence_id', w->>'bound_evidence_id'))
                                      from jsonb_array_elements(v_rows) w where w->>'evidence_id' is distinct from w->>'bound_evidence_id'), '[]'::jsonb));
end $function$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.fee_view_named_course_v1', 'Pipeline', 'Fee writing', 'The course a stored fee page names by the university''s own code or its exact, unique name, when the page prints no register code', 'active', '{}'::text[], 's2340', 'COORD-S1 release 569')
on conflict do nothing;

do $post$
declare v text := pg_get_functiondef('security.field_view_bound_course_v1(text,uuid,uuid,jsonb)'::regprocedure); a text := pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure); r text;
begin
  foreach r in array array['anon', 'authenticated'] loop
    if has_function_privilege(r, 'security.fee_view_named_course_v1(uuid,uuid,jsonb)', 'execute') or has_function_privilege(r, 'security.field_view_bound_course_v1(text,uuid,uuid,jsonb)', 'execute')
       or has_function_privilege(r, 'security.reader_job_admit_fees_v1(uuid,jsonb)', 'execute') then raise exception 's2340 read-back: a function is open to %', r; end if;
  end loop;
  if v not like '%v_named := security.fee_view_named_course_v1(v_prov, p_evidence, p_output)%' or v not like '%v_hits[1] is distinct from v_named then return null%' then
    raise exception 's2340 read-back: the view does not ask the named course'; end if;
  if a not like '%and not nm.by_name then ''IDENTITY_REFUSED:name_proof_not_on_bound_page''%' or a not like '%k0.by_name and k0.level_reason is distinct from ''OK''%' then
    raise exception 's2340 read-back: the fee writer does not carry the change'; end if;
end $post$;
