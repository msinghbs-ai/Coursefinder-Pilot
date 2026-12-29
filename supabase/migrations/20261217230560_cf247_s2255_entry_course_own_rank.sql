-- CF-247 s2255 Entry-CourseOwnAtar (approved by name by COORD-S1: release 365 §6 of 28 Dec 2026 and release 443 §1 of 29 Dec 2026; database only, no
-- screen, no frozen API, no job, no setting). Author lane S1-Build-2.
--   A university's own table answers a student's school result by the entry rank a course asks for (security.entry_resolve_v1, step 3). The rank a
--   course's own page prints as its entry minimum was never stored, so those tables never answered. This change stores it, as the course's
--   benchmark_band, with the words that print it, and only where the page proves it:
--   1. three reader rule keys, registered here with no value: the wording that prints the entry rank, the wording that refuses it (past offers,
--      guaranteed entry, one audience only) and the wording that names the page's year. A fourth names the audience the wording speaks to. Without
--      the first, the second and the fourth the university is held by name (a gap, never a pass).
--   2. security.course_rank_locate_v1: reads the rank in a stored page text by those rows. It holds a rank that is not printed whole, one with a mark
--      after it, two different ranks on one page, refused wording beside it, and a year other than the one asked.
--   3. security.admit_now_course_rank_proofs_v1 (read only) and security.admit_now_course_rank_v1 (the writer): the course's bound copy on the
--      university's own site, the identity rule, a complete page text, the rank, and a row of the same university's own table for this level at exactly
--      that rank. One row a course, kind 'other' (it is shown as no requirement of its own), one receipt, the resolver read back. Unproved: held by name.
--   4. security.entry_resolve_v1 and v3, step 3: a table filed as rank_band is read as one filed as band_ladder is. Nothing else in them changes.
--   5. the entry clause writer (s2226, s2254) does not take such a row for the course's entry requirements.
-- Consumer API: no frozen object changes (neither resolver is in the baseline; the answer's shape is unchanged). No answer changes until a course
-- holds a band. No catalogue value. Nothing dropped or deleted, no table, no temporary object. Reverse of a row: security.course_entry_row_withdraw_v1.
-- Spend: none.
-- Replaces: security.entry_resolve_v1 (md5 bb543932) and security.entry_resolve_v3 (2a954a6d), one place each; security.admit_now_entry_clause_proofs_v1
--   (42f99268) and security.course_entry_clause_submit_v1 (b0d69db6), one place each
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
  if exists (select 1 from pipeline.reader_rule_keys where field = 'aer' and rule_key like 'course\_rank\_%') then
    raise exception 's2255 pre-flight: a course rank key is already registered'; end if;
  perform set_config('s2255.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('aer', 'course_rank_patterns', 'Entry rank on course pages',
   'Regular expressions (case ignored) that match the words with which the university''s course page prints the minimum entry rank for the audience named in "Entry rank: audience". The first capture group is the rank itself. Write the words around the number, so that no other rank on the page can match. The whole match is kept as the quote. Set per university; with no value no rank is read.',
   'regex_list', null, 0, 'patterns', 'security.admit_now_course_rank_proofs_v1 (s2255 Entry-CourseOwnAtar)', true, 97, 'CF-247 s2255 Entry-CourseOwnAtar (COORD-S1 releases 365 §6 and 443 §1)'),
  ('aer', 'course_rank_refuse_patterns', 'Entry rank: wording that refuses it',
   'Regular expressions (case ignored) that, close to a printed rank, show it is not the entry minimum: ranks of past offers, guaranteed entry, a guide only, one audience only. A course whose rank stands beside such wording is held. Set per university; with no value every course of the university is held.',
   'regex_list', null, 1, 'patterns', 'security.admit_now_course_rank_proofs_v1 (s2255 Entry-CourseOwnAtar)', true, 98, 'CF-247 s2255 Entry-CourseOwnAtar (COORD-S1 releases 365 §6 and 443 §1)'),
  ('aer', 'course_rank_year_patterns', 'Entry rank: the page''s year',
   'Regular expressions (case ignored) that match the words with which a course page names the year it is for; the first capture group is the year. Where a value is set, the page must print the year asked for and no other in these words. Leave it unset where the pages name no year.',
   'regex_list', null, 0, 'patterns', 'security.admit_now_course_rank_proofs_v1 (s2255 Entry-CourseOwnAtar)', true, 99, 'CF-247 s2255 Entry-CourseOwnAtar (COORD-S1 releases 365 §6 and 443 §1)'),
  ('aer', 'course_rank_audience', 'Entry rank: audience',
   'Who the entry rank wording speaks to: all (every applicant) or international. A rank printed for domestic applicants only is never used. Set per university; with no value every course of the university is held.',
   'enum', jsonb_build_array('all', 'international'), 0, 'choice', 'security.admit_now_course_rank_proofs_v1 (s2255 Entry-CourseOwnAtar)', true, 100, 'CF-247 s2255 Entry-CourseOwnAtar (COORD-S1 releases 365 §6 and 443 §1)');

create or replace function security.course_rank_locate_v1(p_text text, p_patterns jsonb, p_refuse jsonb, p_year_patterns jsonb, p_year integer, p_width integer)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $loc$
-- CF-247 s2255: the entry rank a page text prints, by the university's own rule rows. Every place that prints one is read; the answer names one rank or
-- the first reason to hold. Nothing is guessed: a hold gives no rank.
declare
  v_pat text; v_ref text; k int; v_at int; v_end int; v_g1 int; v_g2 int; v_rank text; v_next text; v_near text; v_hits jsonb := '[]'; v_first jsonb;
  v_years int[] := '{}'; v_year text; v_word text;
begin
  if p_year is null or p_width is null or p_width < 1 then return jsonb_build_object('reason', 'YEAR_NOT_NAMED'); end if;
  if coalesce(p_text, '') = '' then return jsonb_build_object('reason', 'PAGE_TEXT_NOT_READ'); end if;
  -- the page's own year, where the university's rows name how it is printed
  if jsonb_typeof(p_year_patterns) = 'array' and jsonb_array_length(p_year_patterns) > 0 then
    for v_pat in select x from jsonb_array_elements_text(p_year_patterns) x loop
      k := 1;
      loop
        v_year := regexp_substr(p_text, v_pat, 1, k, 'i', 1);
        exit when v_year is null;
        if v_year !~ '^[0-9]{4}$' then return jsonb_build_object('reason', 'PAGE_YEAR_NOT_READ'); end if;  -- fixed: a calendar year is four digits
        if not v_year::int = any (v_years) then v_years := v_years || v_year::int; end if;
        k := k + 1;
      end loop;
    end loop;
    if cardinality(v_years) = 0 then return jsonb_build_object('reason', 'PAGE_YEAR_NOT_PRINTED'); end if;
    if v_years <> array[p_year] then return jsonb_build_object('reason', 'PAGE_OF_ANOTHER_YEAR', 'years', to_jsonb(v_years)); end if;
  end if;
  for v_pat in select x from jsonb_array_elements_text(p_patterns) x loop
    k := 1;
    loop
      v_at := regexp_instr(p_text, v_pat, 1, k, 0, 'i');
      exit when coalesce(v_at, 0) = 0;
      v_end := regexp_instr(p_text, v_pat, 1, k, 1, 'i');
      v_g1 := regexp_instr(p_text, v_pat, 1, k, 0, 'i', 1);
      v_g2 := regexp_instr(p_text, v_pat, 1, k, 1, 'i', 1);
      if coalesce(v_g1, 0) = 0 or v_g2 <= v_g1 then return jsonb_build_object('reason', 'RANK_NOT_CAPTURED', 'start', v_at); end if;
      v_rank := substr(p_text, v_g1, v_g2 - v_g1);
      -- a rank printed whole: at most two digits and two decimals, no digit cut off before or after it
      if v_rank !~ '^[0-9]{1,2}(\.[0-9]{1,2})?$' or (v_g1 > 1 and substr(p_text, v_g1 - 1, 1) ~ '[0-9.]') or substr(p_text, v_g2, 2) ~ '^(\.?[0-9])' then
        return jsonb_build_object('reason', 'RANK_NOT_WHOLE', 'start', v_at, 'printed', left(v_rank, 20));  -- fixed: display width
      end if;
      -- the next printed character: a word or plain punctuation. Anything else is a footnote mark, a sign or another scale
      v_next := left(regexp_replace(substr(p_text, v_g2, p_width), '^[[:space:]]+', ''), 1);
      if v_next <> '' and v_next !~ '[[:alnum:].,;:()/|]' then
        return jsonb_build_object('reason', 'RANK_CARRIES_A_MARK', 'start', v_at, 'rank', v_rank);
      end if;
      if v_end - v_at > p_width then return jsonb_build_object('reason', 'QUOTE_TOO_LONG', 'start', v_at); end if;
      -- the words close to it, one quote's width each side
      v_near := substr(p_text, greatest(1, v_at - p_width), least(v_at - 1, p_width) + (v_end - v_at) + p_width);
      for v_ref in select x from jsonb_array_elements_text(p_refuse) x loop
        if v_near ~* v_ref then return jsonb_build_object('reason', 'RANK_REFUSED_WORDING', 'start', v_at, 'rank', v_rank, 'pattern', v_ref); end if;
      end loop;
      k := k + 1;
      v_first := jsonb_build_object('rank', v_rank, 'start', v_at, 'length', v_end - v_at, 'quote', substr(p_text, v_at, v_end - v_at));
      -- a year named in these words or close to them is the rank's year
      for v_word in select m[1] from regexp_matches(v_near, '\m((?:19|20)[0-9]{2})\M', 'g') m loop
        if v_word::int <> p_year then return jsonb_build_object('reason', 'RANK_OF_ANOTHER_YEAR', 'start', v_at, 'rank', v_rank, 'years', jsonb_build_array(v_word::int)); end if;
      end loop;
      v_hits := v_hits || v_first;
    end loop;
  end loop;
  if jsonb_array_length(v_hits) = 0 then return jsonb_build_object('reason', 'NO_RANK_PRINTED'); end if;
  if (select count(distinct (h->>'rank')::numeric) from jsonb_array_elements(v_hits) h) > 1 then
    return jsonb_build_object('reason', 'TWO_RANKS_PRINTED', 'ranks', (select jsonb_agg(distinct h->>'rank') from jsonb_array_elements(v_hits) h));
  end if;
  select h into v_first from jsonb_array_elements(v_hits) h order by (h->>'start')::int limit 1;
  return v_first || jsonb_build_object('reason', 'RANK_FOUND', 'places', jsonb_array_length(v_hits), 'page_years', to_jsonb(v_years));
end $loc$;

create or replace function security.admit_now_course_rank_proofs_v1(p_courses uuid[], p_year integer)
returns table (course_id uuid, provider_id uuid, evidence_id uuid, job_id uuid, url text, start_at integer, quote_length integer, quote text, printed_rank text, band text, audience text, reason text, detail jsonb)
language plpgsql
stable
set search_path = ''
as $p$
declare r record; v_ident jsonb; v_job uuid; v_out jsonb; v_loc jsonb; v_reason text; v_pat jsonb; v_ref jsonb; v_aud text; v_width int; v_band text; v_bands text[]; v_live text[]; v_levels uuid[];
begin
  select coalesce((regexp_match(pg_get_constraintdef(k.oid), 'length\(quote\) <= ([0-9]+)'))[1]::int, 0) into v_width
    from pg_constraint k where k.conrelid = 'catalogue.course_entry_requirements'::regclass and k.conname = 'course_entry_requirements_quote_check';
  for r in
    select x.id rid, c.id, c.provider_id pid, c.lifecycle_status, c.study_level_id, l.short_code, g.evidence_id ev, e.source_url, e.content_hash, e.storage_path, e.valid_to
      from (select distinct u id from unnest(coalesce(p_courses, '{}'::uuid[])) u where u is not null) x
      left join catalogue.courses c on c.id = x.id
      left join ref.study_levels l on l.id = c.study_level_id
      left join lateral (select gg.evidence_id from pipeline.coverage_course_pages gg where gg.course_id = x.id and gg.status = 'bound'
                          order by gg.bound_at desc nulls last limit 1) g on true
      left join pipeline.evidence_artifacts e on e.id = g.evidence_id
     order by c.provider_id, x.id
  loop
    v_loc := null; v_job := null; v_out := null; v_ident := null; v_band := null; v_bands := null; v_live := null;
    v_pat := security.reader_rule_v1(r.pid, 'aer', 'course_rank_patterns', null);
    v_ref := security.reader_rule_v1(r.pid, 'aer', 'course_rank_refuse_patterns', null);
    v_aud := security.reader_rule_v1(r.pid, 'aer', 'course_rank_audience', null) #>> '{}';
    v_reason := case
      when r.id is null then 'COURSE_UNKNOWN'
      when r.lifecycle_status is distinct from 'active' then 'COURSE_NOT_ACTIVE'
      when jsonb_typeof(v_pat) is distinct from 'array' or v_pat = '[]'::jsonb or jsonb_typeof(v_ref) is distinct from 'array' or v_ref = '[]'::jsonb
           or coalesce(v_aud, '') not in ('all', 'international') then 'RANK_RULES_NOT_SET'
      when coalesce(v_width, 0) < 1 then 'QUOTE_WIDTH_UNKNOWN'
      when exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = r.id and m.field in ('entry_requirements', 'all')) then 'MANUAL_LOCK'
      when r.ev is null then 'NO_BOUND_PAGE'
      when r.storage_path is null or coalesce(r.content_hash, '') !~ '^[0-9a-f]{64}$' or (r.valid_to is not null and r.valid_to <= now()) then 'COPY_NOT_OPEN'
      when security.provider_page_host_v1(r.pid, r.source_url) is distinct from 'own' then 'LINK_NOT_OWN_HOST'
      -- a year in the page's own address, as a whole part of it, is the year the page is for
      when exists (select 1 from regexp_split_to_table(split_part(split_part(r.source_url, '#', 1), '?', 1), '/') s where s ~ '^(19|20)[0-9]{2}$' and s::int is distinct from p_year) then 'ADDRESS_OF_ANOTHER_YEAR'
    end;
    if v_reason is null then
      select jsonb_build_object('n', count(*), 'this', bool_and(i.course_id = r.id)) into v_ident from security.course_identity_v2(r.pid, r.ev) i;
      if coalesce((v_ident->>'n')::int, 0) <> 1 or (v_ident->>'this')::boolean is distinct from true then v_reason := 'IDENTITY_NOT_THIS_COURSE'; end if;
    end if;
    if v_reason is null then
      select t.job_id, t.output into v_job, v_out from pipeline.reader_job_results t
       where t.evidence_id = r.ev and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 is not distinct from r.content_hash
       order by t.recorded_at desc, t.job_id limit 1;
      if v_job is null or coalesce(v_out->>'text', '') = '' or not coalesce(security.page_text_complete_v1(r.ev, r.content_hash), false) then v_reason := 'PAGE_TEXT_NOT_READ'; end if;
    end if;
    if v_reason is null then
      v_loc := security.course_rank_locate_v1(v_out->>'text', v_pat, v_ref, security.reader_rule_v1(r.pid, 'aer', 'course_rank_year_patterns', null), p_year, v_width);
      if v_loc->>'reason' is distinct from 'RANK_FOUND' then v_reason := coalesce(v_loc->>'reason', 'NO_RANK_PRINTED'); end if;
    end if;
    if v_reason is null then
      -- the same university's own table, for this course's level as the resolver reads it, at exactly this rank; the band is kept as the table writes it
      v_levels := array_remove(array[r.study_level_id] || array(
                    select l2.id from jsonb_array_elements_text(coalesce(security.toolset_setting('pipeline', 'entry.level_equivalents'), '[]'::jsonb)) p
                      join ref.study_levels l2 on l2.short_code = split_part(p, '=', 2)
                     where split_part(p, '=', 1) = r.short_code), null);
      select array_agg(distinct m.benchmark_band) into v_bands from catalogue.provider_entry_matrix m
       where m.provider_id = r.pid and m.status = 'active' and m.course_id is null and m.matrix_kind in ('band_ladder', 'rank_band')
         and coalesce(m.audience, 'international') in ('international', 'all')
         and (m.study_level_id = any (v_levels) or security.entry_label_levels_v1(m.level_label) && v_levels)
         and case when m.benchmark_band ~ '^[0-9]{1,2}(\.[0-9]{1,2})?$' then m.benchmark_band::numeric = (v_loc->>'rank')::numeric else false end;
      if coalesce(cardinality(v_bands), 0) <> 1 then v_reason := 'RANK_NOT_ON_OWN_TABLE';
      else
        v_band := v_bands[1];
        select array_agg(distinct q.benchmark_band) into v_live from catalogue.course_entry_requirements q
         where q.course_id = r.id and q.status = 'active' and q.benchmark_band is not null and q.audience in ('international', 'all');
        v_reason := case when v_live is null then 'ROW_VERIFIED' when v_live = array[v_band] then 'BAND_ALREADY_LIVE' else 'ANOTHER_BAND_LIVE' end;
      end if;
    end if;
    course_id := r.rid; provider_id := r.pid; evidence_id := r.ev; job_id := v_job; url := r.source_url;
    start_at := (v_loc->>'start')::int; quote_length := (v_loc->>'length')::int; quote := v_loc->>'quote'; printed_rank := v_loc->>'rank'; band := v_band; audience := v_aud; reason := v_reason;
    detail := case when v_reason = 'IDENTITY_NOT_THIS_COURSE' then v_ident when v_reason = 'ANOTHER_BAND_LIVE' then jsonb_build_object('live', to_jsonb(v_live)) when v_loc is not null then v_loc - 'quote' end;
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
  item record; v_row jsonb; v_event bigint; v_disp text; v_msg text; v_id uuid; v_rows jsonb := '[]'; v_counts jsonb := '{}'; v_done uuid[] := '{}'; v_pub jsonb; v_cc text; v_ans jsonb;
  v_max int := greatest(1, security.pipeline_num_v1('admit_now.entry_courses_per_call', 50)::int);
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
    if v_disp = 'ROW_VERIFIED' then
      begin
        perform pg_advisory_xact_lock(hashtextextended('course_rank:' || item.course_id::text, 0));
        insert into catalogue.course_entry_requirements as x (course_id, kind, audience, country_id, description, benchmark_band, quote, source_url, evidence_id, as_at, status, provenance)
        select item.course_id, 'other', item.audience, null, item.quote, item.band, item.quote, item.url, item.evidence_id, coalesce(e.captured_at::date, current_date), 'active',
               jsonb_build_object('route', 'security.admit_now_course_rank_v1', 'contract', 's2255', 'field', 'entry_requirements', 'basis', 'bound_copy', 'reading', item.job_id,
                                  'start', item.start_at, 'length', item.quote_length, 'printed_rank', item.printed_rank, 'year', p_year, 'reason', btrim(p_reason))
          from pipeline.evidence_artifacts e
         where e.id = item.evidence_id
           and not exists (select 1 from catalogue.course_entry_requirements q where q.course_id = item.course_id and q.status = 'active' and q.benchmark_band is not null
                              and q.audience in ('international', 'all'))
        returning to_jsonb(x) into v_row;
        if v_row is null then v_disp := 'NOT_WRITTEN';  -- the write fence holds the course for another owner, or a band went live meanwhile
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
          v_disp := 'ADMITTED'; v_done := v_done || item.course_id;
        end if;
      exception when others then
        get stacked diagnostics v_msg = message_text;
        v_disp := 'WRITE_REFUSED'; v_id := null; v_event := null;
      end;
      v_row := null;
    end if;
    v_ans := null;
    if v_disp = 'ADMITTED' then
      -- read back through the resolver, for the first country the university's table holds at this band: the band it answers with is the band written
      select min(m.country_code) into v_cc from catalogue.provider_entry_matrix m
       where m.provider_id = item.provider_id and m.status = 'active' and m.course_id is null and m.matrix_kind in ('band_ladder', 'rank_band') and m.benchmark_band = item.band;
      v_ans := security.entry_resolve_v3(item.course_id, v_cc);
      if v_ans->>'rule' = 'band_ladder' and v_ans->>'band' is distinct from item.band then
        raise exception 'arank:READ_BACK: the resolver answers course % with band %, not %; nothing was kept', item.course_id, v_ans->>'band', item.band;
      end if;
    end if;
    v_counts := jsonb_set(v_counts, array[v_disp], to_jsonb(coalesce((v_counts->>v_disp)::int, 0) + 1));
    v_rows := v_rows || jsonb_build_object('course_id', item.course_id, 'provider_id', item.provider_id, 'outcome', v_disp, 'evidence_id', item.evidence_id, 'reading', item.job_id,
                                           'printed_rank', item.printed_rank, 'band', item.band, 'audience', item.audience, 'row_id', v_id, 'receipt_id', v_event,
                                           'answer', case when v_ans is not null then jsonb_build_object('country', v_cc, 'rule', v_ans->>'rule', 'step', v_ans->>'step') end,
                                           'detail', case when v_disp = 'WRITE_REFUSED' then to_jsonb(left(v_msg, 300)) else item.detail end);  -- fixed: display width of a refusal message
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

revoke all on function security.course_rank_locate_v1(text, jsonb, jsonb, jsonb, integer, integer) from public, anon, authenticated;
revoke all on function security.admit_now_course_rank_proofs_v1(uuid[], integer) from public, anon, authenticated;
revoke all on function security.admit_now_course_rank_v1(uuid[], integer, text) from public, anon, authenticated;
grant execute on function security.course_rank_locate_v1(text, jsonb, jsonb, jsonb, integer, integer) to service_role;
grant execute on function security.admit_now_course_rank_proofs_v1(uuid[], integer) to service_role;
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
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2255.cron') then raise exception 's2255 read-back: the active jobs changed'; end if;
end $post$;
