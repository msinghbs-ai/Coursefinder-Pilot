-- CF-247 s2323 Fees-ShowYearInForce (COORD-S1 releases 520 section 2 and 522 section 2; UPDATE-CYCLE-V743.md section 4 and piece 1; the Platform Admin's word, 30 Dec 2026 19:35 AEDT).
-- A course that held this year's and next year's fee showed only next year's, marked "current": a student starting in July would have seen the next year's price. From here the v3 feeds show
-- the fee of the year in force, with the next year's fee beside it.
--   * security.course_year_in_force_v1(course): the year of the course's own next start that is still offered (dated and not past, or undated for the year now open or later). A course with no such
--     start takes the year of today plus the setting fees.year_in_force_lead_days. No year is written here, and the reporting year is not used: it turns at midnight on 1 January, a student's year does not.
--   * security.course_v3_fee_in_force_v1(item, course): tuition is the newest fee not later than the year in force, worked out by the same function v2 uses; new keys tuition.year_in_force and
--     tuition.next_year (the nearest later fee, or null). year_status is judged against the year in force and has one new word, next_year, for a course that holds a later fee only.
--     A first-year fee says basis "first_year" (it said "unspecified"); its amount stays and annual_amount stays empty: it is never turned into an annual fee (Platform Admin, 16 Dec 2026).
--   * Every v3 course answer takes it: course, search, sync, Zoho course, courses, search, sync and the export file. The website search filters and sorts on the fee it shows.
--   * security.course_previous_year_supersede_v1 (s1764) takes an earlier year's fee or start off only once the course's own year in force has reached the reporting year. Before, from 1 January the
--     first next-year fee or start written for a course would have taken this year's off.
--   * security.gate_fee_year_tg: once next year's fee was held, a corrected fee for this year was refused as "older than the year already held". A year still in force is no longer older.
--   * The setting d74.intake_reporting_year_ahead may now be 0 (COORD-S1 release 523 section 2 (a)): its lowest value was 1, so nobody could keep the target year at this year's from 1 January. Only the range
--     changes; its value stays 1 until the Platform Admin changes it on Settings just after midnight on 1 January.
-- The frozen v2 surface is untouched (G3); Zoho v3's search still chooses its rows with v2's filters. No fee, start, job, screen, access or setting value changes. Nothing dropped or deleted. Spend: none.
-- Replaces: in place, public.website_v3_course_item_r28, public.website_v3_course_search_core, public.zoho_v3_sync, public.zoho_v3_export_page, security.course_previous_year_supersede_v1, security.gate_fee_year_tg
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2323-fees-show-year-in-force-contract.spec.mjs; rolled-back database test supabase/tests/s2323_fees_show_year_in_force.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

do $pre$
declare x record;
begin
  for x in select * from (values ('public.website_v3_course_item_r28(jsonb)', 'ad07a1b2f345956d193318b22edbbdb1'), ('public.website_v3_course_search_core(jsonb,integer,integer,text)', '43ce9055b409be2699f8e6b18db06708'),
      ('public.zoho_v3_sync(text,boolean,text[],integer)', '503ac57a350b7b7ed65416cb75310f11'), ('public.zoho_v3_export_page(text,integer)', '59c0e0fbcb19a7ff089cb36f97f34c08'),
      ('security.course_previous_year_supersede_v1(uuid[])', '4b51fd2c429b4a9ac3886c692e7bea68'), ('security.gate_fee_year_tg()', 'bbfbb227fe2f390c6705435c04849bae')) v(fn, md) loop
    if (select md5(p.prosrc) from pg_catalog.pg_proc p where p.oid = x.fn::regprocedure) is distinct from x.md then raise exception 's2323 pre-flight: % is not the definition this change edits', x.fn; end if;
  end loop;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, updated_at)
