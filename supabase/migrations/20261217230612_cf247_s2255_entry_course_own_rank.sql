-- CF-247 s2255 Entry-CourseOwnAtar (approved by name by COORD-S1: release 365 §6 of 28 Dec 2026 and release 443 §1 of 29 Dec 2026; the database and
-- one reader container operation; no screen, no frozen API, no job, no setting). Author lane S1-Build-2.
--   A university's own table answers a student's school result by the entry rank a course asks for (security.entry_resolve_v1, step 3). The rank a
--   course's own page prints as its entry minimum was never stored, so those tables never answered. This change stores it, as the course's
--   benchmark_band, with the words that print it, and only where the page proves it:
--   1. four reader rule keys, registered here with no value: the wording that prints the entry rank, the wording that refuses it (past offers,
--      guaranteed entry, one audience only) the wording that names the page's year and the audience the wording speaks to. Without
--      the first, the second and the last the university is held by name (a gap, never a pass).
--   2. the reading is the reader container's (MANDATE-V743 section 2 rule 3): operation course_entry_rank reads the page text the shared reader stored,
--      by those rows, on the route of s2264 (ondemand-reader-callback, action ops_read; the signed answer is stored once). It holds a rank not printed
--      whole, one with a mark after it, two different ranks on one page and refused wording beside it, and returns the years printed. The database reads no
--      page: it takes the stored answer of the confirmed reader build for exactly this text, course and rule rows, and checks that its quote stands at its
--      place. No signed answer: held by name. No pointer is needed, because no database reading existed before.
--   3. security.admit_now_course_rank_proofs_v1 (read only) and security.admit_now_course_rank_v1 (the writer): the course's bound copy on the
--      university's own site, the identity rule, a complete page text, its signed rank for the year asked,
--      and a row of the same university's own table for this level at exactly that rank. One row a course, kind 'other' (it is shown as no requirement of its own), one receipt, the resolver read back. Unproved: held by name.
--   4. security.entry_resolve_v1 and v3, step 3: a table filed as rank_band is read as one filed as band_ladder is. Nothing else in them changes.
--   5. the entry clause writer (s2226, s2254) does not take such a row for the course's entry requirements.
-- Consumer API: no frozen object changes (neither resolver is in the baseline; the answer's shape is unchanged). No answer changes until a course
-- holds a band. No catalogue value. Nothing dropped or deleted, no table, no temporary object. Reverse of a row: security.course_entry_row_withdraw_v1.
-- Spend: none.
-- Replaces: security.entry_resolve_v1 (md5 bb543932) and security.entry_resolve_v3 (2a954a6d), one place each; security.admit_now_entry_clause_proofs_v1
--   (42f99268) and security.course_entry_clause_submit_v1 (b0d69db6), one place each
--   security.untether_op_version_v1, _cases_v1, _shape_v1, _reads_rows_v1, _field_v1 (one line each, whatever other families they hold)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2255-entry-course-own-rank-contract.spec.mjs
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
declare r record;
begin
  for r in select * from (values
      ('security.entry_resolve_v1(uuid,text)', 'bb5439321fa2f9c915ffdc59336f4255'),
      ('security.entry_resolve_v3(uuid,text)', '2a954a6d04182ef7235f9b408eafbc4d'),
      ('security.admit_now_entry_clause_proofs_v1(uuid[])', '42f99268c23b7abb791f61d74977a1a9'),
      ('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', 'b0d69db6d5d14b296792c87dda8aefc8')) x(f, m) loop
    if (select md5(prosrc) from pg_proc where oid = r.f::regprocedure) is distinct from r.m then
      raise exception 's2255 pre-flight: % is not the definition this change edits', r.f; end if;
  end loop;
  if to_regprocedure('security.untether_op_field_v1(text)') is null or to_regclass('pipeline.untether_op_answers') is null then
    raise exception 's2255 pre-flight: the store of signed answers (s2264, s2253) is not in place'; end if;
  if exists (select 1 from pipeline.reader_rule_keys where field = 'aer' and rule_key like 'course\_rank\_%') then
    raise exception 's2255 pre-flight: a course rank key is already registered'; end if;
  perform set_config('s2255.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('aer', 'course_rank_patterns', 'Entry rank on course pages',
   'Regular expressions (case ignored) that match the words with which the university''s course page prints the minimum entry rank for the audience named in "Entry rank: audience". The first capture group is the rank itself. Write the words around the number, so that no other rank on the page can match. The whole match is kept as the quote. Set per university; with no value no rank is read.',
   'regex_list', null, 0, 'patterns', 'reader container operation course_entry_rank; security.admit_now_course_rank_proofs_v1 (s2255 Entry-CourseOwnAtar)', true, 97, 'CF-247 s2255 Entry-CourseOwnAtar (COORD-S1 releases 365 §6 and 443 §1)'),
  ('aer', 'course_rank_refuse_patterns', 'Entry rank: wording that refuses it',
   'Regular expressions (case ignored) that, close to a printed rank, show it is not the entry minimum: ranks of past offers, guaranteed entry, a guide only, one audience only. A course whose rank stands beside such wording is held. Set per university; with no value every course of the university is held.',
   'regex_list', null, 1, 'patterns', 'reader container operation course_entry_rank; security.admit_now_course_rank_proofs_v1 (s2255 Entry-CourseOwnAtar)', true, 98, 'CF-247 s2255 Entry-CourseOwnAtar (COORD-S1 releases 365 §6 and 443 §1)'),
  ('aer', 'course_rank_year_patterns', 'Entry rank: the page''s year',
   'Regular expressions (case ignored) that match the words with which a course page names the year it is for; the first capture group is the year. Where a value is set, the page must print the year asked for and no other in these words. Leave it unset where the pages name no year.',
   'regex_list', null, 0, 'patterns', 'reader container operation course_entry_rank; security.admit_now_course_rank_proofs_v1 (s2255 Entry-CourseOwnAtar)', true, 99, 'CF-247 s2255 Entry-CourseOwnAtar (COORD-S1 releases 365 §6 and 443 §1)'),
  ('aer', 'course_rank_audience', 'Entry rank: audience',
   'Who the entry rank wording speaks to: all (every applicant) or international. A rank printed for domestic applicants only is never used. Set per university; with no value every course of the university is held.',
   'enum', jsonb_build_array('all', 'international'), 0, 'choice', 'reader container operation course_entry_rank; security.admit_now_course_rank_proofs_v1 (s2255 Entry-CourseOwnAtar)', true, 100, 'CF-247 s2255 Entry-CourseOwnAtar (COORD-S1 releases 365 §6 and 443 §1)');

create or replace function security.untether_course_entry_rank_keys_v1(p_provider uuid)
returns jsonb language sql stable security definer set search_path to ''
as $function$
  -- the operation's rule keys (op-course-entry-rank.ts KEYS) as the university holds them; null while one it needs has no value
  select jsonb_strip_nulls(jsonb_build_object('aer.course_rank_patterns', k.p, 'aer.course_rank_refuse_patterns', k.r, 'aer.course_rank_year_patterns', k.y,
                                              'aer.course_rank_audience', jsonb_build_array(k.a)))
    from (select security.reader_rule_v1(p_provider, 'aer', 'course_rank_patterns', null) p, security.reader_rule_v1(p_provider, 'aer', 'course_rank_refuse_patterns', null) r,
                 nullif(security.reader_rule_v1(p_provider, 'aer', 'course_rank_year_patterns', null), '[]'::jsonb) y, security.reader_rule_v1(p_provider, 'aer', 'course_rank_audience', null) a) k
   where jsonb_typeof(k.p) = 'array' and k.p <> '[]'::jsonb and jsonb_typeof(k.r) = 'array' and k.r <> '[]'::jsonb and k.a #>> '{}' in ('all', 'international')
$function$;
comment on function security.untether_course_entry_rank_keys_v1(uuid) is 'CF-247 s2255: the rule keys the operation course_entry_rank is asked with; null while one it needs has no value.';

create or replace function security.untether_course_entry_rank_ref_v1(p_keys jsonb, p_text text, p_input jsonb)
returns jsonb language sql stable set search_path to ''
as $function$
  -- what one reading is proved on: the stored page text, the course asked for and the rule keys
  select jsonb_build_object('kind', 'course_entry_rank', 'copy', encode(sha256(convert_to(p_text, 'UTF8')), 'hex'),
           'key', encode(sha256(convert_to(p_input ->> 'course', 'UTF8')), 'hex'), 'registration', encode(sha256(convert_to(p_input::text, 'UTF8')), 'hex'),
           'rules', encode(sha256(convert_to(p_keys::text, 'UTF8')), 'hex'))
   where p_text is not null and p_input is not null and p_keys is not null
$function$;
comment on function security.untether_course_entry_rank_ref_v1(jsonb, text, jsonb) is 'CF-247 s2255: the digests one course_entry_rank reading is proved on.';

create or replace function security.untether_course_entry_rank_shape_v1(p_answer jsonb)
returns jsonb language sql immutable set search_path to ''
as $function$
  -- the answer as the proofs read it: a hold, or the rank with the place and words of its own span; an answer without that span gives null. It parses nothing
  select case
    when p_answer is null or p_answer -> 'ok' is distinct from 'true'::jsonb or not (p_answer -> 'result' ? 'hold') then null
    when jsonb_typeof(p_answer #> '{result,hold}') = 'string' then jsonb_build_object('hold', p_answer #> '{result,hold}') || jsonb_strip_nulls(jsonb_build_object('detail', p_answer #> '{result,detail}'))
    else (select jsonb_build_object('hold', null, 'rank', p_answer #> '{result,rank}', 'audience', p_answer #> '{result,audience}', 'start', (x ->> 'start')::int + 1,
                                    'length', (x ->> 'end')::int - (x ->> 'start')::int, 'quote', x -> 'text', 'places', p_answer #> '{result,places}',
                                    'page_years', p_answer #> '{result,page_years}', 'near_years', p_answer #> '{result,near_years}')
            from jsonb_array_elements(p_answer -> 'spans') x
           where x ->> 'id' = p_answer #>> '{result,span}' and strpos(x ->> 'text', p_answer #>> '{result,rank}') > 0 and (x ->> 'end')::int > (x ->> 'start')::int
             and jsonb_typeof(p_answer #> '{result,page_years}') = 'array' and jsonb_typeof(p_answer #> '{result,near_years}') = 'array') end
$function$;
comment on function security.untether_course_entry_rank_shape_v1(jsonb) is 'CF-247 s2255: a course_entry_rank answer with the place and words of its span; it parses and fills nothing.';

create or replace function security.course_rank_table_v1(p_course uuid)
returns table(band text, country_code text) language sql stable security definer set search_path to ''
as $function$
  -- the same university's own table for this course's level, as the resolver reads the level: each plain rank that keys it, with the country it answers;
  -- no row when it has no such table
  -- (each level label of the table is read once, not once a row)
  with c as materialized (select x.provider_id, array_remove(array[x.study_level_id] || array(
                            select l2.id from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'entry.level_equivalents'), '[]'::jsonb)) p
                              join ref.study_levels l2 on l2.short_code = split_part(p, '=', 2) where split_part(p, '=', 1) = l.short_code), null) ids
                            from catalogue.courses x left join ref.study_levels l on l.id = x.study_level_id where x.id = p_course),
  m as materialized (select distinct t.study_level_id, t.level_label, t.benchmark_band, t.country_code from c join catalogue.provider_entry_matrix t on t.provider_id = c.provider_id and t.status = 'active' and t.course_id is null
                      where t.matrix_kind in ('band_ladder', 'rank_band') and coalesce(t.audience, 'international') in ('international', 'all') and t.benchmark_band ~ '^[0-9]{1,2}(\.[0-9]{1,2})?$'),
  lv as materialized (select z.level_label, security.entry_label_levels_v1(z.level_label) ids from (select distinct m.level_label from m) z)
  select distinct m.benchmark_band, m.country_code from c cross join m join lv on lv.level_label is not distinct from m.level_label where m.study_level_id = any (c.ids) or lv.ids && c.ids
$function$;
comment on function security.course_rank_table_v1(uuid) is 'CF-247 s2255: the ranks that key the same university''s own entry table for a course''s level, with the countries they answer.';

create or replace function security.course_rank_page_v1(p_provider uuid, p_course uuid, p_keys jsonb)
returns table(evidence_id uuid, source_url text, content_hash text, storage_path text, valid_to timestamptz, job_id uuid, printed text, input jsonb, ref jsonb)
language sql stable security definer set search_path to ''
as $function$
  -- one course's bound copy, the newest complete page text read on its bytes, and what the container is asked about it. Used by the list of readings to ask
  -- for and by the proofs, so the two can never differ
  select g.evidence_id, e.source_url, e.content_hash, e.storage_path, e.valid_to::timestamptz, t.job_id, t.printed, q.input, security.untether_course_entry_rank_ref_v1(p_keys, t.printed, q.input)
    from (select gg.evidence_id from pipeline.coverage_course_pages gg where gg.course_id = p_course and gg.status = 'bound' order by gg.bound_at desc nulls last limit 1) g
    join pipeline.evidence_artifacts e on e.id = g.evidence_id
    left join lateral (select r.job_id, r.output ->> 'text' printed from pipeline.reader_job_results r
                        where r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok' and r.evidence_sha256 is not distinct from e.content_hash
                          and security.page_text_complete_v1(e.id, e.content_hash)
                        order by r.recorded_at desc, r.job_id limit 1) t on nullif(t.printed, '') is not null
    cross join (select jsonb_build_object('course', p_course, 'width', coalesce((regexp_match(pg_get_constraintdef(k.oid), 'length\(quote\) <= ([0-9]+)'))[1]::int, 0)) input
                  from pg_constraint k where k.conrelid = 'catalogue.course_entry_requirements'::regclass and k.conname = 'course_entry_requirements_quote_check') q
$function$;
comment on function security.course_rank_page_v1(uuid, uuid, jsonb) is 'CF-247 s2255: one course''s bound copy with its complete page text and the question the reader container is asked about it.';

create or replace function security.untether_course_entry_rank_requests_v1(p_provider uuid)
returns table(evidence_id uuid, intake_id uuid, printed text, keys jsonb, input jsonb, ref jsonb, today jsonb)
language sql stable security definer set search_path to ''
as $function$
  -- every active course of the university that has a page text, and for whose level its own table is keyed by a rank; intake_id holds the course (the
  -- lists' shared column). today is null: the database has no reading of its own
  with k as materialized (select security.untether_course_entry_rank_keys_v1(p_provider) keys)
  select pg.evidence_id, c.id, pg.printed, k.keys, pg.input, pg.ref, null::jsonb
    from k join catalogue.courses c on k.keys is not null and c.provider_id = p_provider and c.lifecycle_status = 'active' and exists (select 1 from security.course_rank_table_v1(c.id))
    cross join lateral security.course_rank_page_v1(p_provider, c.id, k.keys) pg
   where pg.printed is not null and security.provider_page_host_v1(p_provider, pg.source_url) = 'own'
$function$;
comment on function security.untether_course_entry_rank_requests_v1(uuid) is 'CF-247 s2255: every course_entry_rank reading of one university. Reads only.';

create or replace function security.admit_now_course_rank_proofs_v1(p_courses uuid[], p_year integer)
returns table (course_id uuid, provider_id uuid, evidence_id uuid, job_id uuid, url text, start_at integer, quote_length integer, quote text, printed_rank text, band text, audience text, reason text, detail jsonb)
language plpgsql
stable
set search_path = ''
as $p$
declare r record; pg record; v_ident jsonb; v_loc jsonb; v_reason text; v_keys jsonb; v_bands text[]; v_live text[]; v_back jsonb; v_aud jsonb; v_build text := security.reader_build_intended_v1() ->> 'build';
begin
  for r in
    select x.id rid, c.id, c.provider_id pid, c.lifecycle_status
      from (select distinct u id from unnest(coalesce(p_courses, '{}'::uuid[])) u where u is not null) x left join catalogue.courses c on c.id = x.id
     order by c.provider_id, x.id
  loop
    v_loc := null; v_ident := null; v_bands := null; v_live := null; v_back := null; v_aud := null; pg := null;
    v_keys := security.untether_course_entry_rank_keys_v1(r.pid);
    select z.* into pg from security.course_rank_page_v1(r.pid, r.id, v_keys) z;
    v_reason := case
      when r.id is null then 'COURSE_UNKNOWN'
      when r.lifecycle_status is distinct from 'active' then 'COURSE_NOT_ACTIVE'
      when v_keys is null then 'RANK_RULES_NOT_SET'
      when exists (select 1 from pipeline.manual_locks m where (m.entity = 'course' and m.entity_id = r.id or m.entity = 'provider' and m.entity_id = r.pid) and m.field in ('entry_requirements', 'all')) then 'MANUAL_LOCK'
      when pg.evidence_id is null then 'NO_BOUND_PAGE'
      when pg.storage_path is null or coalesce(pg.content_hash, '') !~ '^[0-9a-f]{64}$' or (pg.valid_to is not null and pg.valid_to <= now()) then 'COPY_NOT_OPEN'
      when security.provider_page_host_v1(r.pid, pg.source_url) is distinct from 'own' then 'LINK_NOT_OWN_HOST'
      when security.d74_domestic_course_url_v2(r.pid, pg.source_url) then 'DOMESTIC_VIEW_SELECTED'
      -- a year in the page's own address, as a whole part of it, is the year the page is for
      when exists (select 1 from regexp_split_to_table(split_part(split_part(pg.source_url, '#', 1), '?', 1), '/') s where s ~ '^(19|20)[0-9]{2}$' and s::int is distinct from p_year) then 'ADDRESS_OF_ANOTHER_YEAR'
      when pg.printed is null then 'PAGE_TEXT_NOT_READ'
    end;
    if v_reason is null then
      select jsonb_build_object('n', count(*), 'this', bool_and(i.course_id = r.id)) into v_ident from security.course_identity_v2(r.pid, pg.evidence_id) i;
      if coalesce((v_ident->>'n')::int, 0) <> 1 or (v_ident->>'this')::boolean is distinct from true then v_reason := 'IDENTITY_NOT_THIS_COURSE'; end if;
    end if;
    if v_reason is null then
      -- the rank answers international students, so the page must be theirs: the newest fields reading of this copy's own bytes says so, and the page does
      -- not say that the course is closed to them (the university's own not_offered wording, all.audience_patterns); a page that cannot be checked is held
      if (select x.output->'international_view' from pipeline.reader_job_results x where x.evidence_id = pg.evidence_id and x.route = 'fields_v1' and x.status = 'ok' and x.evidence_sha256 = pg.content_hash
           order by x.recorded_at desc limit 1) is distinct from 'true'::jsonb then v_reason := 'INTERNATIONAL_VIEW_NOT_PROVED';
      else
        v_aud := security.page_audience_outcome_v1(r.pid, pg.evidence_id);
        if v_aud is not null then v_reason := 'AUDIENCE_' || upper(coalesce(v_aud->>'outcome', 'unread')); end if;
      end if;
    end if;
    if v_reason is null then
      -- the container's signed reading of exactly this text, course and rule keys, on the confirmed reader build. There is no other reading
      select security.untether_course_entry_rank_shape_v1(a.answer) into v_loc from pipeline.untether_op_answers a
       where a.operation = 'course_entry_rank' and a.copy_digest = pg.ref ->> 'copy' and a.registration = pg.ref ->> 'registration' and a.rule_set_version = pg.ref ->> 'rules' and a.reader_build = v_build;
      v_reason := case
        when v_loc is null then 'NO_SIGNED_READING'
        when v_loc->>'hold' is not null then v_loc->>'hold'
        when substr(pg.printed, (v_loc->>'start')::int, (v_loc->>'length')::int) is distinct from v_loc->>'quote' or length(v_loc->>'quote') > (pg.input->>'width')::int
             or coalesce(v_loc->>'rank', '') !~ '^[0-9]{1,2}(\.[0-9]{1,2})?$' or v_loc->'audience' is distinct from v_keys #> '{aer.course_rank_audience,0}' then 'SIGNED_READING_NOT_ON_COPY'
        when v_loc->'page_years' <> '[]'::jsonb and v_loc->'page_years' is distinct from jsonb_build_array(p_year) then 'PAGE_OF_ANOTHER_YEAR'
        when exists (select 1 from jsonb_array_elements(v_loc->'near_years') y where y is distinct from to_jsonb(p_year)) then 'RANK_OF_ANOTHER_YEAR' end;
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
    detail := case when v_reason = 'IDENTITY_NOT_THIS_COURSE' then v_ident when v_aud is not null then v_aud when v_reason = 'ANOTHER_BAND_LIVE' then jsonb_build_object('live', to_jsonb(v_live)) when v_reason = 'RANK_WITHDRAWN_BEFORE' then jsonb_build_object('withdrawn_rows', v_back)
                   when v_loc is not null then (v_loc - 'quote') || jsonb_build_object('answer', pg.ref || jsonb_build_object('operation', 'course_entry_rank', 'reader_build', v_build)) end;
    return next;
  end loop;
end $p$;

create or replace function security.admit_now_course_rank_v1(p_courses uuid[], p_year integer, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $w$
-- CF-247 s2255: the entry rank of each named course's own page, one row a course, live when proven; every other course is answered with its reason
declare
  item record; again record; v_feed jsonb; v_seen jsonb; v_name text; v_row jsonb; v_event bigint; v_disp text; v_msg text; v_id uuid; v_rows jsonb := '[]'; v_counts jsonb := '{}'; v_done uuid[] := '{}'; v_pub jsonb; v_cc text; v_ans jsonb;
  v_max int := greatest(1, security.pipeline_num_v1('admit_now.entry_courses_per_call', 50)::int); v_t0 timestamptz := clock_timestamp();
  v_now int := extract(year from now() at time zone 'Australia/Melbourne')::int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 8 then raise exception 'INVALID_INPUT: give the reason for the run' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if coalesce(cardinality(p_courses), 0) = 0 then raise exception 'INVALID_INPUT: name the courses' using errcode = '22023'; end if;
  if cardinality(p_courses) > v_max then
    raise exception 'INVALID_INPUT: % courses named; at most % in one call (admit_now.entry_courses_per_call)', cardinality(p_courses), v_max using errcode = '22023';
  end if;
  if p_year is null or p_year < v_now or p_year > v_now + greatest(0, security.pipeline_num_v1('lookups.intake_years_ahead', 0)::int) then
    raise exception 'INVALID_INPUT: name the intake year the pages are read for, from this year to lookups.intake_years_ahead' using errcode = '22023';
  end if;
  for item in select * from security.admit_now_course_rank_proofs_v1(p_courses, p_year) loop
    v_disp := item.reason; v_msg := null; v_id := null; v_event := null;
    -- reading both feeds back for every country takes seconds a course: a call takes no new course after this time; the rest are named for the next call
    if v_disp = 'ROW_VERIFIED' and clock_timestamp() - v_t0 > interval '60 seconds' then v_disp := 'NOT_REACHED'; end if;  -- fixed: inside the callers' own time-out
    if v_disp = 'ROW_VERIFIED' then
      begin
        -- one writer a course: every check is made again behind the lock (locks, copy, signed reading, table, live and withdrawn rows)
        perform pg_advisory_xact_lock(hashtextextended('course_rank:' || item.course_id::text, 0));
        select * into again from security.admit_now_course_rank_proofs_v1(array[item.course_id], p_year);
        if again is distinct from item then v_disp := case when again.reason = 'ROW_VERIFIED' then 'CHANGED_WHILE_WRITING' else again.reason end; end if;
        if v_disp = 'ROW_VERIFIED' then
        insert into catalogue.course_entry_requirements as x (course_id, kind, audience, country_id, description, benchmark_band, quote, source_url, evidence_id, as_at, status, provenance)
        select item.course_id, 'other', item.audience, null, item.quote, item.band, item.quote, item.url, item.evidence_id, coalesce(e.captured_at::date, current_date), 'active',
               jsonb_build_object('route', 'security.admit_now_course_rank_v1', 'contract', 's2255', 'field', 'entry_requirements', 'basis', 'bound_copy', 'reading', item.job_id,
                                  'start', item.start_at, 'length', item.quote_length, 'printed_rank', item.printed_rank, 'year', p_year, 'signed_reading', item.detail->'answer', 'reason', btrim(p_reason))
          from pipeline.evidence_artifacts e
         where e.id = item.evidence_id
           and not exists (select 1 from catalogue.course_entry_requirements q where q.course_id = item.course_id and q.status = 'active' and q.benchmark_band is not null
                              and q.audience in ('international', 'all'))
        returning to_jsonb(x) into v_row;
        end if;
        if v_disp <> 'ROW_VERIFIED' then null;  -- held behind the lock, by its reason
        elsif v_row is null then v_disp := 'NOT_WRITTEN';  -- the write fence holds the course for another owner, or a band went live meanwhile
        else
          v_id := (v_row->>'id')::uuid;
          insert into pipeline.admin_control_events (area, action, target, detail, actor)
          values ('entry', 'course_rank_admit', v_id::text,
                  jsonb_build_object('contract', 'admit_now_course_rank_v1', 'table', 'catalogue.course_entry_requirements', 'row_id', v_id, 'course_id', item.course_id,
                                     'after', v_row, 'reason', btrim(p_reason), 'evidence_id', item.evidence_id, 'basis', 'bound_copy', 'reading', item.job_id, 'year', p_year,
                                     'reverse', 'security.course_entry_row_withdraw_v1(array[<row id>], <reason>, <actor>, <evidence id>, <approved ref>)',
                                     'decision', 'COORD-S1 releases 365 §6 and 443 §1 (Entry-CourseOwnAtar)'),
                  auth.uid())
          returning id into v_event;
          -- read back inside this course's own write, for every country its table answers at this rank: the resolver, then what the website and the Zoho feed
          -- serve that country's student, row by row (qualification, mark, band). No answer, an error, or another answer undoes this course's row and receipt
          v_seen := '{}';
          for v_cc in select t.country_code from security.course_rank_table_v1(item.course_id) t where t.band = item.band and t.country_code is not null order by 1 loop
            v_ans := security.entry_resolve_v3(item.course_id, v_cc);
            -- the table answers at this band, or an earlier step already did (the course's own override, or its own row for the country)
            if not (v_ans->>'rule' = 'band_ladder' and v_ans->>'band' = item.band or v_ans->>'rule' = 'course_country_row'
                    or v_ans->>'rule' = 'course_override' and security.entry_resolve_v1(item.course_id, v_cc)->>'step' = '1') then
              raise exception 'arank:NOT_ANSWERED_FROM_TABLE: country %, the resolver says % %', v_cc, v_ans->>'rule', v_ans->>'band';
            end if;
            foreach v_name in array array['website', 'zoho'] loop
              begin
                select case v_name when 'website' then public.website_v3_course(c.stable_key, v_cc) else public.zoho_v3_course(c.stable_key, v_cc) end into v_feed from catalogue.courses c where c.id = item.course_id;
              exception when others then v_feed := null;
              end;
              if v_feed is null or v_feed ? 'error' or jsonb_typeof(v_feed #> '{item,entry,resolution,rows}') is distinct from 'array' then
                raise exception 'arank:FEED_NO_ANSWER: the % feed, country %', v_name, v_cc;
              elsif (v_feed #>> '{item,entry,resolution,rule}', v_feed #>> '{item,entry,resolution,band}') is distinct from (v_ans->>'rule', v_ans->>'band')
                 or (select jsonb_agg(jsonb_build_array(z->'qualification', z->'min_grade', z->'band') order by o) from jsonb_array_elements(v_feed #> '{item,entry,resolution,rows}') with ordinality t(z, o))
                    is distinct from (select jsonb_agg(jsonb_build_array(z->'qualification', z->'min_grade', z->'band') order by o) from jsonb_array_elements(v_ans->'rows') with ordinality t(z, o)) then
                raise exception 'arank:FEED_ANSWERS_OTHERWISE: the % feed, country %', v_name, v_cc;
              end if;
            end loop;
            v_seen := v_seen || jsonb_build_object(v_cc, v_ans->>'rule');
          end loop;
          if v_seen = '{}'::jsonb then raise exception 'arank:NOT_ANSWERED_FROM_TABLE: no country'; end if;
          v_disp := 'ADMITTED'; v_done := v_done || item.course_id;
        end if;
      exception when others then
        get stacked diagnostics v_msg = message_text;
        v_disp := case when v_msg like 'arank:%' then split_part(v_msg, ':', 2) else 'WRITE_REFUSED' end; v_id := null; v_event := null;  -- this course's row and receipt are undone
      end;
      v_row := null;
    end if;
    v_counts := jsonb_set(v_counts, array[v_disp], to_jsonb(coalesce((v_counts->>v_disp)::int, 0) + 1));
    v_rows := v_rows || jsonb_build_object('course_id', item.course_id, 'provider_id', item.provider_id, 'outcome', v_disp, 'evidence_id', item.evidence_id, 'reading', item.job_id,
                                           'printed_rank', item.printed_rank, 'band', item.band, 'audience', item.audience, 'row_id', v_id, 'receipt_id', v_event,
                                           'answers', case when v_disp = 'ADMITTED' then v_seen end,
                                           'detail', case when v_msg is not null then to_jsonb(left(v_msg, 300)) else item.detail end);  -- fixed: display width of a refusal message
  end loop;
  if cardinality(v_done) > 0 then v_pub := security.gdam_publish_v1(v_done, 'courses', 'entry'); end if;
  return jsonb_build_object('route', 'security.admit_now_course_rank_v1', 'year', p_year, 'counts', v_counts, 'admitted', cardinality(v_done), 'rows', v_rows, 'publish', v_pub);
end $w$;

-- the live definitions, one exact place each
do $edit$
declare r record; v_def text;
begin
  for r in select * from (values
      ('security.entry_resolve_v1(uuid,text)', $a$m.matrix_kind = 'band_ladder' and m.benchmark_band = v_band$a$, $b$m.matrix_kind in ('band_ladder', 'rank_band') and m.benchmark_band = v_band$b$),
      ('security.entry_resolve_v3(uuid,text)', $a$m.matrix_kind = 'band_ladder' and m.benchmark_band = v_band$a$, $b$m.matrix_kind in ('band_ladder', 'rank_band') and m.benchmark_band = v_band$b$),
      ('security.admit_now_entry_clause_proofs_v1(uuid[])', $a$where q.course_id = r.id and q.status = 'active'
                      and security.entry_audience_meets_v1(q.audience, v_aud)$a$, $b$where q.course_id = r.id and q.status = 'active'
                      and security.entry_audience_meets_v1(q.audience, v_aud) and q.provenance->>'contract' is distinct from 's2255'$b$),
      ('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', $a$v_aud) meets) m
   where q.course_id = c.id and q.status = 'active';$a$, $b$v_aud) meets) m
   where q.course_id = c.id and q.status = 'active' and q.provenance->>'contract' is distinct from 's2255';  -- CF-247 s2255: a stored entry rank is no requirement of its own$b$)) x(f, a, b) loop
    v_def := pg_get_functiondef(r.f::regprocedure);
    if (length(v_def) - length(replace(v_def, r.a, ''))) / length(r.a) <> 1 then raise exception 's2255: the place in % is not found exactly once', r.f; end if;
    execute replace(v_def, r.a, r.b);
  end loop;
end $edit$;

-- one line in each list by operation; each place is found exactly once, whatever other families were added
do $lists$
declare r record; v_def text;
begin
  for r in select * from (values
    ('security.untether_op_version_v1(text)', $a$select case p_operation when $a$, $b$select case p_operation when 'course_entry_rank' then 1 when $b$),
    ('security.untether_op_field_v1(text)', $a$select case p_operation when $a$, $b$select case p_operation when 'course_entry_rank' then 'aer' when $b$),
    ('security.untether_op_cases_v1(text,uuid)', $a$  case p_operation
$a$, $b$  case p_operation
    when 'course_entry_rank' then return query select * from security.untether_course_entry_rank_requests_v1(p_provider);
$b$),
    ('security.untether_op_shape_v1(text,jsonb)', $a$select case p_operation when $a$, $b$select case p_operation when 'course_entry_rank' then security.untether_course_entry_rank_shape_v1(p_answer)
                          when $b$),
    ('security.untether_op_reads_rows_v1(text,jsonb)', $a$select coalesce(case p_operation when $a$, $b$select coalesce(case p_operation when 'course_entry_rank' then p_reading ->> 'rank' is not null
                                   when $b$)) x(f, a, b) loop
    v_def := pg_get_functiondef(r.f::regprocedure);
    if (length(v_def) - length(replace(v_def, r.a, ''))) / length(r.a) <> 1 then raise exception 's2255: % does not hold the place to change exactly once', r.f; end if;
    execute replace(v_def, r.a, r.b);
  end loop;
end $lists$;

revoke all on function security.untether_course_entry_rank_keys_v1(uuid) from public, anon, authenticated;
revoke all on function security.untether_course_entry_rank_ref_v1(jsonb, text, jsonb) from public, anon, authenticated;
revoke all on function security.untether_course_entry_rank_shape_v1(jsonb) from public, anon, authenticated;
revoke all on function security.untether_course_entry_rank_requests_v1(uuid) from public, anon, authenticated;
revoke all on function security.course_rank_page_v1(uuid, uuid, jsonb) from public, anon, authenticated;
revoke all on function security.course_rank_table_v1(uuid) from public, anon, authenticated;
revoke all on function security.admit_now_course_rank_proofs_v1(uuid[], integer) from public, anon, authenticated;
revoke all on function security.admit_now_course_rank_v1(uuid[], integer, text) from public, anon, authenticated;
grant execute on function security.admit_now_course_rank_v1(uuid[], integer, text) to service_role;
comment on function security.admit_now_course_rank_v1(uuid[], integer, text) is 'CF-247 s2255 Entry-CourseOwnAtar: stores the entry rank a course''s own page prints as its benchmark band, so that the same university''s own table can answer; held by name when not proven.';

do $post$
declare r record;
begin
  for r in select * from (values
      ('security.entry_resolve_v1(uuid,text)', 'e3af7ad995d5865a4f753ff9f0f38488'),
      ('security.entry_resolve_v3(uuid,text)', '3b36503f2534becdeeabec01465bc7d3'),
      ('security.admit_now_entry_clause_proofs_v1(uuid[])', '6322ea6e8bccbe4676c7f97516b2e8b1'),
      ('security.course_entry_clause_submit_v1(uuid,uuid,integer,integer,text,text,boolean)', 'f32e524c07bf0b067875cfe485d3e81d')) x(f, m) loop
    if (select md5(prosrc) from pg_proc where oid = r.f::regprocedure) is distinct from r.m then raise exception 's2255 read-back: % is not the definition written', r.f; end if;
  end loop;
  if (select count(*) from pipeline.reader_rule_keys where field = 'aer' and rule_key like 'course\_rank\_%' and shown) <> 4
     or exists (select 1 from pipeline.reader_rules where field = 'aer' and rule_key like 'course\_rank\_%') then
    raise exception 's2255 read-back: the four keys are not registered as written, or one holds a value'; end if;
  if security.untether_op_version_v1('course_entry_rank') is distinct from 1 or security.untether_op_field_v1('course_entry_rank') is distinct from 'aer' or security.untether_op_version_v1('term_date_join') is distinct from 1 then
    raise exception 's2255 read-back: the lists do not name this operation beside the others'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2255.cron') then raise exception 's2255 read-back: the active jobs changed'; end if;
end $post$;
