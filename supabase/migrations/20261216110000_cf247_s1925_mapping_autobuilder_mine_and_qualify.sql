-- CF-247 s1925: mapping autobuilder steps 4 and 8: mine fee and intake patterns from each university's stored pages, save them as drafts, and qualify
-- them row by row on the freshest pages. Activation stays a separate step.
-- Approval by name, Platform Admin, 12 Dec 2026 06:55 AEDT, in the S1-Build-Admission chat: "Approve building the mapping autobuilder steps 4 and 8
-- (claude/mapping-autobuilder-spec-v1.0-2026-12-07.md): mine fee and intake patterns from each university's stored pages (word-for-word quotes,
-- minimum hits as a setting), save them as drafts, and qualify them row by row on fresh pages. Activation stays a separate step."
-- Generic engine work. No AI. No catalogue value in code: the words the miner looks for are reader rules (configuration: fees.autobuild_label_patterns,
-- fees.autobuild_exclude_patterns, intakes.autobuild_label_patterns, set live through security.reader_rule_set_v1; the existing fees.aud_markers,
-- fees.basis_patterns, fees.period_patterns and intakes.calendar_skip_words), month names come from the database's own calendar names, and every
-- number is a setting.
--
-- 1. security.mapping_autobuild_pages_v1(provider): the latest stored page text (page_text_v1) of each of the university's courses, captured on its
--    own hosts, that prints the course's OWN CRICOS or course code (GOLD2) and the international marker (the draft's page_view.marker, else the
--    setting uniscout.default_marker).
-- 2. security.mapping_autobuild_mine_v1(provider): FEES: a fee line that prints the target year (one line break at most between the fee label, the
--    year, the AUD marker and the amount); the page's own words from the label's line to the amount become a template (escaped, spaces as \s+,
--    other digits as [0-9]+); kept when it hits mapping.pattern_min_hits pages with an amount the reader accepts, up to
--    mapping.pattern_max_alternatives templates in one pattern; the period from the label's words (fees.basis_patterns = year, fees.period_patterns);
--    no period printed, no fee pattern. A fee printed with no year on its line is never drafted (fees.year_sources = quote; 20:15 rule).
--    INTAKES: "day Month year" and "Month day, year" with an intake label just before them on the line, never a calendar skip word; one dated
--    pattern per kept label template. Every kept pattern is matched again on every page; its matches are the pages' own words.
-- 3. security.mapping_autobuild_tick_v1(): rollup target mapping-autobuild (lane B). Universities whose latest mapping version lacks a fee or intake
--    pattern; asks page text ($0, existing route) for their captures that have none; mines; saves a DRAFT = the latest version plus only the
--    missing blocks (a block already there is never touched), with the hits and sample quotes in its qualification record; every run recorded in
--    pipeline.mapping_autobuild_runs with what could not be mined and why.
-- 4. Step 8 (the existing row-level requalification): security.workflow_requalify_block_v1 counts patterns.intakes as an intake block;
--    security.mapping_qualify_pages_v2 gives the freshest captures first and, for a draft with no url_pattern, the university's own course pages;
--    security.workflow_requalify_stage_v1 no longer holds a draft that has no url_pattern (its pages come from the course links).
-- Replaces: hand-written fee and intake patterns as the only way a university gets them; qualification samples ordered by address
-- Retires: nothing
-- Beside the D68 mapping build (COORD-314: security.mapping_build_*, daily, its own cohort): that build opens a gap per university and derives url
-- pattern, discovery, calendar and fee schedule blocks; this autobuilder only adds fee and intake patterns a university's latest version lacks, from
-- every stored page of its courses, so the two never write the same block of the same version.
-- G1: rollup target mapping-autobuild, catalogued. G2: settings below. G3: no consumer object. Nothing dropped or deleted.

do $$
begin
  if (select md5(prosrc) from pg_proc where proname = 'workflow_requalify_block_v1' and pronamespace = 'security'::regnamespace) <> '650b9a89162055d3a909953356193c84' then
    raise exception 's1925: security.workflow_requalify_block_v1 is not the expected live body';
  end if;
  if (select md5(prosrc) from pg_proc where proname = 'mapping_qualify_pages_v2' and pronamespace = 'security'::regnamespace) <> '0659afe1cb52dacbf36e6d875537dad1' then
    raise exception 's1925: security.mapping_qualify_pages_v2 is not the expected live body';
  end if;
  if (select md5(prosrc) from pg_proc where proname = 'workflow_requalify_stage_v1' and pronamespace = 'security'::regnamespace) <> 'dba844555a85e883489f2b924a66e7e4' then
    raise exception 's1925: security.workflow_requalify_stage_v1 is not the expected live body';
  end if;