values ('pipeline', 'fees.year_in_force_lead_days', 'Fees: days ahead for the year in force',
  'The website and Zoho show the fee for the year a student would start. That year comes from the course''s own next start. For a course with no start on file it is the year of today plus this many days (120: from early September the next year''s fee is the one shown).',
  'number', '120'::jsonb, 0, 365, 'days', 3342, 'CF-247 s2323 Fees-ShowYearInForce (COORD-S1 release 522)', 'Fees', 'security.course_year_in_force_v1 (Website v3, Zoho v3, when an earlier year''s fee or start is taken off, and the fee year gate)', now())
on conflict (toolset_key, key) do nothing;

do $range$
declare n integer;
begin
  update pipeline.platform_toolset_settings set min_value = 0 where toolset_key = 'pipeline' and key = 'd74.intake_reporting_year_ahead' and kind = 'number' and min_value = 1;
  get diagnostics n = row_count;
  if n <> 1 then raise exception 's2323: the range of d74.intake_reporting_year_ahead is not the one this change widens'; end if;
end $range$;

create function security.course_year_in_force_v1(p_course uuid) returns integer
 language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2323: the year a student would start this course: its next start still offered, else the year of today plus the lead days
  with t as (select (now() at time zone 'Australia/Melbourne')::date as d),
       o as (select t.d, extract(year from t.d + security.pipeline_num_v1('fees.year_in_force_lead_days', 120)::integer)::integer as y from t)
  select coalesce((select min(case when i.start_date is null then i.intake_year else coalesce(i.intake_year, extract(year from i.start_date)::integer) end)
                     from catalogue.course_intakes i, o
                    where i.course_id = p_course and i.status = 'active' and (i.start_date >= o.d or (i.start_date is null and i.intake_year >= o.y))), (select o.y from o))
$function$;
comment on function security.course_year_in_force_v1(uuid) is 'CF-247 s2323: the year a student would start the course: the year of its next start still offered, else the year of today plus fees.year_in_force_lead_days';

create function security.course_v3_fee_in_force_v1(p_item jsonb, p_course uuid) returns jsonb
 language plpgsql stable security definer set search_path to ''
as $function$
declare t jsonb := p_item->'tuition'; v_course uuid := p_course; v_yif integer; v_year integer; d search.course_documents; o search.course_documents; v_in jsonb; v_later jsonb; v_next jsonb; v_keys text[];
begin
  if jsonb_typeof(t) is distinct from 'object' then return p_item; end if;
  if v_course is null then
    select x.course_id into v_course from search.course_documents x where lower(x.course_stable_key) = lower(p_item->>'course_id') and x.course_stable_key is not null limit 1;
  end if;
  v_yif := security.course_year_in_force_v1(v_course);
  v_year := case when jsonb_typeof(t->'year') = 'number' then (t->>'year')::integer end;  -- v2 gives the newest fee, so a later fee is held only where this is later
  if v_year > v_yif then
    select * into d from search.course_documents x where x.course_id = v_course;
    select jsonb_agg(e.x) filter (where e.y is null or e.y <= v_yif), jsonb_agg(e.x) filter (where e.y > v_yif and e.y = e.nearest) into v_in, v_later
      from (select q.x, q.y, min(q.y) filter (where q.y > v_yif) over () as nearest
              from (select z.x, nullif(z.x->>'fee_year', '')::integer as y from jsonb_array_elements(coalesce(d.provider_tuition_options, '[]'::jsonb)) z(x)
                     where api.website_v2_latest_fee(jsonb_build_array(z.x)) is not null) q) e;
    -- each fee is worked out by the function v2 uses, on the options of its own year only
    if v_later is not null then o := d; o.provider_tuition_options := v_later; v_next := api.website_v2_tuition(o); end if;
    if v_in is not null then o := d; o.provider_tuition_options := v_in; t := t || api.website_v2_tuition(o); elsif v_next is not null then t := t || v_next; end if;
    v_year := case when jsonb_typeof(t->'year') = 'number' then (t->>'year')::integer end;
  end if;
  if security.fee_basis_family_v1(t->>'basis_label') = 'first_year' then t := t || jsonb_build_object('basis', 'first_year'); end if;
  if security.fee_basis_family_v1(v_next->>'basis_label') = 'first_year' then v_next := v_next || jsonb_build_object('basis', 'first_year'); end if;
  return jsonb_set(p_item, '{tuition}', t || jsonb_build_object('year_in_force', v_yif,
    'year_status', case when v_year < v_yif then 'previous_year' when v_year = v_yif then 'current' when v_year > v_yif then 'next_year' end,
    'year_label', case when v_year < v_yif then v_year || ' fee, ' || v_yif || ' not yet published' when v_year > v_yif then v_year || ' fee, no ' || v_yif || ' fee held' end,
    'next_year', case when v_next is not null then (select jsonb_object_agg(k.key, k.value) from jsonb_each(v_next) k
                       where k.key in ('year', 'amount', 'currency', 'basis', 'basis_label', 'annual_amount', 'annual_is_derived', 'source')) end));
