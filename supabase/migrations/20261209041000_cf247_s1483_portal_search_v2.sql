-- CF-247 s1483 (1 Dec 2026, S2-Build, PC-20261130-WEEKEND-24X7-DELIVERY; Portal Phase 2A search corrections CR-S1 to CR-S6, CR-C1, CR-C2; design: S1-Portal-UX-Search
-- mockup v3 §4.2-4.5 and §18.3-18.4; decisions D-PUX-1, 2, 5, 6; S2-Build keeps the shared search objects, admin #1293 comment 7276840462):
-- public.portal_course_search_v2(p_args jsonb), beside v1 (D-PUX-5: catalogue.portal_course_search_v1 and public.portal_course_search_v1 are not touched).
--   Constraint-first: programme (a phrase of the typed words found whole in course titles, with alias_programme), level, country, state, city (with bounded
--   spelling tolerance and unresolved[] when a correction is not unique), institution_type (alias_institution_type), provider (names and catalogue.provider_aliases),
--   budget with fee_year (tested on the fee option the card shows), duration (months) and intake_month (with year). Every recognised constraint is hard and
--   tested as the fixture oracles do (feedback-8a-8b-regression.json v3); an unknown value never matches. What is left is the topic: it only ranks.
--   Alternatives are computed whatever the exact count: a course missing at most alternative_max_unmet constraints (never level or country; programme only
--   for a course close in meaning), each with unmet[] in plain words, grouped. Server sorts (best, level_fee, fee_asc, fee_desc, next_intake) and the
--   default_sort settings (D-PUX-2). Cards carry met[], intakes[] in date order with year and campus city (CR-C1) and the fee of the requested year (CR-C2).
--   The typed text passes security.portal_query_scrub_v1 (S6c) before anything is parsed, embedded or cached; removed_kinds[] is returned.
--   The reply keeps v1's exact, near_misses, relaxations and total for one release.
-- Settings: portal.search_function_version (v1 until acceptance; the Portal's switch) and portal_search alternative_max_unmet, alternatives_default,
-- default_sort_with_level, default_sort_without_level, typo_max_distance_short, typo_max_distance_long, alias_institution_type, alias_month, alias_programme.
-- Replaces: nothing (v1 stays the live search until portal.search_function_version is v2)
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'CF-247 s1483: consumer API is not 75/48 with no drift: %', v; end if;
  if md5(pg_get_functiondef('catalogue.portal_course_search_v1(jsonb)'::regprocedure)) <> 'd13c546f4382bce2ef631ed5ed7b6787' then raise exception 'CF-247 s1483: search v1 is not the s1279 definition'; end if;
  if md5(pg_get_functiondef('catalogue.portal_course_cards_v1(uuid[],text[],numeric,jsonb)'::regprocedure)) <> 'ffae45665d93037b1c3f270b5ff0446d' then raise exception 'CF-247 s1483: cards v1 is not the s1279 definition'; end if;
  if to_regprocedure('public.portal_course_search_v2(jsonb)') is not null then raise exception 'CF-247 s1483: search v2 already exists'; end if;
end $pre$;

create temp table s1483_before on commit drop as
  select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job where active) cron,
         md5(pg_get_functiondef('catalogue.portal_course_search_v1(jsonb)'::regprocedure)) v1, md5(pg_get_functiondef('public.portal_course_search_v1(jsonb)'::regprocedure)) pv1;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('portal', 'search_function_version', 'Portal: which course search the Portal calls',
   'v1 is the search in use before the Phase 2A corrections; v2 is the constraint-first search (exact matches, labelled alternatives, sorts). Switching back to v1 is the rollback (no deploy).',
   'text', to_jsonb('v1'::text), null, null, null, 6140, 'Portal', 'portal/src Courses (public.portal_course_search_v1 or public.portal_course_search_v2)', 'CF-247 s1483 (D-PUX-5)'),
  ('portal_search', 'alternative_max_unmet', 'Portal search: most filters an alternative may miss',
   'A course missing at most this many of the typed filters is listed as an alternative, with one "Does not meet" line for each. Study level and country are never missed.',
   'number', to_jsonb(1), 1, 3, 'filters', 6141, 'Portal', 'catalogue.portal_course_search_v2', 'CF-247 s1483 (design §4.5, §18.4)'),
  ('portal_search', 'alternatives_default', 'Portal search: alternatives shown collapsed or expanded',
   'collapsed or expanded: how the Courses screen first shows the alternatives (D-PUX-6).',
   'text', to_jsonb('collapsed'::text), null, null, null, 6142, 'Portal', 'catalogue.portal_course_search_v2 (reply alternatives_default)', 'CF-247 s1483 (D-PUX-6)'),
  ('portal_search', 'default_sort_with_level', 'Portal search: default order when a study level is typed',
   'best, level_fee, fee_asc, fee_desc or next_intake (D-PUX-2).',
   'text', to_jsonb('best'::text), null, null, null, 6143, 'Portal', 'catalogue.portal_course_search_v2', 'CF-247 s1483 (D-PUX-2)'),
  ('portal_search', 'default_sort_without_level', 'Portal search: default order when no study level is typed',
   'best, level_fee, fee_asc, fee_desc or next_intake (D-PUX-2).',
   'text', to_jsonb('level_fee'::text), null, null, null, 6144, 'Portal', 'catalogue.portal_course_search_v2', 'CF-247 s1483 (D-PUX-2)'),
  ('portal_search', 'typo_max_distance_short', 'Portal search: spelling distance for words of 4 to 6 letters',
   'A typed place word of 4 to 6 letters is corrected only to a single live campus city within this many edits; 0 turns correction off for short words.',
   'number', to_jsonb(1), 0, 2, 'edits', 6145, 'Portal', 'catalogue.portal_course_search_v2', 'CF-247 s1483 (design §4.4)'),
  ('portal_search', 'typo_max_distance_long', 'Portal search: spelling distance for words of 7 or more letters',
   'A typed place word of 7 or more letters is corrected only to a single live campus city within this many edits; 0 turns correction off for long words.',
   'number', to_jsonb(2), 0, 2, 'edits', 6146, 'Portal', 'catalogue.portal_course_search_v2', 'CF-247 s1483 (design §4.4)'),
  ('portal_search', 'alias_institution_type', 'Portal search: words for institution types',
   'Each typed word (key) names the institution type codes (ref.provider_types) it means. Edited by the Platform Admin with a reason.',
   'text', '{"university": ["university", "university_college"], "universities": ["university", "university_college"], "uni": ["university", "university_college"], "tafe": ["tafe", "tafe_polytechnic"], "polytechnic": ["tafe_polytechnic"], "institute": ["higher_education_institute"]}'::jsonb,
   null, null, null, 6147, 'Portal', 'catalogue.portal_course_search_v2', 'CF-247 s1483 (design §18.4 alias seeds, confirmed against ref.provider_types)'),
  ('portal_search', 'alias_month', 'Portal search: short month words',
   'Each typed short month word (key) and the month it means (1 to 12); full month names are always read.',
   'text', '{"jan": 1, "feb": 2, "mar": 3, "apr": 4, "jun": 6, "jul": 7, "aug": 8, "sep": 9, "sept": 9, "oct": 10, "nov": 11, "dec": 12}'::jsonb,
   null, null, null, 6148, 'Portal', 'catalogue.portal_course_search_v2', 'CF-247 s1483 (design §18.4 alias seeds)'),
  ('portal_search', 'alias_programme', 'Portal search: programme short forms',
   'Each typed short form (key) and the programme words it stands for in course titles; each maps to exactly one value.',
   'text', '{"it": "information technology", "ece": "early childhood education"}'::jsonb,
   null, null, null, 6149, 'Portal', 'catalogue.portal_course_search_v2', 'CF-247 s1483 (design §18.4 alias seeds)')
on conflict do nothing;

-- bounded edit distance (optimal string alignment: insert, delete, substitute, swap two neighbours); returns p_max + 1 when over the bound
create or replace function security.portal_edit_distance_v1(p_a text, p_b text, p_max integer)
returns integer language plpgsql immutable parallel safe set search_path = '' as $function$
declare la integer := length(p_a); lb integer := length(p_b); d integer[]; i integer; j integer; c integer; w integer := length(p_b) + 1; rowmin integer;
begin
  if p_a = p_b then return 0; end if;
  if abs(la - lb) > p_max then return p_max + 1; end if;
  d := array_fill(0, array[(la + 1) * w]);
  for j in 0 .. lb loop d[j + 1] := j; end loop;
  for i in 1 .. la loop
    d[i * w + 1] := i; rowmin := i;
    for j in 1 .. lb loop
      c := case when substr(p_a, i, 1) = substr(p_b, j, 1) then 0 else 1 end;
      d[i * w + j + 1] := least(d[(i - 1) * w + j + 1] + 1, d[i * w + j] + 1, d[(i - 1) * w + j] + c);
      if i > 1 and j > 1 and substr(p_a, i, 1) = substr(p_b, j - 1, 1) and substr(p_a, i - 1, 1) = substr(p_b, j, 1) then
        d[i * w + j + 1] := least(d[i * w + j + 1], d[(i - 2) * w + j - 1] + 1);
      end if;
      rowmin := least(rowmin, d[i * w + j + 1]);
    end loop;
    if rowmin > p_max then return p_max + 1; end if;
  end loop;
  return least(d[la * w + lb + 1], p_max + 1);
end $function$;
comment on function security.portal_edit_distance_v1(text, text, integer) is 'CF-247 s1483: bounded edit distance (insert, delete, substitute, adjacent swap) for the Portal search spelling tolerance; p_max + 1 when over the bound.';
revoke all on function security.portal_edit_distance_v1(text, text, integer) from public, anon, authenticated;

-- a course duration in months, as the fixture oracles count it (weeks x 12/52 rounded; a semester is 6 months)
create or replace function security.portal_duration_months_v1(p_value numeric, p_unit text)
returns numeric language sql immutable parallel safe set search_path = '' as $function$
  select case lower(coalesce(p_unit, '')) when 'year' then p_value * 12 when 'years' then p_value * 12
              when 'month' then p_value when 'months' then p_value
              when 'week' then round(p_value * 12 / 52.0) when 'weeks' then round(p_value * 12 / 52.0)
              when 'semester' then p_value * 6 when 'semesters' then p_value * 6 end  -- fixed: calendar arithmetic
$function$;
comment on function security.portal_duration_months_v1(numeric, text) is 'CF-247 s1483: a course duration in months (weeks x 12/52 rounded to the month, a semester 6 months); null for an unknown unit.';
revoke all on function security.portal_duration_months_v1(numeric, text) from public, anon, authenticated;

create or replace function catalogue.portal_course_search_v2(p_args jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare
  v_scrub jsonb := security.portal_query_scrub_v1(left(coalesce(p_args->>'q', ''), least(greatest(security.portal_search_num_v1('query_max_chars', 200)::int, 20), 1000)));  -- S6c first; fixed: hard limits of the setting
  v_q_raw text := v_scrub->>'clean';
  v_t text; v_raw_fold text; m text[]; r record; v_w text; v_gi integer; v_gn integer;
  v_removed text[] := array(select jsonb_array_elements_text(case when jsonb_typeof(p_args->'removed') = 'array' then p_args->'removed' else '[]'::jsonb end));
  v_countries text[] := array(select distinct upper(trim(x)) from jsonb_array_elements_text(case when jsonb_typeof(p_args->'countries') = 'array' then p_args->'countries' else '[]'::jsonb end) x where trim(x) ~ '^[A-Za-z]{2}$');
  v_provider uuid := case when trim(coalesce(p_args->>'provider_id', '')) ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then trim(p_args->>'provider_id')::uuid end;
  v_page integer := security.portal_search_num_v1('result_page_size', 20)::int;
  v_limit integer; v_offset integer;
  v_simmin numeric := security.portal_search_num_v1('topic_min_similarity', 0.35);
  v_model text := security.portal_search_text_v1('embedding_model', 'openai/text-embedding-3-small');
  v_scope text := security.portal_search_text_v1('visibility_scope', 'active');
  v_share numeric := security.portal_search_num_v1('city_postcode_min_share', 0.5);
  v_max_unmet integer := least(greatest(security.portal_search_num_v1('alternative_max_unmet', 1)::int, 1), 3);  -- fixed: hard limits of the setting
  v_d_short integer := least(greatest(security.portal_search_num_v1('typo_max_distance_short', 1)::int, 0), 2);  -- fixed: hard limits of the setting
  v_d_long integer := least(greatest(security.portal_search_num_v1('typo_max_distance_long', 2)::int, 0), 2);  -- fixed: hard limits of the setting
  v_maxwords integer := least(greatest(security.portal_search_num_v1('topic_max_words', 8)::int, 1), 30);  -- fixed: hard limits of the setting
  v_pool integer := least(greatest(security.portal_search_num_v1('topic_vector_pool', 100)::int, 40), 1000);  -- fixed: the vector index search list bounds
  v_today date := (now() at time zone 'Australia/Melbourne')::date;  -- fixed: Melbourne calendar day
  v_year integer := extract(year from now() at time zone 'Australia/Melbourne')::int;  -- fixed: Melbourne calendar year
  v_ahead integer := greatest(coalesce(security.pipeline_num_v1('lookups.intake_years_ahead', 2)::int, 2), 0);  -- fixed: the setting's own default
  v_profile uuid := (select id from search.profiles where code = 'portal-default');
  v_doc_countries text[] := array(with recursive t(c) as (select min(d.country_code) from search.course_documents d
                                    union all select (select min(d.country_code) from search.course_documents d where d.country_code > t.c) from t where t.c is not null)
                                  select t.c from t where t.c is not null);
  v_doc_levels text[] := array(with recursive t(c) as (select min(d.study_level_code) from search.course_documents d
                                 union all select (select min(d.study_level_code) from search.course_documents d where d.study_level_code > t.c) from t where t.c is not null)
                               select t.c from t where t.c is not null);
  -- constraints
  v_qcountries text[] := '{}'; v_states text[] := '{}'; v_cities text[] := '{}'; v_city_states text[] := '{}'; v_city_pcs text[] := '{}'; v_levels text[] := '{}';
  v_level_label text; v_level_value text; v_budget numeric; v_budget_cur text; v_cur_sym text; v_fee_year integer;
  v_dur_op text; v_dur_months numeric; v_dur_from text; v_month integer; v_month_year integer; v_month_from text;
  v_itypes text[] := '{}'; v_itype_key text; v_itype_from text; v_prov_ids uuid[] := '{}'; v_prov_label text;
  v_prog text; v_prog_from text; v_topic text; v_words text[] := '{}'; v_left text[];
  v_city_from text; v_city_corr boolean := false; v_unresolved jsonb := '[]'::jsonb;
  v_alias_it jsonb := coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'portal_search' and s.key = 'alias_institution_type'), '{}'::jsonb);
  v_alias_mo jsonb := coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'portal_search' and s.key = 'alias_month'), '{}'::jsonb);
  v_alias_pr jsonb := coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'portal_search' and s.key = 'alias_programme'), '{}'::jsonb);
  -- ranking and reply
  v_vec extensions.vector; v_key text; v_hybrid boolean := false; v_mtext text; v_rrf_k double precision; v_fts_w double precision; v_vec_w double precision;
  v_sort text; v_und jsonb := '[]'::jsonb; v_exact jsonb; v_alts jsonb; v_groups jsonb; v_exact_total integer := 0; v_alt_total integer := 0; v_ids uuid[]; v_alt_ids uuid[];
  v_stmt text; v_city_campuses uuid[] := '{}'; v_city_providers uuid[] := '{}'; v_month_name text; v_constraints text[] := '{}';
