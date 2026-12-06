-- CF-247 s1764 (COORD-20261207-342, Platform Admin 07 Dec 09:32, P0): fees and intakes of an earlier year are never shown as current.
--   Live at 09:40: 5,332 catalogue.course_fees rows with fee_year 2026 or earlier were status active (all international provider current
--   tuition). 161 of them sit beside an active 2027 fee of the same course, fee type and audience, so two years were "current" at once
--   (Sunshine Coast 43, Canterbury 40, AUT 17, Ara 16, Auckland 12, Lincoln 9, TAFE Queensland 7, others 17). The other 5,171 are the only
--   fee the course holds. 10 intake rows have intake_year 2026; none of these courses has a 2027 intake yet.
--   The reporting year is security.d74_reporting_year_v1(): the current year (Melbourne time) plus d74.intake_reporting_year_ahead, the setting
--   D74 already uses. No year is written here.
--   1. Engine rule. security.course_previous_year_supersede_v1(courses) marks an active fee superseded, and an active intake inactive, when the
--      same course holds an active row of the reporting year (fees: the same fee type and audience). The older row is kept as history and
--      never deleted. The existing supersede guard still requires the active successor. Manual locks and the one-writer fence (mdg) hold as
--      for every write: a locked or fenced row is left as it is and counted. Triggers apply the rule whenever a reporting-year row becomes
--      active (D74, the pipeline or an edit). The migration applies it once to all courses and refreshes their search documents.
--   2. Where no reporting-year row exists, the older row stays and is labelled, never presented as current:
--      - Admin: security.admin_course_fee_summary gives the reporting year and, per fee, year_status ("previous_year" or "current") and
--        year_label ("2026 fee, 2027 not yet published"). The course detail shows that label in place of "Current Provider tuition".
--      - Website v3 and Zoho v3 (open to additions until go-live, Decision 277): every course item's tuition carries year_status, year_label
--        and reporting_year, and every intake of an earlier year carries year_status "previous_year".
--      - Website v2 and Zoho v2 (frozen, G3): unchanged. They already print the year (Website v2 tuition.year and tuition_history[].year;
--        Zoho v2 fee_used.year and provider_current_tuition.options[].fee_year). Adding the "not yet published" flag there needs a new field,
--        which is held for the Platform Admin (HELD:G3, relayed with the exact fields).
--   3. Intakes follow the same rule (part 1) and the same v3 label (part 2).
-- Replaces: security.admin_course_fee_summary (adds reporting_year, year_status and year_label; same fields otherwise) and the two returns
--           of public.website_v3_course_item_r28 (each wrapped once by an exact replacement).
-- Retires: two fee years active at once for one course, fee type and audience; an earlier-year fee shown as the current fee in the Admin and v3.
-- Four new functions and two triggers. No table, column, setting or job. Nothing dropped or deleted. Website v2, Zoho v2 and the api schema
-- untouched (G3).

create function security.d74_reporting_year_v1() returns integer language sql stable set search_path='' as $fn$
  select extract(year from (now() at time zone 'Australia/Melbourne'))::integer
         + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::integer
$fn$;
comment on function security.d74_reporting_year_v1() is
  'CF-247 s1764: the reporting year: the current year (Melbourne time) plus the setting d74.intake_reporting_year_ahead.';
revoke all on function security.d74_reporting_year_v1() from public, anon, authenticated, service_role;

create function security.course_year_status_v1(p_year integer, p_kind text default 'fee') returns jsonb language sql stable set search_path='' as $fn$
  select case when p_year is null then jsonb_build_object('year_status', null, 'year_label', null, 'reporting_year', security.d74_reporting_year_v1())
              when p_year < security.d74_reporting_year_v1() then
                jsonb_build_object('year_status', 'previous_year',
                                   'year_label', p_year || ' ' || coalesce(nullif(btrim(p_kind), ''), 'fee') || ', ' || security.d74_reporting_year_v1() || ' not yet published',
                                   'reporting_year', security.d74_reporting_year_v1())
              else jsonb_build_object('year_status', 'current', 'year_label', null, 'reporting_year', security.d74_reporting_year_v1()) end
$fn$;
comment on function security.course_year_status_v1(integer, text) is
  'CF-247 s1764 (COORD-342): whether a fee or intake year is the reporting year or an earlier one, with the label shown for an earlier one ("<year> fee, <reporting year> not yet published").';