end $function$;
comment on function security.course_v3_fee_in_force_v1(jsonb, uuid) is 'CF-247 s2323: a v3 course item whose tuition is the fee of the year in force, with next_year beside it and year_status judged against that year; v2 untouched (G3)';
revoke all on function security.course_year_in_force_v1(uuid), security.course_v3_fee_in_force_v1(jsonb, uuid) from public, anon, authenticated, service_role;

create or replace function public.zoho_v3_sync(p_cursor text, p_full boolean, p_entities text[], p_page_size integer) returns jsonb
 language plpgsql security definer set search_path to ''
as $function$
declare v jsonb := public.zoho_v2_sync(p_cursor, p_full, p_entities, p_page_size);
begin
  -- CF-247 s2323: v2's page as it is, with the fee of the year in force on each course
  if jsonb_typeof(v->'items') = 'array' then
    v := jsonb_set(v, '{items}', (select coalesce(jsonb_agg(case when x->>'entity' = 'course' and jsonb_typeof(x->'item') = 'object' then jsonb_set(x, '{item}', security.course_v3_fee_in_force_v1(x->'item',
                                            (select z.ref_id from pipeline.zoho_sync_items z where z.entity = 'course' and z.item_key = x->>'id' limit 1))) else x end order by n), '[]'::jsonb)
                                    from jsonb_array_elements(v->'items') with ordinality q(x, n)));
  end if;
  return v;
end $function$;
comment on function public.zoho_v3_sync(text, boolean, text[], integer) is 'Zoho API v3: public.zoho_v2_sync with the fee of the year in force (tuition.year_in_force, tuition.next_year) on course items (s2323)';