end $$;

-- settings (G2)
insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values ('pipeline', 'mapping.pattern_max_alternatives', 'Mapping autobuilder: wordings kept in one pattern',
        'The most fee label wordings joined in one fee pattern, and the most intake patterns, the autobuilder keeps for a university (most hits first).',
        'number', to_jsonb(3), 1, 10, 'wordings', 'Mapping autobuilder', 'security.mapping_autobuild_mine_v1', 3951, 'CF-247 s1925 (Platform Admin approval 12 Dec 2026 06:55)'),
       ('pipeline', 'mapping.autobuild_mine_batch', 'Mapping autobuilder: universities a tick',
        'How many universities the mapping autobuilder mines in one tick.',
        'number', to_jsonb(2), 1, 50, 'universities', 'Mapping autobuilder', 'security.mapping_autobuild_tick_v1', 3952, 'CF-247 s1925 (Platform Admin approval 12 Dec 2026 06:55)'),
       ('pipeline', 'mapping.autobuild_pages_max', 'Mapping autobuilder: pages read a university',
        'The most stored course pages (latest of each course) the autobuilder reads for one university.',
        'number', to_jsonb(100), 10, 2000, 'pages', 'Mapping autobuilder', 'security.mapping_autobuild_pages_v1', 3953, 'CF-247 s1925 (Platform Admin approval 12 Dec 2026 06:55)'),
       ('pipeline', 'mapping.autobuild_retry_hours', 'Mapping autobuilder: hours before a university is mined again',
        'A university is mined again after this many hours, or at once when it has a newer mapping version.',
        'number', to_jsonb(6), 1, 168, 'hours', 'Mapping autobuilder', 'security.mapping_autobuild_tick_v1', 3954, 'CF-247 s1925 (Platform Admin approval 12 Dec 2026 06:55)'),
       ('pipeline', 'mapping.autobuild_text_asks', 'Mapping autobuilder: page texts asked for a university a tick',
        'How many stored captures with no page text the autobuilder asks to be read ($0, page_text_v1) for one university in a tick.',
        'number', to_jsonb(50), 0, 2000, 'pages', 'Mapping autobuilder', 'security.mapping_autobuild_tick_v1', 3955, 'CF-247 s1925 (Platform Admin approval 12 Dec 2026 06:55)')