revoke all on function security.course_year_status_v1(integer, text) from public, anon, authenticated, service_role;

create function security.course_previous_year_supersede_v1(p_course_ids uuid[] default null) returns jsonb
language plpgsql security definer set search_path='' as $fn$
declare
  v_year integer := security.d74_reporting_year_v1();
  v_fee_due integer; v_fee_done integer; v_int_due integer; v_int_done integer;
  v_courses uuid[];
begin
  select count(*) into v_fee_due from catalogue.course_fees f
   where f.status = 'active' and f.fee_year < v_year and (p_course_ids is null or f.course_id = any (p_course_ids))
     and exists (select from catalogue.course_fees n where n.course_id = f.course_id and n.fee_type = f.fee_type and n.audience is not distinct from f.audience
                   and n.status = 'active' and n.fee_year = v_year);
  with u as (
    update catalogue.course_fees f set status = 'superseded', updated_at = now(),
           notes = coalesce(f.notes || ' | ', '') || 'superseded by the ' || v_year || ' fee of the same course, type and audience (s1764) ' || to_char(now() at time zone 'Australia/Melbourne', 'YYYY-MM-DD')
     where f.status = 'active' and f.fee_year < v_year and (p_course_ids is null or f.course_id = any (p_course_ids))
       and exists (select from catalogue.course_fees n where n.course_id = f.course_id and n.fee_type = f.fee_type and n.audience is not distinct from f.audience
                     and n.status = 'active' and n.fee_year = v_year)
    returning f.course_id)
  select count(*), array_agg(distinct u.course_id) into v_fee_done, v_courses from u;

  select count(*) into v_int_due from catalogue.course_intakes i
   where i.status = 'active' and i.intake_year < v_year and (p_course_ids is null or i.course_id = any (p_course_ids))
     and exists (select from catalogue.course_intakes n where n.course_id = i.course_id and n.status = 'active' and n.intake_year = v_year);
  with u as (
    update catalogue.course_intakes i set status = 'inactive'
     where i.status = 'active' and i.intake_year < v_year and (p_course_ids is null or i.course_id = any (p_course_ids))
       and exists (select from catalogue.course_intakes n where n.course_id = i.course_id and n.status = 'active' and n.intake_year = v_year)
    returning i.course_id)
  select count(*), coalesce(v_courses, '{}') || coalesce(array_agg(distinct u.course_id), '{}') into v_int_done, v_courses from u;

  if cardinality(v_courses) > 0 then
    perform search.refresh_course_enrichment_scoped_v1(array(select distinct x from unnest(v_courses) x), true);
  end if;
  return jsonb_build_object('reporting_year', v_year, 'fees_superseded', v_fee_done, 'fees_held', v_fee_due - v_fee_done,
                            'intakes_inactive', v_int_done, 'intakes_held', v_int_due - v_int_done, 'courses', coalesce(cardinality(v_courses), 0));
end $fn$;
comment on function security.course_previous_year_supersede_v1(uuid[]) is
  'CF-247 s1764 (COORD-342): an active fee of an earlier year is superseded, and an active intake of an earlier year made inactive, when the course holds an active row of the reporting year (fees: same type and audience). Kept as history; locks and the write fence hold (counted as held).';
revoke all on function security.course_previous_year_supersede_v1(uuid[]) from public, anon, authenticated, service_role;

create function security.course_previous_year_supersede_tg_v1() returns trigger language plpgsql security definer set search_path='' as $fn$
begin
  perform security.course_previous_year_supersede_v1(array[new.course_id]);
  return null;
end $fn$;
comment on function security.course_previous_year_supersede_tg_v1() is
  'CF-247 s1764: when a reporting-year fee or intake becomes active, the course''s earlier-year rows of the same kind stop being current.';
revoke all on function security.course_previous_year_supersede_tg_v1() from public, anon, authenticated, service_role;

create trigger course_fee_previous_year_supersede after insert or update of status, fee_year on catalogue.course_fees
  for each row when (new.status = 'active' and new.fee_year is not null) execute function security.course_previous_year_supersede_tg_v1();
create trigger course_intake_previous_year_supersede after insert or update of status, intake_year on catalogue.course_intakes
  for each row when (new.status = 'active' and new.intake_year is not null) execute function security.course_previous_year_supersede_tg_v1();

