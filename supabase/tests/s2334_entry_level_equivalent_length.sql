-- Guards: CF-247 s2334 EntryResolve-LevelEquivalentLength (COORD-S1 release 554, section 4). Run after its own migration, then rolled back.
-- No university, course, level or country is written here: the courses are picked at run time, among those that take the rows of an equivalent level today.
--   (A) as shipped (0) the answers are those of the definition before, for short, long and unmeasured courses;
--   (B) with a length between the two: a short course no longer answers with the other level's row, in the resolver, Website v3 and Zoho v3; it answers with its own words or says that nothing is published;
--       a long course and a course without a length answer as before;
--   (C) Website v2 answers as before for every one of them.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $before$
begin
  -- the definition before, under another name for (A)
  execute replace(replace(pg_get_functiondef('security.entry_resolve_v3(uuid,text)'::regprocedure), 'security.entry_resolve_v3(', 'security.s2334_before_v3('), ' and security.entry_level_equivalent_applies_v1(c.id)', '');
end $before$;

do $t$
declare v_t0 timestamptz := clock_timestamp(); v_cc text; v_short uuid[]; v_long uuid[]; v_none uuid[]; v_x uuid; v_key text; v_n int; v_say text; v_was jsonb; v_v2 text; v_own int := 0; v_pub int := 0; j jsonb; w jsonb; z jsonb;
begin
  -- the country with the most published minimums by level, and courses that take the rows of an equivalent level
  select m.country_code into v_cc from catalogue.provider_entry_matrix m where m.status = 'active' and m.course_id is null and m.matrix_kind = 'provider_minimum' group by 1 order by count(distinct m.provider_id) desc, 1 limit 1;
  with q as materialized (select split_part(p, '=', 1) a, split_part(p, '=', 2) b from jsonb_array_elements_text(security.toolset_setting('pipeline', 'entry.level_equivalents')) p),
  c as materialized (select c.id, c.provider_id, b.id lb, c.study_level_id la, security.portal_duration_months_v1(c.duration_value, c.duration_unit) mo from q join ref.study_levels a on a.short_code = q.a join ref.study_levels b on b.short_code = q.b
                       join catalogue.courses c on c.study_level_id = a.id and c.lifecycle_status = 'active'),
  t as (select c.id, c.mo, row_number() over (partition by case when c.mo is null then 0 when c.mo < 18 then 1 when c.mo >= 30 then 2 end, c.provider_id order by c.id) k, c.provider_id from c
         where exists (select 1 from catalogue.provider_entry_matrix m where m.provider_id = c.provider_id and m.status = 'active' and m.country_code = v_cc and m.course_id is null and m.matrix_kind = 'provider_minimum' and m.study_level_id = c.lb and coalesce(m.audience, 'international') in ('international', 'all'))
           and not exists (select 1 from catalogue.provider_entry_matrix m where m.provider_id = c.provider_id and m.status = 'active' and m.country_code = v_cc and (m.study_level_id = c.la or m.course_id = c.id)))
  select array(select t.id from t where t.mo < 18 order by t.k, t.provider_id limit 20), array(select t.id from t where t.mo >= 30 order by t.k, t.provider_id limit 20), array(select t.id from t where t.mo is null order by t.k, t.provider_id limit 5) into v_short, v_long, v_none;
  if cardinality(v_short) < 2 or cardinality(v_long) < 2 then raise exception 's2334 setup: % short and % long courses', cardinality(v_short), cardinality(v_long); end if;

  -- (A)
  select count(*) into v_n from unnest(v_short || v_long || v_none) i(id) where security.entry_resolve_v3(i.id, v_cc) is distinct from security.s2334_before_v3(i.id, v_cc);
  if v_n <> 0 then raise exception '(A) % answers differ as shipped', v_n; end if;
  v_short := array(select i.id from unnest(v_short) with ordinality i(id, o) where security.entry_resolve_v3(i.id, v_cc) ->> 'rule' = 'provider_minimum' order by i.o);
  v_long := array(select i.id from unnest(v_long) with ordinality i(id, o) where security.entry_resolve_v3(i.id, v_cc) ->> 'rule' = 'provider_minimum' order by i.o);
  if cardinality(v_short) < 2 or cardinality(v_long) < 1 then raise exception 's2334 setup: % short and % long courses answer with the other level''s row', cardinality(v_short), cardinality(v_long); end if;
  select md5(string_agg((public.website_v2_course(c.stable_key, v_cc) #> '{item,entry}')::text, '|' order by c.id)) into v_v2 from catalogue.courses c where c.id = any (v_short[1:4] || v_long[1:2]);

  -- (B)
  update pipeline.platform_toolset_settings s set value = '24'::jsonb where s.toolset_key = 'pipeline' and s.key = 'entry.level_equivalent_min_months';
  if exists (select 1 from unnest(v_long || v_none) i(id) where security.entry_resolve_v3(i.id, v_cc) is distinct from security.s2334_before_v3(i.id, v_cc)) then raise exception '(B) a long course or one without a length changed'; end if;
  foreach v_x in array v_short loop
    j := security.entry_resolve_v3(v_x, v_cc); v_was := security.s2334_before_v3(v_x, v_cc);
    if j ->> 'rule' = 'course_override' then
      v_own := v_own + 1;
      if j -> 'rows' is distinct from (select jsonb_agg(r.value - 'context' order by r.ordinality) from jsonb_array_elements(v_was -> 'rows') with ordinality r where r.value ->> 'context' = 'true') then raise exception '(B) not the course''s own rows: %', left(j::text, 900); end if;
    elsif j ->> 'rule' = 'contact_provider' and j -> 'rows' = '[]'::jsonb and coalesce((v_was ->> 'course_rows')::int, 0) = 0 then v_pub := v_pub + 1;
    else raise exception '(B) a short course: % after %', left(j::text, 700), left(v_was::text, 700); end if;
  end loop;
  foreach v_x in array v_short[1:4] loop
    select c.stable_key into v_key from catalogue.courses c where c.id = v_x;
    j := security.entry_resolve_v3(v_x, v_cc); w := public.website_v3_course(v_key, v_cc) #> '{item,entry,resolution}'; z := public.zoho_v3_course(v_key, v_cc) #> '{item,entry,resolution}';
    if w ->> 'rule' is distinct from j ->> 'rule' or z is distinct from w or exists (select 1 from jsonb_array_elements(coalesce(w -> 'rows', '[]'::jsonb)) r where r.value ? 'qualification') then raise exception '(B) a feed: % and %', left(w::text, 700), left(z::text, 700); end if;
  end loop;

  -- (C)
  if v_v2 is distinct from (select md5(string_agg((public.website_v2_course(c.stable_key, v_cc) #> '{item,entry}')::text, '|' order by c.id)) from catalogue.courses c where c.id = any (v_short[1:4] || v_long[1:2])) then raise exception '(C) Website v2 changed'; end if;
  v_say := format('%s short courses of one country lose the other level''s row: %s answer with their own words, %s say that nothing is published; %s long ones and %s without a length as before; two v3 feeds follow, v2 as before', cardinality(v_short), v_own, v_pub, cardinality(v_long), cardinality(v_none));
  raise exception 'CF-DBTEST-PASSED s2334: %; % s', v_say, round(extract(epoch from clock_timestamp() - v_t0));
end $t$;