begin
  -- 1. normalise as v1 (case, accents, quotes, spaces)
  v_t := ' ' || trim(regexp_replace(regexp_replace(translate(lower(v_q_raw), 'àáâãäåāçćčèéêëēěìíîïīñńòóôõöøōùúûüūýÿžšř’‘`', 'aaaaaaaccceeeeeeiiiiinnooooooouuuuuyyzsr'''''''), '[^a-z0-9$.,'' -]+', ' ', 'g'), '\s+', ' ', 'g')) || ' ';

  -- 2. intake month (full names, and the alias_month short words), with a year right after it
  for r in select x.m mo, x.w from (select g mo, to_char(make_date(2000, g, 1), 'fmmonth') w from generate_series(1, 12) g  -- fixed: the twelve months
                                    union all select (a.value #>> '{}')::int, a.key from jsonb_each(v_alias_mo) a where jsonb_typeof(a.value) = 'number') x(m, w)
            order by length(x.w) desc loop
    m := regexp_match(v_t, '\m(' || r.w || ')\.?(\s+((19|20)[0-9]{2}))?\M');
    if m is not null and v_month is null then
      v_month := r.mo; v_month_year := case when m[3] is not null then m[3]::int end; v_month_from := btrim(m[1] || coalesce(' ' || m[3], ''));
      v_t := regexp_replace(v_t, '\m' || r.w || '\.?(\s+(19|20)[0-9]{2})?\M', ' ');
    end if;
  end loop;

  -- 3. budget (as v1), then a fee year: a year between last year and lookups.intake_years_ahead ahead, beside a budget or the words fee, fees or tuition
  m := regexp_match(v_t, '(under|below|less than|max(imum)?|up to|within|at most|cheaper than|no more than)\s*(a\$|au\$|aud|nz\$|nzd|c\$|cad|\$)?\s*([0-9][0-9,]*(\.[0-9]+)?)\s*(k|thousand)?');
  if m is not null then
    v_budget := replace(m[4], ',', '')::numeric * case when m[6] is not null then 1000 else 1 end;  -- fixed: "k" means thousands
    v_budget_cur := case when m[3] in ('nz$', 'nzd') then 'NZD' when m[3] in ('c$', 'cad') then 'CAD' else null end;
    v_t := regexp_replace(v_t, '(under|below|less than|max(imum)?|up to|within|at most|cheaper than|no more than)\s*(a\$|au\$|aud|nz\$|nzd|c\$|cad|\$)?\s*([0-9][0-9,]*(\.[0-9]+)?)\s*(k|thousand)?', ' ');
  end if;
  m := regexp_match(v_t, '\m((19|20)[0-9]{2})\M');
  if m is not null and m[1]::int between v_year - 1 and v_year + v_ahead and (v_budget is not null or v_t ~ '\m(fees?|tuition)\M') then
    v_fee_year := m[1]::int; v_t := regexp_replace(v_t, '\m' || m[1] || '\M', ' ');
  end if;
  v_t := regexp_replace(v_t, '\m(per year|a year|per annum|annually|each year|a yr|per yr|p\.a\.?|pa|tuition|fees?)(?![a-z])', ' ', 'g');

  -- 4. duration: "only 1.5 years", "18 months", "78 weeks", "3 semesters", "one and a half years"; only or exactly is equality, under or less than is at most, at least is at least
  v_t := regexp_replace(v_t, '\mone and a half\M', '1.5', 'g');
  m := regexp_match(v_t, '\m((only|exactly|just)\s+|(under|less than|at most|no more than)\s+|(at least|minimum|min|more than)\s+)?([0-9]+(\.[0-9]+)?|one|two|three|four|five|six)\s*(years?|yrs?|months?|mths?|weeks?|wks?|semesters?)\M');
  if m is not null then
    v_dur_months := (case m[5] when 'one' then 1 when 'two' then 2 when 'three' then 3 when 'four' then 4 when 'five' then 5 when 'six' then 6 else m[5]::numeric end)  -- fixed: number words
                    * case when m[7] ~ '^(y|yr)' then 12 when m[7] ~ '^m' then 1 when m[7] ~ '^w' then 12 / 52.0 when m[7] ~ '^s' then 6 end;  -- fixed: calendar arithmetic
    v_dur_months := round(v_dur_months);
    v_dur_op := case when m[3] is not null then 'le' when m[4] is not null then 'ge' else 'eq' end;
    v_dur_from := btrim(coalesce(m[1], '') || m[5] || ' ' || m[7]);
    v_t := regexp_replace(v_t, '\m((only|exactly|just)\s+|(under|less than|at most|no more than)\s+|(at least|minimum|min|more than)\s+)?([0-9]+(\.[0-9]+)?|one|two|three|four|five|six)\s*(years?|yrs?|months?|mths?|weeks?|wks?|semesters?)\M', ' ');
  end if;

  -- 5. punctuation and hyphens become spaces (as v1)
  v_t := ' ' || security.portal_fold_v1(v_t) || ' ';

  -- 6a. provider (before places and institution words, so "University of Sydney" stays a provider) (names and catalogue.provider_aliases, whole words, longest first; a cheap first look on the first word)
  for r in select z.pid, z.nm from (
             select p.id pid, security.portal_fold_v1(nm.n) nm
               from catalogue.providers p cross join lateral (values (p.display_name), (p.canonical_name), (p.short_name)) nm(n)
              where nm.n is not null and length(btrim(nm.n)) >= 3 and coalesce(p.lifecycle_status, 'active') = 'active'
                and split_part(btrim(regexp_replace(lower(nm.n), '[^a-z0-9'']+', ' ', 'g')), ' ', 1) = any(string_to_array(btrim(v_t), ' '))
             union
             select a.provider_id, security.portal_fold_v1(a.alias) from catalogue.provider_aliases a
              where (a.valid_to is null or a.valid_to >= v_today) and length(btrim(a.alias)) >= 2
                and split_part(btrim(regexp_replace(lower(a.alias), '[^a-z0-9'']+', ' ', 'g')), ' ', 1) = any(string_to_array(btrim(v_t), ' '))) z
            where z.nm <> '' order by length(z.nm) desc loop
    if position(' ' || r.nm || ' ' in v_t) > 0 then
      if not r.pid = any(v_prov_ids) then v_prov_ids := v_prov_ids || r.pid; end if;
      if v_prov_label is null then v_prov_label := (select coalesce(nullif(p.display_name, ''), p.canonical_name) from catalogue.providers p where p.id = r.pid); end if;
      v_t := replace(v_t, ' ' || r.nm || ' ', ' ');
    end if;
  end loop;

  -- 6. countries, states and campus cities (as v1)
  for r in select distinct co.iso_alpha2 code, security.portal_fold_v1(co.name) nm from ref.countries co where co.iso_alpha2 = any(v_doc_countries) order by 2 loop
    if position(' ' || r.nm || ' ' in v_t) > 0 then v_qcountries := v_qcountries || r.code; v_t := replace(v_t, ' ' || r.nm || ' ', ' '); end if;
  end loop;
  for r in select s.code, security.portal_fold_v1(s.name) nm, lower(split_part(s.code, '-', 2)) short, co.iso_alpha2 cc
             from ref.subdivisions s join ref.countries co on co.id = s.country_id
            where co.iso_alpha2 = any(v_doc_countries)
              and (s.id in (select ca.subdivision_id from catalogue.campuses ca where ca.subdivision_id is not null)
                   or s.id in (select pr.subdivision_id from catalogue.providers pr where pr.subdivision_id is not null))
            order by length(s.name) desc loop
    if position(' ' || r.nm || ' ' in v_t) > 0 then v_states := v_states || r.code; v_t := replace(v_t, ' ' || r.nm || ' ', ' ');
    elsif r.cc = 'AU' and position(' ' || r.short || ' ' in v_t) > 0 then v_states := v_states || r.code; v_t := replace(v_t, ' ' || r.short || ' ', ' ');
    end if;
  end loop;
  for r in select y.nm, y.sc from (
             select security.portal_fold_v1(z.city) nm, array_agg(distinct z.code) filter (where z.code is not null) sc
               from (select distinct trim(ca.city) city, s.code from catalogue.campuses ca left join ref.subdivisions s on s.id = ca.subdivision_id
                      where ca.city is not null and length(trim(ca.city)) >= 3 and coalesce(ca.status, 'active') = 'active'
                        and (ca.city ~ '[^[:ascii:]]'
                             or (lower(ca.city) like any (array(select '%' || w || '%' from unnest(string_to_array(btrim(v_t), ' ')) w where w <> ''))
                                 and split_part(btrim(regexp_replace(lower(ca.city), '[^a-z0-9'']+', ' ', 'g')), ' ', 1) = any(string_to_array(btrim(v_t), ' '))))) z
              group by 1) y
            where y.nm <> '' and position(' ' || y.nm || ' ' in v_t) > 0 order by length(y.nm) desc loop
    if position(' ' || r.nm || ' ' in v_t) > 0 then
      v_cities := v_cities || r.nm; v_city_states := v_city_states || coalesce(r.sc, '{}'); v_t := replace(v_t, ' ' || r.nm || ' ', ' ');
    end if;
  end loop;

  -- 7. institution type (alias_institution_type words)
  for r in select a.key w, array(select jsonb_array_elements_text(a.value)) codes from jsonb_each(v_alias_it) a where jsonb_typeof(a.value) = 'array' order by length(a.key) desc loop
    if position(' ' || r.w || ' ' in v_t) > 0 then
      if v_itype_key is null then v_itype_key := coalesce(r.codes[1], r.w); v_itype_from := r.w; end if;  -- the value is the first type code the word names (uni -> university)
      v_itypes := array(select distinct x from unnest(v_itypes || r.codes) x); v_t := replace(v_t, ' ' || r.w || ' ', ' ');
    end if;
  end loop;

  -- 9. study level (as v1)
  for r in select * from (values
      (1, '\m(graduate|grad)\s*(certificate|cert)\M', 'graduate_certificate', 'Graduate Certificate', 'graduate certificate'),
      (2, '\m(graduate|grad)\s*(diploma|dip)\M', 'graduate_diploma', 'Graduate Diploma', 'graduate diploma'),
      (3, '\m(advanced|adv)\s*(diploma|dip)\M', 'advanced_diploma', 'Advanced Diploma', 'advanced diploma'),
      (4, '\m(associate|assoc)\s+degree\M', 'associate_degree', 'Associate Degree', 'associate degree'),
      (5, '\m(phd|doctorate|doctoral|doctor of philosophy)\M', 'doctorate', 'Doctorate', 'doctorate'),
      (6, '\m(masters?|master''s|mba|msc)\M', 'masters%', 'Master', 'master'),
      (7, '\m(bachelors?|bachelor''s|undergraduate)\M', 'bachelor%', 'Bachelor', 'bachelor'),
      (8, '\mcertificate\s+(iv|4)\M', 'certificate_iv', 'Certificate IV', 'certificate iv'),
      (9, '\mcertificate\s+(iii|3)\M', 'certificate_iii', 'Certificate III', 'certificate iii'),
      (10, '\mdiploma\M', 'diploma', 'Diploma', 'diploma'),
      (11, '\mfoundation\M', 'foundation', 'Foundation', 'foundation')) v(n, pat, code, label, val) order by n loop  -- fixed: the grammar of level words, mapped onto the live level codes
    if v_level_label is null and v_t ~ r.pat then
      v_levels := array(select l from unnest(v_doc_levels) l where l like r.code);
      v_level_label := r.label; v_level_value := r.val; v_t := regexp_replace(v_t, r.pat, ' ', 'g');
    end if;
  end loop;

  -- 10. the words left, without the small words (as v1's topic list, less the institution words now read as a constraint)
  v_left := array(select u.w from unnest(string_to_array(btrim(regexp_replace(regexp_replace(v_t, '\m(in|of|at|for|the|a|an|and|or|with|near|around|course|courses|degree|degrees|program|programme|programs|study|studying|studies|college|online|campus|international|students?|want|looking|find|me|my|i|to|on|from|only|intake|intakes|starting|start)\M', ' ', 'g'), '[^a-z0-9'' ]+|\s+', ' ', 'g')), ' ')) with ordinality u(w, n) where u.w <> '' order by u.n);

  -- 11. spelling: with no city typed, one left word of 4 or more letters that is not a word of the course titles may be a misspelt campus city
  if cardinality(v_cities) = 0 and (v_d_short > 0 or v_d_long > 0) then
    foreach v_w in array v_left loop
      continue when length(v_w) < 4 or v_w ~ '[0-9]';
      continue when exists (select 1 from search.course_documents d where d.course_title ilike '%' || v_w || '%' and (' ' || security.portal_fold_v1(d.course_title) || ' ') like '% ' || v_w || ' %');  -- a title word is never a place
      declare v_max integer := case when length(v_w) >= 7 then v_d_long else v_d_short end; v_best integer; v_cands text[]; v_next integer;
      begin
        continue when v_max = 0;
        create temp table if not exists portal_v2_typo (nm text primary key, dist integer, sc text[]) on commit drop;
        truncate pg_temp.portal_v2_typo;
        insert into pg_temp.portal_v2_typo
        select y.nm, security.portal_edit_distance_v1(v_w, y.nm, v_max + 1), y.sc from (
          select security.portal_fold_v1(trim(ca.city)) nm, array_agg(distinct s.code) filter (where s.code is not null) sc
            from catalogue.campuses ca left join ref.subdivisions s on s.id = ca.subdivision_id
           where ca.city is not null and length(trim(ca.city)) >= 3 and coalesce(ca.status, 'active') = 'active' and abs(length(trim(ca.city)) - length(v_w)) <= v_max + 1
           group by 1) y
         where y.nm !~ ' ' on conflict do nothing;
        select min(dist) into v_best from pg_temp.portal_v2_typo where dist <= v_max;
        if v_best is not null then
          v_cands := array(select nm from pg_temp.portal_v2_typo where dist = v_best order by nm);
          select min(dist) into v_next from pg_temp.portal_v2_typo where dist > v_best;
          if cardinality(v_cands) = 1 and (v_next is null or v_next >= v_best + 1) then
            v_cities := array[v_cands[1]]; v_city_from := v_w; v_city_corr := true;
            v_city_states := coalesce((select sc from pg_temp.portal_v2_typo where nm = v_cands[1]), '{}');
            v_left := array_remove(v_left, v_w);
            exit;
          elsif cardinality(v_cands) > 1 then
            v_unresolved := v_unresolved || jsonb_build_object('word', v_w, 'candidates', (select jsonb_agg(jsonb_build_object('key', 'city', 'value', c) order by c) from unnest(v_cands) c));
            v_left := array_remove(v_left, v_w);
          end if;
        end if;
      end;
    end loop;
  end if;
  if cardinality(v_cities) > 0 then
    v_city_pcs := array(select a.postcode from destination.abs_postcode_sua_shares a, unnest(v_cities) vc
                         where a.sua_name ilike '%' || replace(vc, ' ', '%') || '%'
                           and (security.portal_fold_v1(a.sua_name) = vc or security.portal_fold_v1(split_part(a.sua_name, ' - ', 1)) = vc) and a.share >= v_share);
  end if;

  -- 12. programme: an alias_programme short form, or the longest run of left words found whole in a course title; the rest is the topic (ranking only)
  v_left := array(select coalesce(v_alias_pr->>w, w) from unnest(v_left) w);
  v_left := string_to_array(btrim(array_to_string(v_left, ' ')), ' ');
  if cardinality(v_left) > 0 and v_left <> array[''] then
    <<grams>>
    for v_gn in reverse least(cardinality(v_left), 6) .. 1 loop  -- fixed: the longest programme phrase tried (words)
      for v_gi in 1 .. cardinality(v_left) - v_gn + 1 loop
        v_w := array_to_string(v_left[v_gi:v_gi + v_gn - 1], ' ');
        continue when length(v_w) < 3 or plainto_tsquery('english', v_w)::text = '';
        if exists (select 1 from search.course_documents d where d.course_title ilike '%' || replace(v_w, ' ', '%') || '%'
                     and (' ' || security.portal_fold_v1(d.course_title) || ' ') like '% ' || v_w || ' %') then
          v_prog := v_w; v_prog_from := v_w;
          v_left := v_left[1:v_gi - 1] || v_left[v_gi + v_gn:cardinality(v_left)];
          exit grams;
        end if;
      end loop;
    end loop;
  end if;
  v_topic := (select string_agg(z.w, ' ' order by z.n) from (select u.w, min(u.n) n from unnest(v_left) with ordinality u(w, n) where u.w <> '' group by u.w order by 2 limit v_maxwords) z);
  if coalesce(v_topic, '') = '' then v_topic := null; end if;

  -- 13. removals (a removed chip is not applied and not returned), then Study in
  if 'country' = any(v_removed) then v_qcountries := '{}'; end if;
  if 'city' = any(v_removed) or 'location' = any(v_removed) then v_cities := '{}'; v_city_states := '{}'; v_city_pcs := '{}'; v_city_corr := false; end if;
  if 'state' = any(v_removed) or 'location' = any(v_removed) then v_states := '{}'; end if;
  if 'level' = any(v_removed) then v_levels := '{}'; v_level_label := null; end if;
  if 'budget' = any(v_removed) then v_budget := null; end if;
  if 'fee_year' = any(v_removed) then v_fee_year := null; end if;
  if 'duration' = any(v_removed) then v_dur_months := null; end if;
  if 'intake_month' = any(v_removed) then v_month := null; end if;
  if 'institution_type' = any(v_removed) then v_itypes := '{}'; end if;
  if 'provider' = any(v_removed) then v_prov_ids := '{}'; end if;
  if 'programme' = any(v_removed) then v_topic := nullif(concat_ws(' ', v_prog, v_topic), ''); v_prog := null; end if;
  if 'topic' = any(v_removed) then v_topic := null; end if;
  if v_budget is not null then
    v_budget_cur := coalesce(v_budget_cur, case when v_qcountries = array['NZ'] or v_countries = array['NZ'] then 'NZD' when v_qcountries = array['CA'] or v_countries = array['CA'] then 'CAD' else 'AUD' end);
    v_cur_sym := case v_budget_cur when 'NZD' then 'NZ$' when 'CAD' then 'C$' else 'A$' end;
  end if;
  if cardinality(v_countries) > 0 then
    v_qcountries := case when cardinality(v_qcountries) > 0 then array(select unnest(v_qcountries) intersect select unnest(v_countries)) else v_countries end;
    if cardinality(v_qcountries) = 0 then v_qcountries := array['--']; end if;  -- fixed: a code no country has
  end if;

  -- 14. what was understood, in the reply's shape (constraints first, the topic last)
  if v_level_label is not null then v_und := v_und || jsonb_build_object('key', 'level', 'label', v_level_label, 'value', v_level_value, 'kind', 'constraint', 'removable', true); v_constraints := v_constraints || 'level'::text; end if;
  if v_prog is not null then v_und := v_und || jsonb_build_object('key', 'programme', 'label', initcap(v_prog), 'value', v_prog, 'kind', 'constraint', 'removable', true); v_constraints := v_constraints || 'programme'::text; end if;
  if cardinality(v_qcountries) > 0 and v_qcountries <> array['--'] and cardinality(v_countries) = 0 then
    v_und := v_und || jsonb_build_object('key', 'country', 'label', (select string_agg(co.name, ' / ') from ref.countries co where co.iso_alpha2 = any(v_qcountries)), 'value', to_jsonb(v_qcountries), 'kind', 'constraint', 'removable', true);
  end if;
  if cardinality(v_states) > 0 then
    v_und := v_und || jsonb_build_object('key', 'state', 'label', (select string_agg(s.name, ' / ') from ref.subdivisions s where s.code = any(v_states)), 'value', to_jsonb(v_states), 'kind', 'constraint', 'removable', true); v_constraints := v_constraints || 'state'::text;
  end if;
  if cardinality(v_cities) > 0 then
    v_und := v_und || (jsonb_build_object('key', 'city', 'label', (select string_agg(initcap(c), ' / ') from unnest(v_cities) c), 'value', v_cities[1], 'kind', 'constraint', 'removable', true)
                       || case when v_city_corr then jsonb_build_object('from', v_city_from, 'corrected', true) else '{}'::jsonb end);
    v_constraints := v_constraints || 'city'::text;
  end if;
  if cardinality(v_itypes) > 0 then
    v_und := v_und || jsonb_build_object('key', 'institution_type', 'label', initcap(v_itype_key), 'value', v_itype_key, 'codes', to_jsonb(v_itypes), 'from', v_itype_from, 'kind', 'constraint', 'removable', true); v_constraints := v_constraints || 'institution_type'::text;
  end if;
  if cardinality(v_prov_ids) > 0 then
    v_und := v_und || jsonb_build_object('key', 'provider', 'label', v_prov_label, 'value', to_jsonb(v_prov_ids), 'kind', 'constraint', 'removable', true); v_constraints := v_constraints || 'provider'::text;
  end if;
  if v_budget is not null then
    v_und := v_und || jsonb_build_object('key', 'budget', 'label', 'Under ' || v_cur_sym || to_char(v_budget, 'FM999,999,999') || ' a year' || coalesce(' (' || v_fee_year || ' fee)', ''),
                                         'value', jsonb_build_object('amount', v_budget, 'currency', v_budget_cur, 'basis', 'annual', 'fee_year', v_fee_year), 'kind', 'constraint', 'removable', true);
    v_constraints := v_constraints || 'budget'::text;
  end if;
  if v_fee_year is not null then v_und := v_und || jsonb_build_object('key', 'fee_year', 'label', v_fee_year || ' fee', 'value', v_fee_year, 'kind', 'constraint', 'removable', true); v_constraints := v_constraints || 'fee_year'::text; end if;
  if v_dur_months is not null then
    v_und := v_und || jsonb_build_object('key', 'duration', 'label', case v_dur_op when 'le' then 'At most ' when 'ge' then 'At least ' else '' end || v_dur_months || ' months',
                                         'value', jsonb_build_object('op', v_dur_op, 'months', v_dur_months), 'from', v_dur_from, 'kind', 'constraint', 'removable', true);
    v_constraints := v_constraints || 'duration'::text;
  end if;
  if v_month is not null then
    v_month_name := to_char(make_date(2000, v_month, 1), 'FMMonth');
    v_und := v_und || jsonb_build_object('key', 'intake_month', 'label', v_month_name || coalesce(' ' || v_month_year, '') || ' intake',
                                         'value', jsonb_build_object('month', v_month, 'year', v_month_year), 'from', v_month_from, 'kind', 'constraint', 'removable', true);
    v_constraints := v_constraints || 'intake_month'::text;
  end if;
  if v_topic is not null then v_und := v_und || jsonb_build_object('key', 'topic', 'label', 'Ranks by: ' || v_topic, 'value', v_topic, 'kind', 'ranking', 'removable', true); end if;

  -- nothing to go on: answer at once (as v1)
  if v_topic is null and v_prog is null and cardinality(v_constraints) = 0 and cardinality(v_qcountries) = 0 and v_provider is null and jsonb_array_length(v_unresolved) = 0 then
    return jsonb_build_object('understood', '[]'::jsonb, 'unresolved', '[]'::jsonb, 'exact', '[]'::jsonb, 'exact_total', 0, 'alternatives', '[]'::jsonb, 'alternatives_total', 0,
                              'alternative_groups', '[]'::jsonb, 'statement', null, 'sort', null, 'sorts', '["best","level_fee","fee_asc","fee_desc","next_intake"]'::jsonb,
                              'ranking', 'title', 'removed_kinds', v_scrub->'removed_kinds', 'alternatives_default', security.portal_search_text_v1('alternatives_default', 'collapsed'),
                              'near_misses', '[]'::jsonb, 'relaxations', '[]'::jsonb, 'relaxation', null, 'total', 0, 'version', 'v2');
  end if;

  -- 15. meaning vector of the programme and topic words (scrubbed text only): a cached one, otherwise asked for now (as v1, within query_embed_daily_max)
  v_mtext := nullif(concat_ws(' ', v_prog, v_topic), '');
  if v_mtext is not null then
    v_key := 'portal:' || md5(v_model || '|' || v_mtext);
    select c.embedding into v_vec from search.query_embedding_cache c where c.cache_key = v_key and c.model_name = v_model and c.expires_at > now();
    if v_vec is not null then
      update search.query_embedding_cache set hit_count = hit_count + 1, last_used_at = now(),
             expires_at = greatest(expires_at, now() + make_interval(hours => security.portal_search_num_v1('query_cache_hours', 720)::int)) where cache_key = v_key;
      v_hybrid := true;
    elsif (select count(*) from search.query_embedding_cache c where c.cache_key like 'portal:%' and c.created_at >= v_today::timestamp at time zone 'Australia/Melbourne')
            < security.portal_search_num_v1('query_embed_daily_max', 5000) then
      perform pipeline.svc_pilot_submit_nonce('coverage-sweep', jsonb_build_object('mode', 'portal_search_embed', 'query_key', v_key, 'text', v_mtext));
    end if;
    v_words := array(select w from (select w, min(n) n from unnest(string_to_array(v_mtext, ' ')) with ordinality u(w, n) where length(w) >= 2 and plainto_tsquery('english', w)::text <> '' group by w) z order by n limit v_maxwords);
  end if;
  create temp table if not exists portal_search_vec (course_id uuid primary key, sim real, vpos integer) on commit drop;
  truncate pg_temp.portal_search_vec;
  if v_vec is not null then
    perform set_config('hnsw.iterative_scan', 'relaxed_order', true);
    perform set_config('hnsw.ef_search', v_pool::text, true);
    insert into pg_temp.portal_search_vec
    select x.course_id, (1 - x.dist)::real, row_number() over (order by x.dist, x.course_id)::int
      from (select e.course_id, e.content_hash, e.embedding operator(extensions.<=>) v_vec dist from search.course_embeddings e
             where e.profile_id = v_profile and e.model_name = v_model order by e.embedding operator(extensions.<=>) v_vec limit v_pool) x
      join search.course_documents d on d.course_id = x.course_id and d.semantic_content_hash = x.content_hash
    on conflict do nothing;
  end if;

  v_sort := lower(coalesce(nullif(p_args->>'sort', ''), case when v_level_label is not null then security.portal_search_text_v1('default_sort_with_level', 'best') else security.portal_search_text_v1('default_sort_without_level', 'level_fee') end));
  if v_sort not in ('best', 'level_fee', 'fee_asc', 'fee_desc', 'next_intake') then v_sort := 'best'; end if;

  -- 16. the courses in the city (campus in the city or its urban-area postcodes; a course with no campus by its provider's city), as the oracles test it
  create temp table if not exists portal_v2_city (course_id uuid primary key) on commit drop;
  truncate pg_temp.portal_v2_city;
  if cardinality(v_cities) > 0 then
    v_city_campuses := array(select ca.id from catalogue.campuses ca
                              where coalesce(ca.status, 'active') = 'active'
                                and (ca.postcode = any(v_city_pcs)
                                     or ((ca.city ~ '[^[:ascii:]]|`' or exists (select 1 from unnest(v_cities) vc where lower(ca.city) like '%' || replace(vc, ' ', '%') || '%'))
                                         and security.portal_fold_v1(ca.city) = any(v_cities))));
    v_city_providers := array(select p.id from catalogue.providers p
                               where (p.primary_city ~ '[^[:ascii:]]|`' or exists (select 1 from unnest(v_cities) vc where lower(p.primary_city) like '%' || replace(vc, ' ', '%') || '%'))
                                 and security.portal_fold_v1(p.primary_city) = any(v_cities));
    insert into pg_temp.portal_v2_city select distinct cc.course_id from catalogue.course_campuses cc where cc.campus_id = any(v_city_campuses) on conflict do nothing;
    insert into pg_temp.portal_v2_city
    select c.id from catalogue.courses c where c.provider_id = any(v_city_providers) and not exists (select 1 from catalogue.course_campuses cc where cc.course_id = c.id)
    on conflict do nothing;
  end if;

  -- 17. every course in scope that meets the constraints an alternative may never miss (level, country, Study in, provider chosen on the screen), with each constraint judged
  create temp table if not exists portal_v2_pass (course_id uuid primary key, title text, level_code text, level_sort integer, fee jsonb, fee_cur text,
    prog_ok boolean, city_ok boolean, state_ok boolean, budget_ok boolean, fee_year_ok boolean, itype_ok boolean, prov_ok boolean, dur_ok boolean, intake_ok boolean,
    sim real, next_start date, unmet integer) on commit drop;
  truncate pg_temp.portal_v2_pass;
  insert into pg_temp.portal_v2_pass (course_id, title, level_code, level_sort, fee, fee_cur, prog_ok, city_ok, state_ok, budget_ok, fee_year_ok, itype_ok, prov_ok, dur_ok, intake_ok, sim, next_start)
  select d.course_id, coalesce(nullif(c.display_title, ''), c.canonical_title), d.study_level_code, sl.sort_order,
         f.fee, f.fee->>'currency',
         v_prog is null or (' ' || security.portal_fold_v1(coalesce(nullif(c.display_title, ''), c.canonical_title)) || ' ') like '% ' || v_prog || ' %',
         cardinality(v_cities) = 0 or ci.course_id is not null,
         cardinality(v_states) = 0 or d.subdivision_codes && v_states,
         v_budget is null or (f.fee is not null and f.fee->>'currency' = v_budget_cur and f.fee->>'basis' = 'annual' and (f.fee->>'amount')::numeric <= v_budget),
         v_fee_year is null or f.fee is not null,
         cardinality(v_itypes) = 0 or exists (select 1 from catalogue.providers p join ref.provider_types t on t.id = p.provider_type_id where p.id = d.provider_id and t.code = any(v_itypes)),
         cardinality(v_prov_ids) = 0 or d.provider_id = any(v_prov_ids),
         v_dur_months is null or coalesce(case v_dur_op when 'le' then security.portal_duration_months_v1(c.duration_value, c.duration_unit) <= v_dur_months
                                                        when 'ge' then security.portal_duration_months_v1(c.duration_value, c.duration_unit) >= v_dur_months
                                                        else security.portal_duration_months_v1(c.duration_value, c.duration_unit) = v_dur_months end, false),
         v_month is null or exists (select 1 from catalogue.course_intakes i
                                     where i.course_id = d.course_id and i.status = 'active' and (i.start_date is null or i.start_date >= v_today)
                                       and (extract(month from i.start_date) = v_month or (i.start_date is null and lower(i.intake_label) ~ ('\m' || lower(to_char(make_date(2000, v_month, 1), 'Mon')))))
                                       and (v_month_year is null or coalesce(extract(year from i.start_date)::int, i.intake_year) = v_month_year)
                                       and (cardinality(v_cities) = 0 or i.campus_id is null
                                            or exists (select 1 from catalogue.campuses ca where ca.id = i.campus_id and security.portal_fold_v1(ca.city) = any(v_cities)))),
         vv.sim,
         case when v_sort = 'next_intake' then (select min(i.start_date) from catalogue.course_intakes i where i.course_id = d.course_id and i.status = 'active' and i.start_date >= v_today) end
    from search.course_documents d
    join catalogue.courses c on c.id = d.course_id and c.lifecycle_status = 'active' and (v_scope <> 'published' or c.publication_status = 'published') and c.open_to_international is not false
    left join ref.study_levels sl on sl.code = d.study_level_code
    left join pg_temp.portal_v2_city ci on ci.course_id = d.course_id
    left join pg_temp.portal_search_vec vv on vv.course_id = d.course_id
    cross join lateral (select case when v_fee_year is null then portal.primary_fee_v1(d.provider_tuition_options, d.provider_annual_tuition_amount, d.provider_annual_tuition_currency)
                                    else (select jsonb_build_object('per_year', (o->>'amount')::numeric, 'amount', (o->>'amount')::numeric, 'currency', o->>'currency', 'year', (o->>'fee_year')::int, 'basis', 'annual')
                                            from jsonb_array_elements(case when jsonb_typeof(d.provider_tuition_options) = 'array' then d.provider_tuition_options else '[]'::jsonb end) o
                                           where o->>'basis' = 'annual' and (o->>'fee_year')::int = v_fee_year and (o->>'amount') ~ '^[0-9]+(\.[0-9]+)?$' and (o->>'amount')::numeric > 0
                                           order by case when o->>'currency' = coalesce(v_budget_cur, o->>'currency') then 0 else 1 end, (o->>'amount')::numeric limit 1) end fee) f  -- fixed: the fee of the requested year, the budget's currency first
   where (cardinality(v_qcountries) = 0 or d.country_code = any(v_qcountries))
     and (cardinality(v_levels) = 0 or d.study_level_code = any(v_levels))
     and (v_provider is null or d.provider_id = v_provider)
     and (v_prog is null
          or (d.course_title ilike '%' || replace(v_prog, ' ', '%') || '%')
          or vv.sim >= v_simmin);
  update pg_temp.portal_v2_pass set unmet = (case when prog_ok then 0 else 1 end) + (case when city_ok then 0 else 1 end) + (case when state_ok then 0 else 1 end)
                                           + (case when v_budget is not null then (case when budget_ok and fee_year_ok then 0 else 1 end) else (case when fee_year_ok then 0 else 1 end) end) + (case when itype_ok then 0 else 1 end) + (case when prov_ok then 0 else 1 end)
                                           + (case when dur_ok then 0 else 1 end) + (case when intake_ok then 0 else 1 end);
  -- a programme is missed only by a course close in meaning
  delete from pg_temp.portal_v2_pass where not prog_ok and coalesce(sim, 0) < v_simmin;
  analyze pg_temp.portal_v2_pass;
  if jsonb_array_length(v_unresolved) > 0 then update pg_temp.portal_v2_pass set unmet = unmet + 1000; end if;  -- fixed: nothing is exact until an unresolved word is chosen
  select count(*) filter (where unmet = 0), count(*) filter (where unmet between 1 and v_max_unmet) into v_exact_total, v_alt_total from pg_temp.portal_v2_pass;

  -- 18. order: best (words and meaning fused as v1), level_fee, fee_asc, fee_desc, next_intake
  create temp table if not exists portal_search_rank (course_id uuid primary key, pos integer, fts real, sim real) on commit drop;
  truncate pg_temp.portal_search_rank;
  select coalesce((pr.config->>'rrf_k')::double precision, 60), coalesce((pr.config->>'fts_weight')::double precision, 1.0), coalesce((pr.config->>'vector_weight')::double precision, 0.55)  -- fixed: the shared ranker's own defaults
    into v_rrf_k, v_fts_w, v_vec_w from search.profiles pr where pr.id = v_profile;
  insert into pg_temp.portal_search_rank
  select z.course_id, row_number() over (order by z.score desc, z.fts desc nulls last, z.sim desc nulls last, z.title, z.course_id)::int, z.fts, z.sim
    from (select f.course_id, f.title, f.fts, f.sim,
                 case when f.fts > 0 then coalesce(v_fts_w, 1.0) / (coalesce(v_rrf_k, 60) + f.fpos) else 0 end
                 + case when f.sim is not null then coalesce(v_vec_w, 0.55) / (coalesce(v_rrf_k, 60) + f.vpos) else 0 end score
            from (select t.*, row_number() over (order by t.fts desc nulls last, t.course_id) fpos, row_number() over (order by t.sim desc nulls last, t.course_id) vpos
                    from (select s.course_id, s.title, s.sim,
                                 (select count(*) from unnest(v_words) w where (' ' || security.portal_fold_v1(s.title) || ' ') like '% ' || w || ' %')::real fts
                            from pg_temp.portal_v2_pass s where s.unmet <= v_max_unmet) t) f) z;

  v_limit := least(greatest(coalesce(case when p_args->>'page_size' ~ '^[0-9]{1,4}$' then (p_args->>'page_size')::int end, v_page), 1), 500);  -- fixed: a page of at most 500 cards
  v_offset := greatest(coalesce(case when p_args->>'offset' ~ '^[0-9]{1,6}$' then (p_args->>'offset')::int end, 0), 0);
  select array_agg(x.course_id order by x.rn) into v_ids from (
    select s.course_id, row_number() over (order by
             case when v_sort = 'level_fee' then s.level_sort end nulls last,
             case when v_sort in ('level_fee', 'fee_asc') then (s.fee->>'amount')::numeric end asc nulls last,
             case when v_sort = 'fee_desc' then (s.fee->>'amount')::numeric end desc nulls last,
             case when v_sort = 'next_intake' then s.next_start end asc nulls last,
             rk.pos, s.title, s.course_id) rn
      from pg_temp.portal_v2_pass s left join pg_temp.portal_search_rank rk on rk.course_id = s.course_id where s.unmet = 0) x
   where x.rn > v_offset and x.rn <= v_offset + v_limit;
  select array_agg(x.course_id order by x.rn) into v_alt_ids from (
    select s.course_id, row_number() over (order by s.unmet, rk.pos, s.title, s.course_id) rn
      from pg_temp.portal_v2_pass s left join pg_temp.portal_search_rank rk on rk.course_id = s.course_id where s.unmet between 1 and v_max_unmet) x
   where x.rn <= v_limit;

  -- 19. cards (v1 cards, plus met[], intakes[] in date order with year and campus city, and the fee the constraint was judged on)
  with cards as (select e.card, e.ord from jsonb_array_elements(catalogue.portal_course_cards_v1(coalesce(v_ids, '{}') || coalesce(v_alt_ids, '{}'), v_cities, v_simmin,
                                                               jsonb_build_object('postcodes', to_jsonb(v_city_pcs), 'states', to_jsonb(v_states)))) with ordinality e(card, ord)),
       ext as (select c.ord, (c.card->>'course_id')::uuid id,
                      c.card || jsonb_build_object(
                        'fee', coalesce(s.fee, c.card->'fee'),
                        'intakes', coalesce((select jsonb_agg(jsonb_build_object('label', i.intake_label, 'start_date', i.start_date, 'year', coalesce(extract(year from i.start_date)::int, i.intake_year),
                                                                                  'month', extract(month from i.start_date)::int, 'campus_city', nullif(btrim(ca.city), ''))
                                                              order by coalesce(i.start_date, make_date(coalesce(i.intake_year, v_year), 12, 31)), i.intake_label, i.id)  -- fixed: a month-only intake after the dated ones of its year
                                               from catalogue.course_intakes i left join catalogue.campuses ca on ca.id = i.campus_id
                                              where i.course_id = s.course_id and i.status = 'active' and (i.start_date is null or i.start_date >= v_today)), '[]'::jsonb),
                        'met', to_jsonb(array_remove(array[case when v_level_label is not null then 'level' end, case when v_prog is not null and s.prog_ok then 'programme' end,
                                                           case when cardinality(v_cities) > 0 and s.city_ok then 'city' end, case when cardinality(v_states) > 0 and s.state_ok then 'state' end,
                                                           case when v_budget is not null and s.budget_ok and s.fee_year_ok then 'budget' end, case when v_fee_year is not null and s.fee_year_ok then 'fee_year' end,
                                                           case when cardinality(v_itypes) > 0 and s.itype_ok then 'institution_type' end, case when cardinality(v_prov_ids) > 0 and s.prov_ok then 'provider' end,
                                                           case when v_dur_months is not null and s.dur_ok then 'duration' end, case when v_month is not null and s.intake_ok then 'intake_month' end], null))) card,
                      s.*
                 from cards c join pg_temp.portal_v2_pass s on s.course_id = (c.card->>'course_id')::uuid)
  select coalesce((select jsonb_agg(x.card order by x.ord) from ext x where x.unmet = 0), '[]'::jsonb),
         coalesce((select jsonb_agg(jsonb_build_object('course', x.card, 'group', g.grp, 'unmet', g.unmet) order by x.ord)
                     from ext x cross join lateral (
                       select (array_agg(u.k order by u.n))[1] grp, jsonb_agg(jsonb_build_object('key', u.k, 'text', u.t) order by u.n) unmet
                         from (values
                           (1, 'programme', case when not x.prog_ok then 'Related programme (not ' || initcap(v_prog) || ')' end),
                           (2, 'city', case when not x.city_ok then 'Not in ' || (select string_agg(initcap(c), ' / ') from unnest(v_cities) c) end),
                           (3, 'state', case when not x.state_ok then 'Not in ' || (select string_agg(s.name, ' / ') from ref.subdivisions s where s.code = any(v_states)) end),
                           (4, case when v_budget is null then 'fee_year' else 'budget' end, case when not (x.budget_ok and x.fee_year_ok) then
                                           case when x.fee is null and v_fee_year is not null then 'No ' || v_fee_year || ' fee published'
                                                when x.fee is null then 'Fee not recorded'
                                                when v_budget is null then 'No ' || v_fee_year || ' fee published'
                                                when x.fee->>'currency' is distinct from v_budget_cur then 'Fee in ' || coalesce(x.fee->>'currency', 'another currency')
                                                else 'Above the budget (' || coalesce((x.fee->>'year') || ' fee ', '') || v_cur_sym || to_char((x.fee->>'amount')::numeric, 'FM999,999,999') || ')' end end),
                           (5, 'institution_type', case when not x.itype_ok then
                                           coalesce((select t.name || ', not ' || initcap(v_itype_key) from catalogue.providers p join catalogue.courses c on c.provider_id = p.id
                                                       join ref.provider_types t on t.id = p.provider_type_id where c.id = x.course_id), 'Institution type not recorded') end),
                           (6, 'provider', case when not x.prov_ok then 'Not ' || v_prov_label end),
                           (7, 'duration', case when not x.dur_ok then
                                           coalesce((select 'Duration ' || security.portal_duration_months_v1(c.duration_value, c.duration_unit) || ' months' from catalogue.courses c
                                                      where c.id = x.course_id and security.portal_duration_months_v1(c.duration_value, c.duration_unit) is not null), 'Duration not recorded') end),
                           (8, 'intake_month', case when not x.intake_ok then
                                           coalesce('No ' || v_month_name || ' intake (' || nullif((select string_agg(to_char(z.sd, 'Mon YYYY'), ', ' order by z.sd)
                                                      from (select i.start_date sd from catalogue.course_intakes i where i.course_id = x.course_id and i.status = 'active' and i.start_date >= v_today
                                                             order by i.start_date limit 3) z), '') || ')',  -- fixed: the next three intakes named
                                                    case when exists (select 1 from catalogue.course_intakes i where i.course_id = x.course_id and i.status = 'active') then 'No ' || v_month_name || ' intake' else 'Intake not recorded' end) end)) u(n, k, t)
                        where u.t is not null) g
                    where x.unmet between 1 and v_max_unmet), '[]'::jsonb)
    into v_exact, v_alts;

  select coalesce(jsonb_agg(jsonb_build_object('key', z.grp, 'label', case z.grp when 'programme' then 'Related programmes' when 'city' then 'Outside ' || (select string_agg(initcap(c), ' / ') from unnest(v_cities) c)
                                                                         when 'state' then 'Outside the state' when 'budget' then 'Over budget or fee not recorded' when 'fee_year' then 'No ' || v_fee_year || ' fee published' when 'institution_type' then 'Other institution types'
                                                                         when 'provider' then 'Other providers' when 'duration' then 'Other durations' when 'intake_month' then 'Misses the ' || v_month_name || ' intake' else 'Other' end,
                                                       'count', z.n) order by z.n desc, z.grp), '[]'::jsonb)
    into v_groups
    from (select case when not prog_ok then 'programme' when not city_ok then 'city' when not state_ok then 'state' when not (budget_ok and fee_year_ok) then case when v_budget is null then 'fee_year' else 'budget' end
                      when not itype_ok then 'institution_type' when not prov_ok then 'provider' when not dur_ok then 'duration' when not intake_ok then 'intake_month' end grp, count(*) n
            from pg_temp.portal_v2_pass where unmet between 1 and v_max_unmet group by 1) z;

  v_stmt := v_exact_total || ' ' || case when v_exact_total = 1 then 'course' else 'courses' end
            || coalesce(' at ' || lower(v_level_label) || ' level', '') || coalesce(' in ' || initcap(v_prog), '')
            || coalesce(' in ' || (select string_agg(initcap(c), ' / ') from unnest(v_cities) c), '') || coalesce(' in ' || (select string_agg(s.name, ' / ') from ref.subdivisions s where s.code = any(v_states)), '')
            || case when cardinality(v_itypes) > 0 then ' at a ' || lower(initcap(v_itype_key)) else '' end || coalesce(' at ' || v_prov_label, '')
            || case when v_budget is not null then ' under ' || v_cur_sym || to_char(v_budget, 'FM999,999,999') || ' a year' || coalesce(' (' || v_fee_year || ' fee)', '') else '' end
            || case when v_dur_months is not null then ' lasting ' || case v_dur_op when 'le' then 'at most ' when 'ge' then 'at least ' else '' end || v_dur_months || ' months' else '' end
            || case when v_month is not null then ' with a ' || v_month_name || coalesce(' ' || v_month_year, '') || ' intake' else '' end || '.';
  if jsonb_array_length(v_unresolved) > 0 then v_stmt := 'Choose what you meant by ' || (select string_agg('"' || (u->>'word') || '"', ', ') from jsonb_array_elements(v_unresolved) u) || ' to see exact matches.'; end if;

  return jsonb_build_object('understood', v_und, 'unresolved', v_unresolved, 'exact', v_exact, 'exact_total', v_exact_total,
                            'alternatives', v_alts, 'alternatives_total', v_alt_total, 'alternative_groups', v_groups, 'statement', v_stmt,
                            'sort', v_sort, 'sorts', '["best","level_fee","fee_asc","fee_desc","next_intake"]'::jsonb,
                            'ranking', case when v_hybrid then 'meaning' when v_mtext is not null then 'words' else 'title' end,
                            'removed_kinds', v_scrub->'removed_kinds', 'alternatives_default', security.portal_search_text_v1('alternatives_default', 'collapsed'),
                            'offset', v_offset, 'page_size', v_limit,
                            'near_misses', '[]'::jsonb, 'relaxations', '[]'::jsonb, 'relaxation', null, 'total', v_exact_total, 'version', 'v2');
end $function$;
comment on function catalogue.portal_course_search_v2(jsonb) is 'CF-247 s1483: Portal course search v2 (constraint-first, labelled alternatives, sorts; design mockup v3 §4 and §18.3). Called through public.portal_course_search_v2; v1 is unchanged for rollback (portal.search_function_version).';
revoke all on function catalogue.portal_course_search_v2(jsonb) from public, anon, authenticated;

create or replace function public.portal_course_search_v2(p_args jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $function$
begin
  perform security.portal_rank_v1(1);  -- fixed: Viewer and above
  return catalogue.portal_course_search_v2(coalesce(p_args, '{}'::jsonb));
end $function$;
comment on function public.portal_course_search_v2(jsonb) is 'CF-247 s1483: Portal course search v2 for Viewers and above (D-PUX-5).';
revoke all on function public.portal_course_search_v2(jsonb) from public, anon;
grant execute on function public.portal_course_search_v2(jsonb) to authenticated;

do $p$
declare v jsonb := security.consumer_api_check_v1(); b record;
begin
  select * into b from s1483_before;
  if md5(pg_get_functiondef('catalogue.portal_course_search_v1(jsonb)'::regprocedure)) <> b.v1 or md5(pg_get_functiondef('public.portal_course_search_v1(jsonb)'::regprocedure)) <> b.pv1 then raise exception 'post-check: v1 changed'; end if;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 'post-check: consumer API drift %', v; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job where active) <> b.cron then raise exception 'post-check: locks or cron changed'; end if;
  if security.portal_edit_distance_v1('sydne', 'sydney', 2) <> 1 or security.portal_edit_distance_v1('melborne', 'melbourne', 2) <> 1 or security.portal_edit_distance_v1('abcdef', 'uvwxyz', 2) <> 3 then raise exception 'post-check: edit distance'; end if;
  if security.portal_duration_months_v1(78, 'weeks') <> 18 or security.portal_duration_months_v1(1.5, 'years') <> 18 or security.portal_duration_months_v1(3, 'semesters') <> 18 then raise exception 'post-check: duration months'; end if;
  if pg_catalog.has_function_privilege('anon', 'public.portal_course_search_v2(jsonb)'::regprocedure, 'execute') or not pg_catalog.has_function_privilege('authenticated', 'public.portal_course_search_v2(jsonb)'::regprocedure, 'execute')
     or pg_catalog.has_function_privilege('authenticated', 'catalogue.portal_course_search_v2(jsonb)'::regprocedure, 'execute') then raise exception 'post-check: grants'; end if;
  if (select value #>> '{}' from pipeline.platform_toolset_settings where toolset_key = 'portal' and key = 'search_function_version') <> 'v1' then raise exception 'post-check: the Portal must stay on v1 until acceptance'; end if;
end $p$;