-- Admin: the reporting year and, per fee, its year status and label.
do $admin$
declare
  d text := pg_get_functiondef('security.admin_course_fee_summary(uuid)'::regprocedure);
  o1 text := $o$  return jsonb_build_object(
    'fee_used',security.course_fee_used_v1(p_course_id),$o$;
  n1 text := $n$  return jsonb_build_object(
    'reporting_year',security.d74_reporting_year_v1(),  -- s1764 (COORD-342)
    'fee_used',security.course_fee_used_v1(p_course_id),$n$;
  o2 text := $o$        'fee_year',cf.fee_year,
        'audience',cf.audience,$o$;
  n2 text := $n$        'fee_year',cf.fee_year,
        'year_status',security.course_year_status_v1(cf.fee_year)->>'year_status',  -- s1764 (COORD-342)
        'year_label',security.course_year_status_v1(cf.fee_year)->>'year_label',
        'audience',cf.audience,$n$;
begin
  if (length(d) - length(replace(d, o1, ''))) / length(o1) <> 1 then raise exception 's1764: the admin fee summary head is not the expected one'; end if;
  if (length(d) - length(replace(d, o2, ''))) / length(o2) <> 2 then raise exception 's1764: the admin fee rows are not the expected ones'; end if;
  execute replace(replace(d, o1, n1), o2, n2);
end $admin$;

-- Website v3 and Zoho v3 course items: the tuition's year status and label; intakes of an earlier year marked.
create function security.course_v3_year_status_v1(p_item jsonb) returns jsonb language plpgsql stable set search_path='' as $fn$
begin
  if p_item is null or jsonb_typeof(p_item) <> 'object' then return p_item; end if;
  if jsonb_typeof(p_item->'tuition') = 'object' then
    p_item := jsonb_set(p_item, '{tuition}', (p_item->'tuition')
      || security.course_year_status_v1(case when jsonb_typeof(p_item->'tuition'->'year') = 'number' then (p_item->'tuition'->>'year')::integer end, 'fee'));
  end if;
  if jsonb_typeof(p_item->'intakes') = 'array' then
    p_item := jsonb_set(p_item, '{intakes}', (select coalesce(jsonb_agg(case when jsonb_typeof(e) = 'object' and jsonb_typeof(e->'year') = 'number'
                  then e || jsonb_build_object('year_status', security.course_year_status_v1((e->>'year')::integer, 'intake')->>'year_status') else e end order by o), '[]'::jsonb)
             from jsonb_array_elements(p_item->'intakes') with ordinality t(e, o)));
  end if;
  return p_item;
end $fn$;
comment on function security.course_v3_year_status_v1(jsonb) is
  'CF-247 s1764 (COORD-342): Website v3 and Zoho v3 course items: tuition.year_status, year_label and reporting_year; intakes[].year_status. v2 untouched (G3).';
revoke all on function security.course_v3_year_status_v1(jsonb) from public, anon, authenticated, service_role;

do $v3$
declare
  d text := pg_get_functiondef('public.website_v3_course_item_r28(jsonb)'::regprocedure);
  o1 text := $o$return security.course_v3_fields_v1(p_item, v_course); end if;$o$;
  n1 text := $n$return security.course_v3_year_status_v1(security.course_v3_fields_v1(p_item, v_course)); end if;  -- s1764$n$;
  o2 text := $o$return security.course_v3_fields_v1(jsonb_set(p_item, '{intakes}', v_out), v_course);$o$;
  n2 text := $n$return security.course_v3_year_status_v1(security.course_v3_fields_v1(jsonb_set(p_item, '{intakes}', v_out), v_course));  -- s1764$n$;
begin
  if (length(d) - length(replace(d, o1, ''))) / length(o1) <> 1 then raise exception 's1764: the v3 item early return is not the expected one'; end if;
  if (length(d) - length(replace(d, o2, ''))) / length(o2) <> 1 then raise exception 's1764: the v3 item return is not the expected one'; end if;
  execute replace(replace(d, o1, n1), o2, n2);
end $v3$;

-- Apply the rule once to every course.
do $apply$
declare r jsonb;
begin
  r := security.course_previous_year_supersede_v1(null);
  raise notice 's1764 applied: %', r;
end $apply$;