do $edit$
declare x record; d text;
begin
  for x in select * from (values
    ('public.website_v3_course_item_r28(jsonb)', 1, $a$return security.course_v3_year_status_v1(security.course_v3_fields_v1(p_item, v_course)); end if;$a$,
      $b$return security.course_v3_fee_in_force_v1(security.course_v3_year_status_v1(security.course_v3_fields_v1(p_item, v_course)), v_course); end if;$b$),
    ('public.website_v3_course_item_r28(jsonb)', 1, $a$return security.course_v3_year_status_v1(security.course_v3_fields_v1(jsonb_set(p_item, '{intakes}', v_out), v_course));$a$,
      $b$return security.course_v3_fee_in_force_v1(security.course_v3_year_status_v1(security.course_v3_fields_v1(jsonb_set(p_item, '{intakes}', v_out), v_course)), v_course);  -- s2323$b$),
    ('public.website_v3_course_search_core(jsonb,integer,integer,text)', 1, $a$order by nullif(o->>'fee_year','')::int desc nulls last limit 1) pt on v_need_fee$a$,
      $b$order by case when jsonb_array_length(d.provider_tuition_options) > 1 and nullif(o->>'fee_year','')::int > security.course_year_in_force_v1(d.course_id) then nullif(o->>'fee_year','')::int end nulls first,
                                nullif(o->>'fee_year','')::int desc nulls last limit 1) pt on v_need_fee  -- s2323: the fee the item shows (a later year only where nothing else is held)$b$),
    ('public.zoho_v3_export_page(text,integer)', 1, $a$from (select z.item i, z.item_key k from pipeline.zoho_sync_items z where z.entity = 'course' and z.removed_at is null and z.item is not null
           order by z.item->'provider'->>'name', z.item->>'title', z.item_key limit v_lim offset v_off) x$a$,
      $b$from (select security.course_v3_fee_in_force_v1(y.i, y.c) i, y.k from (select z.item i, z.item_key k, z.ref_id c from pipeline.zoho_sync_items z where z.entity = 'course' and z.removed_at is null and z.item is not null
           order by z.item->'provider'->>'name', z.item->>'title', z.item_key limit v_lim offset v_off) y offset 0) x  -- s2323: the fee of the year in force, worked out once a row (offset 0 keeps the step out of every column)$b$),
    ('security.course_previous_year_supersede_v1(uuid[])', 2, $a$where f.status = 'active' and f.fee_year < v_year and$a$,
      $b$where f.status = 'active' and f.fee_year < v_year and security.course_year_in_force_v1(f.course_id) >= v_year and$b$),
    ('security.course_previous_year_supersede_v1(uuid[])', 2, $a$where i.status = 'active' and i.intake_year < v_year and$a$,
      $b$where i.status = 'active' and i.intake_year < v_year and security.course_year_in_force_v1(i.course_id) >= v_year and$b$),
    ('security.course_previous_year_supersede_v1(uuid[])', 1, $a$  v_year integer := security.d74_reporting_year_v1();$a$,
      $b$  v_year integer := security.d74_reporting_year_v1();  -- s2323: a year still in force for the course (a start not past) is never taken off$b$),
    ('security.gate_fee_year_tg()', 1, $a$when v_held is not null and new.fee_year < v_held then$a$, $b$when v_held is not null and new.fee_year < v_held and new.fee_year < security.course_year_in_force_v1(new.course_id) then  /* s2323 */$b$)) v(fn, n, a, b) loop
    d := pg_get_functiondef(x.fn::regprocedure);
    if (length(d) - length(replace(d, x.a, ''))) <> x.n * length(x.a) then raise exception 's2323: a statement to change in % is not found % time(s): %', x.fn, x.n, left(x.a, 80); end if;
    execute replace(d, x.a, x.b);
  end loop;
end $edit$;

do $post$
declare x record;
begin
  for x in select p.oid::regprocedure::text fn, p.prosecdef, p.proconfig, pg_catalog.has_function_privilege('service_role', p.oid, 'execute') svc, pg_catalog.has_function_privilege('anon', p.oid, 'execute') anon,
                  pg_catalog.has_function_privilege('authenticated', p.oid, 'execute') usr, n.nspname from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace
            where p.oid in ('public.website_v3_course_item_r28(jsonb)'::regprocedure, 'public.website_v3_course_search_core(jsonb,integer,integer,text)'::regprocedure, 'public.zoho_v3_sync(text,boolean,text[],integer)'::regprocedure,
                            'public.zoho_v3_export_page(text,integer)'::regprocedure, 'security.course_previous_year_supersede_v1(uuid[])'::regprocedure, 'security.course_year_in_force_v1(uuid)'::regprocedure,
                            'security.course_v3_fee_in_force_v1(jsonb,uuid)'::regprocedure) loop
    if not x.prosecdef or x.proconfig is null or x.anon or x.usr or x.svc is distinct from (x.nspname = 'public') then raise exception 's2323 read-back: the access of % is not as before', x.fn; end if;
  end loop;
end $post$;