on conflict do nothing;
-- mapping.pattern_min_hits already exists (the D68 mapping build's own miner, security.mapping_build_derive_v1); the autobuilder reads the same setting
update pipeline.platform_toolset_settings set used_by = used_by || ', security.mapping_autobuild_mine_v1 (CF-247 s1925)'
 where toolset_key = 'pipeline' and key = 'mapping.pattern_min_hits' and position('mapping_autobuild_mine_v1' in coalesce(used_by, '')) = 0;

-- reader rule keys (the values are configuration, set live; none is written here)
insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('fees', 'autobuild_label_patterns', 'Autobuilder: words that make a line a fee line',
        'Regular expression fragments (case ignored). The mapping autobuilder mines a fee pattern only from a line that prints one of these beside the target year and an amount.',
        'regex_list', null, 0, 'patterns', 'security.mapping_autobuild_mine_v1', true, 90, 'CF-247 s1925'),
       ('fees', 'autobuild_exclude_patterns', 'Autobuilder: words that make a line not an international tuition fee',
        'Regular expression fragments (case ignored). A fee line that prints one of these (a domestic, government-supported or scholarship amount) is never mined.',
        'regex_list', null, 0, 'patterns', 'security.mapping_autobuild_mine_v1', true, 91, 'CF-247 s1925'),
       ('intakes', 'autobuild_label_patterns', 'Autobuilder: words that make a date a start date',
        'Regular expression fragments (case ignored). The mapping autobuilder mines an intake pattern only from a dated start with one of these just before it on its line.',
        'regex_list', null, 0, 'patterns', 'security.mapping_autobuild_mine_v1', true, 90, 'CF-247 s1925')
on conflict do nothing;

create table if not exists pipeline.mapping_autobuild_runs (
  id bigserial primary key,
  provider_id uuid not null,
  at timestamptz not null default now(),
  base_version integer,
  saved_version integer,
  pages integer not null default 0,
  text_asked integer not null default 0,
  fees jsonb,
  intakes jsonb,
  outcome text not null,
  detail jsonb not null default '{}'::jsonb
);
comment on table pipeline.mapping_autobuild_runs is 'CF-247 s1925: each mapping autobuilder run per university: pages read, what fee and intake patterns were mined (hits, sample quotes) or why not, and the draft version saved.';
create index if not exists mapping_autobuild_runs_provider_idx on pipeline.mapping_autobuild_runs (provider_id, at desc);
revoke all on pipeline.mapping_autobuild_runs from anon, authenticated;

create or replace function security.mapping_autobuild_rx_v1(p_words text)
returns text
language sql
immutable
set search_path = pg_catalog
as $function$
  -- CF-247 s1925: a page's own words as a pattern: regular-expression characters escaped, digit runs as [0-9]+, white space runs as \s+
  -- (the same text in a JavaScript and a PostgreSQL regular expression)
  select regexp_replace(regexp_replace(regexp_replace(coalesce(p_words, ''), '([.^$*+?()\[\]{}|\\])', '\\\1', 'g'), '[0-9]+', '[0-9]+', 'g'), '\s+', '\\s+', 'g')
$function$;

create or replace function security.mapping_autobuild_alt_v1(p_list jsonb)
returns text
language sql
immutable
set search_path = pg_catalog
as $function$
  -- CF-247 s1925: a reader rule's list as one alternation; null when the list is empty
  select '(?:' || string_agg('(?:' || x || ')', '|') || ')' from jsonb_array_elements_text(case when jsonb_typeof(p_list) = 'array' then p_list else '[]'::jsonb end) x
   where btrim(x) <> ''
  having count(*) > 0
$function$;

create or replace function security.mapping_autobuild_pages_v1(p_provider uuid, p_marker text default null)
returns table (course_id uuid, evidence_id uuid, captured_at timestamptz, page_text text)
language sql
stable
security definer
set search_path = pg_catalog, public
as $function$
  -- CF-247 s1925: the latest stored page text of each course of the university, captured on its own hosts, that prints the course's own CRICOS or
  -- course code (GOLD2) and the international marker
  with hosts as (select unnest(security.provider_hosts_v1(p_provider)) h),
  caps as (
    select distinct on (c.id) c.id course_id, e.id evidence_id, e.captured_at, r.output->>'text' t
      from catalogue.courses c
      join pipeline.evidence_artifacts e on e.entity_id = c.id and e.mime_type = 'text/html'
      join pipeline.reader_job_results r on r.evidence_id = e.id and r.route = 'page_text_v1' and r.status = 'ok'
     where c.provider_id = p_provider and c.lifecycle_status = 'active'
       and exists (select 1 from hosts where lower(substring(e.source_url from '^https?://([^/?#:]+)')) in (hosts.h, 'www.' || hosts.h)
                                          or lower(substring(e.source_url from '^https?://([^/?#:]+)')) like '%.' || hosts.h)
     order by c.id, e.captured_at desc nulls last, r.recorded_at desc
  )
  select caps.course_id, caps.evidence_id, caps.captured_at, caps.t
    from caps
   where caps.t is not null
     and security.uniscout_own_code_kind_v1(caps.course_id, caps.t) is not null
     and caps.t ~* coalesce(nullif(p_marker, ''), security.toolset_setting('pipeline', 'uniscout.default_marker') #>> '{}')
   order by caps.captured_at desc nulls last
   limit greatest(1, security.pipeline_num_v1('mapping.autobuild_pages_max', 100)::integer)
$function$;
revoke all on function security.mapping_autobuild_pages_v1(uuid, text) from public, anon, authenticated;

create or replace function security.mapping_autobuild_mine_v1(p_provider uuid, p_marker text default null)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
-- CF-247 s1925: mine fee and intake patterns from the university's stored pages (see the migration header). Reads only; saves nothing.
declare
  v_year integer := security.d74_reporting_year_v1();
  v_min integer := greatest(2, security.pipeline_num_v1('mapping.pattern_min_hits', 2)::integer);
  v_alt integer := greatest(1, security.pipeline_num_v1('mapping.pattern_max_alternatives', 3)::integer);
  v_fee_label text := security.mapping_autobuild_alt_v1(security.reader_rule_v1(p_provider, 'fees', 'autobuild_label_patterns', '[]'::jsonb));
  v_fee_excl text := security.mapping_autobuild_alt_v1(security.reader_rule_v1(p_provider, 'fees', 'autobuild_exclude_patterns', '[]'::jsonb));
  v_aud text := security.mapping_autobuild_alt_v1(security.reader_rule_v1(p_provider, 'fees', 'aud_markers', '[]'::jsonb));
  v_basis text := security.mapping_autobuild_alt_v1(security.reader_rule_v1(p_provider, 'fees', 'basis_patterns', '[]'::jsonb));
  v_int_label text := security.mapping_autobuild_alt_v1(security.reader_rule_v1(p_provider, 'intakes', 'autobuild_label_patterns', '[]'::jsonb));
  v_int_skip text := security.mapping_autobuild_alt_v1(security.reader_rule_v1(p_provider, 'intakes', 'calendar_skip_words', '[]'::jsonb));
  v_periods jsonb := security.reader_rule_v1(p_provider, 'fees', 'period_patterns', '[]'::jsonb);
  v_months text;
  v_amount text := '([0-9]{1,3}(?:[, ][0-9]{3})+|[0-9]{4,6})';  -- fixed: the reader's amount forms (ondemand.ts feeAmount), the value captured by the pattern
  v_pages integer; v_fee jsonb; v_int jsonb;
begin
  select string_agg(to_char(make_date(2000, m, 1), 'FMMonth'), '|' order by m) || '|' || string_agg(to_char(make_date(2000, m, 1), 'Mon'), '|' order by m)
    into v_months from generate_series(1, 12) m;  -- fixed: the twelve months, named by the database's own calendar
  create temporary table if not exists s1925_pages (course_id uuid, evidence_id uuid, captured_at timestamptz, t text) on commit drop;
  truncate s1925_pages;
  insert into s1925_pages select * from security.mapping_autobuild_pages_v1(p_provider, p_marker);
  select count(*) into v_pages from s1925_pages;
  -- the lines that print the target year, each with the line before it (the miner reads these short windows, never a whole page at once)
  create temporary table if not exists s1925_windows (course_id uuid, w text) on commit drop;
  truncate s1925_windows;
  insert into s1925_windows
  select x.course_id, coalesce(x.prev || E'\n', '') || x.line
    from (select p.course_id, l.line, lag(l.line) over (partition by p.course_id order by l.n) prev
            from s1925_pages p cross join lateral regexp_split_to_table(p.t, E'\n') with ordinality l(line, n)) x
   where strpos(x.line, v_year::text) > 0;
  if v_pages < v_min then
    return jsonb_build_object('pages', v_pages, 'fees', jsonb_build_object('reason', 'TOO_FEW_PAGES'), 'intakes', jsonb_build_object('reason', 'TOO_FEW_PAGES'));
  end if;

  -- FEES
  if v_fee_label is null or v_aud is null then
    v_fee := jsonb_build_object('reason', 'NO_FEE_RULES');
  else
    with cand as (
      select p.course_id, m[1] pre, m[2] mid, m[3] cur, m[4] amt
        from s1925_windows p
       cross join lateral regexp_matches(p.w, '([^\n]{0,80}\n?[^\n]{0,80}?)\m' || v_year || '\M([^\n]{0,80}?)(' || v_aud || ')' || v_amount || '(?![0-9])', 'gi') m
    ), lab as (
      select c.*,
             -- the label's whole line when the label is before the year; nothing when it is between the year and the amount
             -- (at most 40 characters of the label's line before the label, so the template starts where the label's words start)
             case when c.mid ~* v_fee_label then ''
                  when c.pre ~* v_fee_label then
                    coalesce(substring(c.pre from '(?i)\n([^\n]{0,40}' || v_fee_label || '[^\n]*\n?)$'),
                             substring(c.pre from '(?i)^([^\n]{0,40}' || v_fee_label || '.*)$'))
             end lead
        from cand c
       where (c.mid ~* v_fee_label or c.pre ~* v_fee_label)
         and replace(replace(c.amt, ',', ''), ' ', '')::numeric between 1000 and 500000  -- fixed: the reader's own tuition range (ondemand.ts readFeeDetail)
         and c.mid !~ '20[0-9]{2}' and c.mid !~ '[$][[:space:]]*[0-9]'
    ), lab2 as (
      select l.*, l.lead || l.mid words from lab l
       where l.lead is not null
         and (v_fee_excl is null or (l.lead || ' ' || l.mid) !~* v_fee_excl)
    ), tmpl as (
      select security.mapping_autobuild_rx_v1(l.lead) || '{year}' || security.mapping_autobuild_rx_v1(l.mid) || security.mapping_autobuild_rx_v1(l.cur) || '\s*' re_part,
             count(distinct l.course_id) hits, min(l.words) words
        from lab2 l group by 1
    ), kept as (
      select t.*, case when v_basis is not null and t.words ~* v_basis then 'year'
                       else (select split_part(x, '=', 1) from jsonb_array_elements_text(case when jsonb_typeof(v_periods) = 'array' then v_periods else '[]' end) x
                              where strpos(x, '=') > 1 and t.words ~* substr(x, strpos(x, '=') + 1) limit 1) end period
        from tmpl t where t.hits >= v_min
       order by t.hits desc, length(t.re_part) limit v_alt
    ), agreed as (
      select k.* from kept k where k.period is not null and k.period = (select k2.period from kept k2 where k2.period is not null order by k2.hits desc, length(k2.re_part) limit 1)
    )
    select case
             when not exists (select 1 from lab) then jsonb_build_object('reason', 'FEE_YEAR_NOT_ON_LINE')
             when not exists (select 1 from kept) then jsonb_build_object('reason', 'TOO_FEW_HITS', 'best', (select jsonb_build_object('hits', max(hits)) from tmpl))
             when not exists (select 1 from agreed) then jsonb_build_object('reason', 'FEE_PERIOD_NOT_PRINTED')
             else jsonb_build_object('pattern', '(?:' || (select string_agg(a.re_part, '|' order by a.hits desc, length(a.re_part)) from agreed a) || ')' || v_amount || '(?![0-9])',
                                     'period', (select a.period from agreed a order by a.hits desc limit 1),
                                     'wordings', (select jsonb_agg(jsonb_build_object('hits', a.hits, 'words', left(regexp_replace(a.words, '\s+', ' ', 'g'), 160)) order by a.hits desc) from agreed a))
           end
      into v_fee;
    if v_fee ? 'pattern' then
      -- matched again on every page: the pages it hits, and three quotes in the pages' own words
      select v_fee || jsonb_build_object('hits', count(distinct p.course_id),
                                          'quotes', (array_agg(left(regexp_replace(m[1], '\s+', ' ', 'g'), 200) order by p.course_id))[1:3])
        into v_fee
        from s1925_pages p
       cross join lateral regexp_matches(p.t, '(' || replace(v_fee->>'pattern', '{year}', v_year::text) || ')', 'i') m;
      if coalesce((v_fee->>'hits')::integer, 0) < v_min then v_fee := jsonb_build_object('reason', 'TOO_FEW_HITS_RECHECKED', 'hits', v_fee->'hits'); end if;
    end if;
  end if;

  -- INTAKES
  if v_int_label is null then
    v_int := jsonb_build_object('reason', 'NO_INTAKE_RULES');
  else
    with cand as (
      select p.course_id, m[1] pre, case when m[2] is not null then 'dmy' else 'mdy' end form
        from s1925_windows p
       cross join lateral regexp_matches(regexp_replace(p.w, '^.*\n', ''),
              '([^\n]{0,60}?)(?:\m([0-9]{1,2})(?:st|nd|rd|th)?[[:space:]]+(?:' || v_months || ')[[:space:]]+' || v_year || '\M'
              || '|\m(?:' || v_months || ')[[:space:]]+([0-9]{1,2})(?:st|nd|rd|th)?,?[[:space:]]+' || v_year || '\M)', 'gi') m
    ), lab as (
      select c.course_id, c.form, substring(c.pre from '(?i)(' || v_int_label || '.*)$') lead
        from cand c
       where c.pre ~* v_int_label and (v_int_skip is null or c.pre !~* v_int_skip)
    ), tmpl as (
      select security.mapping_autobuild_rx_v1(l.lead)
             || case l.form when 'dmy' then '(?<day>[0-9]{1,2})(?:st|nd|rd|th)?\s+(?<month>' || v_months || ')\s+(?<year>{year})'
                            else '(?<month>' || v_months || ')\s+(?<day>[0-9]{1,2})(?:st|nd|rd|th)?,?\s+(?<year>{year})' end re,
             count(distinct l.course_id) hits, min(l.lead) words
        from lab l where l.lead is not null group by 1
    ), kept as (
      select t.* from tmpl t where t.hits >= v_min order by t.hits desc, length(t.re) limit v_alt
    )
    select case
             when not exists (select 1 from cand) then jsonb_build_object('reason', 'NO_DATED_START_ON_PAGES')
             when not exists (select 1 from lab) then jsonb_build_object('reason', 'NO_INTAKE_LABEL_BESIDE_DATES')
             when not exists (select 1 from kept) then jsonb_build_object('reason', 'TOO_FEW_HITS', 'best', (select jsonb_build_object('hits', max(hits)) from tmpl))
             else jsonb_build_object('patterns', (select jsonb_agg(jsonb_build_object('kind', 'dated', 're', k.re) order by k.hits desc) from kept k),
                                     'wordings', (select jsonb_agg(jsonb_build_object('hits', k.hits, 'words', left(regexp_replace(k.words, '\s+', ' ', 'g'), 120)) order by k.hits desc) from kept k))
           end
      into v_int;
    if v_int ? 'patterns' then
      -- matched again on every page (the same pattern without its group names, which PostgreSQL does not read)
      select v_int || jsonb_build_object('hits', count(distinct p.course_id),
                                          'quotes', (array_agg(left(regexp_replace(m[1], '\s+', ' ', 'g'), 200) order by p.course_id))[1:3])
        into v_int
        from s1925_pages p
       cross join lateral jsonb_array_elements(v_int->'patterns') x
       cross join lateral regexp_matches(p.t, '(' || regexp_replace(replace(x->>'re', '{year}', v_year::text), '\(\?<[a-z]+>', '(', 'g') || ')', 'i') m;
      if coalesce((v_int->>'hits')::integer, 0) < v_min then v_int := jsonb_build_object('reason', 'TOO_FEW_HITS_RECHECKED', 'hits', v_int->'hits'); end if;
    end if;
  end if;
  return jsonb_build_object('pages', v_pages, 'year', v_year, 'fees', v_fee, 'intakes', v_int);
end
$function$;
revoke all on function security.mapping_autobuild_mine_v1(uuid, text) from public, anon, authenticated;

create or replace function security.mapping_autobuild_tick_v1()
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
-- CF-247 s1925: the mapping autobuilder's scheduled step (rollup target mapping-autobuild): mine, save drafts, record every run
declare
  r record; v_mine jsonb; v_map jsonb; v_add_fee boolean; v_add_int boolean; v_save jsonb; v_saved integer; v_asked integer; v_run bigint;
  v_out jsonb := '[]'::jsonb; v_ev uuid[];
begin
  if not pg_try_advisory_xact_lock(hashtext('mapping-autobuild')) then return jsonb_build_object('busy', true); end if;
  for r in
    with latest as (
      select distinct on (v.provider_id) v.provider_id, v.version, v.mapping, v.created_at
        from pipeline.uni_adapter_mapping_versions v order by v.provider_id, v.version desc
    )
    select l.*,
           not ((l.mapping->'patterns') ? 'fee' or (l.mapping->'patterns') ? 'fee_page_year') need_fee,
           not (jsonb_typeof(l.mapping->'patterns'->'intakes') = 'array' and jsonb_array_length(l.mapping->'patterns'->'intakes') > 0) need_int
      from latest l
     where (not ((l.mapping->'patterns') ? 'fee' or (l.mapping->'patterns') ? 'fee_page_year')
            or not (jsonb_typeof(l.mapping->'patterns'->'intakes') = 'array' and jsonb_array_length(l.mapping->'patterns'->'intakes') > 0))
       and not exists (select 1 from pipeline.mapping_autobuild_runs a
                        where a.provider_id = l.provider_id and a.base_version >= l.version
                          and a.at > now() - make_interval(hours => security.pipeline_num_v1('mapping.autobuild_retry_hours', 6)::integer))
     order by (select count(*) from catalogue.courses c where c.provider_id = l.provider_id and c.lifecycle_status = 'active') desc, l.provider_id
     limit greatest(1, security.pipeline_num_v1('mapping.autobuild_mine_batch', 2)::integer)
  loop
    begin
      -- stored captures of the university's courses that have no page text yet are read ($0, the existing route)
      select array_agg(y.id) into v_ev from (
        select x.id from (
          select distinct on (c.id) e.id, e.captured_at
            from catalogue.courses c join pipeline.evidence_artifacts e on e.entity_id = c.id and e.mime_type = 'text/html' and e.storage_path is not null
           where c.provider_id = r.provider_id and c.lifecycle_status = 'active'
           order by c.id, e.captured_at desc nulls last) x
         where not exists (select 1 from pipeline.reader_job_results t where t.evidence_id = x.id and t.route = 'page_text_v1' and t.status = 'ok')
         order by x.captured_at desc nulls last
         limit greatest(0, security.pipeline_num_v1('mapping.autobuild_text_asks', 50)::integer)) y;
      v_asked := coalesce(cardinality(v_ev), 0);
      if v_asked > 0 then
        perform security.page_text_ensure_v1(r.provider_id, v_ev, 'CF-247 s1925 mapping autobuilder: page text for mining', v_asked);
      end if;
      v_mine := security.mapping_autobuild_mine_v1(r.provider_id, r.mapping->'page_view'->>'marker');
      v_add_fee := r.need_fee and v_mine->'fees' ? 'pattern'
                   and (r.mapping->'fee'->>'period' is null or r.mapping->'fee'->>'period' = v_mine->'fees'->>'period');
      v_add_int := r.need_int and v_mine->'intakes' ? 'patterns';
      v_saved := null; v_save := null;
      if v_add_fee or v_add_int then
        v_map := r.mapping;
        if v_add_fee then
          v_map := jsonb_set(v_map, '{patterns}', coalesce(v_map->'patterns', '{}'::jsonb) || jsonb_build_object('fee', v_mine->'fees'->>'pattern'));
          v_map := jsonb_set(v_map, '{fee}', coalesce(v_map->'fee', '{}'::jsonb) || jsonb_build_object('period', v_mine->'fees'->>'period'));
        end if;
        if v_add_int then
          v_map := jsonb_set(v_map, '{patterns}', coalesce(v_map->'patterns', '{}'::jsonb) || jsonb_build_object('intakes', v_mine->'intakes'->'patterns'));
        end if;
        insert into pipeline.mapping_autobuild_runs (provider_id, base_version, pages, text_asked, fees, intakes, outcome)
        values (r.provider_id, r.version, coalesce((v_mine->>'pages')::integer, 0), v_asked, v_mine->'fees', v_mine->'intakes', 'saving')
        returning id into v_run;
        v_save := security.uni_adapter_mapping_save_v1(r.provider_id, v_map, 'draft',
                    jsonb_build_object('autobuild', jsonb_build_object('run', v_run, 'base_version', r.version, 'year', v_mine->'year', 'pages', v_mine->'pages',
                                                                       'fees', case when v_add_fee then v_mine->'fees' end,
                                                                       'intakes', case when v_add_int then v_mine->'intakes' end)),
                    'CF-247 s1925 mapping autobuilder (Platform Admin approval 12 Dec 2026 06:55): mined '
                      || concat_ws(' and ', case when v_add_fee then 'fee' end, case when v_add_int then 'intake' end)
                      || ' patterns from the university''s stored pages; draft only, qualification and activation are separate steps',
                    'autobuild:' || v_run);
        v_saved := (v_save->>'version')::integer;
        update pipeline.mapping_autobuild_runs set saved_version = v_saved, outcome = 'drafted', detail = jsonb_build_object('check', v_save->'check')
         where id = v_run;
      else
        insert into pipeline.mapping_autobuild_runs (provider_id, base_version, pages, text_asked, fees, intakes, outcome)
        values (r.provider_id, r.version, coalesce((v_mine->>'pages')::integer, 0), v_asked, v_mine->'fees', v_mine->'intakes', 'nothing_mined')
        returning id into v_run;
      end if;
      v_out := v_out || jsonb_build_object('provider', r.provider_id, 'run', v_run, 'saved', v_saved, 'pages', v_mine->'pages');
    exception when others then
      insert into pipeline.mapping_autobuild_runs (provider_id, base_version, outcome, detail)
      values (r.provider_id, r.version, 'error', jsonb_build_object('sqlstate', sqlstate, 'message', left(sqlerrm, 500)));
      v_out := v_out || jsonb_build_object('provider', r.provider_id, 'error', left(sqlerrm, 200));
    end;
  end loop;
  return jsonb_build_object('runs', v_out);
end
$function$;
revoke all on function security.mapping_autobuild_tick_v1() from public, anon, authenticated;

-- step 8: an intake pattern block is a module block the requalification looks for
create or replace function security.workflow_requalify_block_v1(p_mapping jsonb, p_module text)
returns jsonb
language sql
immutable
set search_path to ''
as $function$
  select case p_module
    when 'fees' then p_mapping->'fee'
    when 'intakes' then (
      select nullif(jsonb_object_agg(k.key,k.value),'{}'::jsonb)
      from (select j.key, j.value from jsonb_each(p_mapping) j
             where j.key in ('intakes','calendar','windows','intake_block_re','intake_windows') and j.value not in ('null','{}','[]','""')
            union all  -- CF-247 s1925: the intake patterns too (a mined draft carries only these)
            select 'patterns.intakes', p_mapping->'patterns'->'intakes'
             where jsonb_typeof(p_mapping->'patterns'->'intakes') = 'array' and jsonb_array_length(p_mapping->'patterns'->'intakes') > 0) k
    )
    when 'english' then p_mapping->'english'
    when 'entry' then coalesce(p_mapping->'entry',p_mapping->'entry_requirements')
    when 'scholarships' then p_mapping->'scholarships'
  end
$function$;

-- step 8: the freshest captures first; a version with no url_pattern is qualified on the university's own course pages
create or replace function security.mapping_qualify_pages_v2(p_provider uuid, p_version integer)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_pat text; v_q text; v_max int := security.pipeline_num_v1('mapping.qualify_pages_max', 300)::int; v_pages jsonb; v_n int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if not exists (select 1 from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider and v.version = p_version) then
    raise exception 'INVALID_INPUT: no such mapping version' using errcode = '22023';
  end if;
  select nullif(v.mapping->>'url_pattern', ''), nullif(v.mapping->'page_view'->>'query', '') into v_pat, v_q
    from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider and v.version = p_version;
  v_pat := replace(v_pat, '{year}', security.d74_reporting_year_v1()::text);  -- s1767 (defect 16): {year} is the reporting year, as at runtime
  -- the latest stored HTML capture of each address that fits the version's course-page pattern (and its view query), on the provider's hosts;
  -- CF-247 s1925: with no url_pattern, the latest capture of each of the provider's own course pages; the freshest captures come first
  select coalesce(jsonb_agg(z.id order by z.captured_at desc nulls last, z.u), '[]'::jsonb), count(*) into v_pages, v_n from (
    select y.* from (
      select distinct on (lower(regexp_replace(e.source_url, '#.*$', ''))) e.id, lower(regexp_replace(e.source_url, '#.*$', '')) u, e.captured_at
        from (select p_provider id union all select c.id from catalogue.courses c where c.provider_id = p_provider) ents
        join pipeline.evidence_artifacts e on e.entity_id = ents.id  -- the provider's own captures and its courses' pages
       where e.storage_path is not null and e.mime_type = 'text/html' and e.content_hash ~ '^[0-9a-f]{64}$'
         and (case when v_pat is null then ents.id <> p_provider else e.source_url ~* v_pat end)
         and (v_q is null or position(lower(v_q) in lower(e.source_url)) > 0)
         and exists (select 1 from unnest(security.provider_hosts_v1(p_provider)) h
                      where lower(substring(e.source_url from '^https?://([^/?#:]+)')) = h or lower(substring(e.source_url from '^https?://([^/?#:]+)')) like '%.' || h)
       order by lower(regexp_replace(e.source_url, '#.*$', '')), e.captured_at desc nulls last, e.created_at desc) y
     order by y.captured_at desc nulls last, y.u
     limit v_max) z;
  return jsonb_build_object('provider_id', p_provider, 'version', p_version, 'url_pattern', v_pat, 'view_query', v_q, 'pages', v_pages, 'count', v_n, 'max', v_max,
                            'baseline', 'sample_only', 'order', 'freshest_first');
end $function$;

-- step 8: a draft with no url_pattern is not held; its pages come from the course links (above)
do $$
declare v_def text; v_old text := E'      if nullif(btrim(draft.mapping->>''url_pattern''),'''') is null then\n        return security.workflow_requalify_hold_v1(p_run,''NO_COURSE_PAGE_PATTERN'');\n      end if;\n';
begin
  v_def := pg_get_functiondef('security.workflow_requalify_stage_v1(uuid, text, jsonb)'::regprocedure);
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
    raise exception 's1925: the NO_COURSE_PAGE_PATTERN hold was not found once in security.workflow_requalify_stage_v1';
  end if;
  execute replace(v_def, v_old, E'      -- CF-247 s1925: a draft with no url_pattern is qualified on the university''s own course pages (security.mapping_qualify_pages_v2)\n');
  if position('CF-247 s1925' in (select prosrc from pg_proc where oid = 'security.workflow_requalify_stage_v1(uuid, text, jsonb)'::regprocedure)) = 0 then
    raise exception 's1925: the requalification stage change did not take';
  end if;
end $$;

-- G1: the scheduled step, in the second scheduler lane
insert into pipeline.rollup_targets (target_code, legacy_job, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, max_age, note)
values ('mapping-autobuild', null, 'select security.mapping_autobuild_tick_v1()', md5('select security.mapping_autobuild_tick_v1()'), '7-59/10 * * * *', 'B', 7, true, 'live',
        30000, interval '2 hours',
        'CF-247 s1925 (Platform Admin approval 12 Dec 2026 06:55): mapping autobuilder steps 4 and 8: mine fee and intake patterns from stored pages, save drafts.')
on conflict (target_code) do nothing;
insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('mapping-autobuild', 'Platform upkeep', 33, 'Mapping autobuilder: mine fee and intake patterns from stored pages',
        'Every 10 minutes: for universities whose latest mapping has no fee or intake pattern, asks page text for their stored course captures ($0), mines fee and intake patterns in the pages'' own words (kept only when they hit enough pages), and saves them as a draft mapping; the existing requalification qualifies the draft row by row; activation stays a separate step.',
        6, true, null)
on conflict (jobname) do nothing;
