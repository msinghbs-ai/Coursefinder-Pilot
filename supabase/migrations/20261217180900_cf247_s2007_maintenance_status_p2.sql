-- CF-247 s2007 Engine-ReaderGateMaintenance, part 2 (Platform Admin approval by name, admin PR 3498; PC-V743-AU53-04 holds on s2002).
-- 1. Server-side role boundary (PC hold): s2002's two public read routes and both setters run as SECURITY DEFINER, where current_user is always the
--    owner, so their "current_user <> 'postgres'" escape let any signed-in caller of the public read routes through. The check now uses the caller's
--    role (auth.role() = 'service_role'), the login session (session_user, for the platform's own maintenance sessions) and the caller's rank
--    (security.current_role_rank(), Pipeline Operator or above for reads, Platform Admin for the setters). The setters stay revoked from public,
--    anon and authenticated.
-- 2. Aggregate in one pass (PC hold: one whole AU53 summary timed out at 01:19): the classification joins the class table three times (no per-row
--    function call), the rows are grouped once per provider x field x category, module pointers and rule counts are read in one grouped pass each.
-- 3. Field lineage: academic_entry resolves to module entry (rule fields aer, entry and all), deadline and intakes to intakes, provider_tuition to fees;
--    rule layers count global, country (the provider's own country) and provider rows, including those set for all fields.
-- 4. fees.schedule_other_audience_patterns (PC hold on s2005): per university, wording in a schedule table's own heading that names another audience
--    (for example a domestic audience). Such a heading never takes the document-title audience; it is held (fee-schedule-etl v0.9.21).
-- No job, schedule, spend or catalogue value. G3 untouched.
-- Replaces: security.reader_gate_maintenance_status_v1 (d4b4ac19a4b2945826e6b5cea1ef3ce4); public.admin_reader_gate_maintenance_v1 (208422bb2665ba10647856c8de316ddc);
--   public.admin_reader_gate_maintenance_members_v1 (82ede375b38c04c221b632b30b96d584); the caller check of security.maintenance_cohort_set_v1 and
--   security.fee_first_year_correct_v1 (guarded edits)
-- Retires: nothing
insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('fees', 'schedule_other_audience_patterns', 'Fee schedule: wording naming another audience',
   'Per university: wording in a fee schedule table''s own heading that names an audience other than international students. Such a table never takes the document''s audience; it is held.',
   'regex_list', null, 1, 'patterns', 'fee-schedule-etl retainedScheduleYearContext (s2007)', true, 44, 'CF-247 s2007')
on conflict (field, rule_key) do nothing;

do $g$
begin
  if md5(pg_get_functiondef('security.reader_gate_maintenance_status_v1(text,uuid,text,integer)'::regprocedure)) <> 'd4b4ac19a4b2945826e6b5cea1ef3ce4' then
    raise exception 's2007: reader_gate_maintenance_status_v1 is not the s2002 body'; end if;
  if md5(pg_get_functiondef('public.admin_reader_gate_maintenance_v1(text,uuid,text,integer)'::regprocedure)) <> '208422bb2665ba10647856c8de316ddc' then
    raise exception 's2007: admin_reader_gate_maintenance_v1 is not the s2002 body'; end if;
  if md5(pg_get_functiondef('public.admin_reader_gate_maintenance_members_v1(text)'::regprocedure)) <> '82ede375b38c04c221b632b30b96d584' then
    raise exception 's2007: admin_reader_gate_maintenance_members_v1 is not the s2002 body'; end if;
end $g$;

create or replace function security.maintenance_caller_ok_v1(p_min_rank integer)
returns boolean language sql stable security definer set search_path = '' as $f$
  -- CF-247 s2007: the caller, not the function owner: the service role, the platform's own login session, or a signed-in user of at least this rank
  select coalesce(auth.role(), '') = 'service_role' or session_user in ('postgres', 'supabase_admin')
      or coalesce(security.current_role_rank(), 0) >= p_min_rank
$f$;
revoke all on function security.maintenance_caller_ok_v1(integer) from public, anon, authenticated;

create or replace function security.maintenance_field_lineage_v1(p_field text)
returns table (module text, rule_fields text[])
language sql immutable security definer set search_path = '' as $f$
  -- CF-247 s2007: the configuration module and rule fields a course-level field reads (engine field names only)
  select case p_field when 'provider_tuition' then 'fees' when 'english' then 'english' when 'intakes' then 'intakes' when 'deadline' then 'intakes'
                      when 'academic_entry' then 'entry' end,
         case p_field when 'provider_tuition' then array['fees', 'all'] when 'english' then array['english', 'all']
                      when 'intakes' then array['intakes', 'all'] when 'deadline' then array['intakes', 'all']
                      when 'academic_entry' then array['aer', 'entry', 'all'] else array[p_field, 'all'] end
$f$;
revoke all on function security.maintenance_field_lineage_v1(text) from public, anon, authenticated;

create or replace function security.reader_gate_maintenance_status_v1(p_cohort text, p_provider uuid default null, p_field text default null, p_year integer default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $f$
-- CF-247 s2002 / s2007 (v7.4.3 MAINT-01): per member provider x course-level field x year, the open keys by first-failed-stage category, the active
-- module version and the effective rule layers. One pass over the indexed gap rows of the scope; no per-row function call.
declare v_year int := coalesce(p_year, extract(year from (now() at time zone 'Australia/Melbourne'))::int
                                       + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int);
        v_members jsonb; v_rows jsonb;
begin
  select coalesce(jsonb_agg(to_jsonb(r) order by r.code), '[]'::jsonb) into v_members
    from security.maintenance_cohort_resolve_v1(p_cohort) r where p_provider is null or r.provider_id = p_provider;
  with prov as materialized (
    select r.provider_id, r.code, r.provider_name, (select c.iso_alpha2 from catalogue.providers p join ref.countries c on c.id = p.country_id where p.id = r.provider_id) country
      from security.maintenance_cohort_resolve_v1(p_cohort) r
     where r.match_state = 'matched' and (p_provider is null or r.provider_id = p_provider)
  ), fld as materialized (
    select f.field, l.module, l.rule_fields from pipeline.field_register f cross join lateral security.maintenance_field_lineage_v1(f.field) l
     where f.active and f.level = 'course' and (p_field is null or f.field = p_field)
  ), g as materialized (
    select s.provider_id, s.attribute, s.resolved_at, s.checked_at,
           coalesce(c1.category, c2.category, c3.category, 'unclassified') category,
           coalesce(c1.owner, c2.owner, c3.owner, 'S1-Build (classify)') owner,
           coalesce(c1.draftable, c2.draftable, c3.draftable, false) draftable
      from pipeline.gap_controller_state s
      join prov on prov.provider_id = s.provider_id
      join fld on fld.field = s.attribute
      left join pipeline.maintenance_failure_classes c1 on c1.match_kind = 'd74_reason' and c1.match_value = substring(s.reason from '^D74: ([A-Z_]+)')
      left join pipeline.maintenance_failure_classes c2 on c2.match_kind = 'outcome_class' and c2.match_value = s.outcome_class
      left join pipeline.maintenance_failure_classes c3 on c3.match_kind = 'action' and c3.match_value = s.action
     where s.reporting_year = v_year
  ), cat as (
    select provider_id, attribute, category, max(owner) owner, count(*) filter (where resolved_at is null) n_open from g group by 1, 2, 3
  ), cats as (
    select provider_id, attribute, jsonb_object_agg(category, jsonb_build_object('open', n_open, 'owner', owner)) filter (where n_open > 0) open_by_category
      from cat group by 1, 2
  ), agg as (
    select provider_id, attribute, count(*) keys, count(*) filter (where resolved_at is not null) resolved,
           count(*) filter (where resolved_at is null and draftable) draftable_open, max(checked_at) last_checked
      from g group by 1, 2
  ), ptr as materialized (
    select st.provider_id, st.module, st.active_version from pipeline.mapping_module_state st where st.provider_id in (select provider_id from prov)
  ), rp as materialized (
    select rr.provider_id, rr.field, count(*) n from pipeline.reader_rules rr
     where rr.state = 'active' and rr.scope = 'provider' and rr.provider_id in (select provider_id from prov) group by 1, 2
  ), rg as materialized (
    select rr.field, count(*) n from pipeline.reader_rules rr where rr.state = 'active' and rr.scope = 'global' group by 1
  ), rc as materialized (
    select rr.country_code, rr.field, count(*) n from pipeline.reader_rules_country rr where rr.state = 'active' group by 1, 2
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'code', prov.code, 'provider_id', prov.provider_id, 'provider', prov.provider_name, 'field', fld.field, 'year', v_year,
           'keys', coalesce(a.keys, 0), 'resolved', coalesce(a.resolved, 0), 'open_by_category', coalesce(c.open_by_category, '{}'::jsonb),
           'draftable_open', coalesce(a.draftable_open, 0), 'last_checked', a.last_checked,
           'state', case when a.keys is null then 'no_record' when a.keys = a.resolved then 'complete'
                         when a.draftable_open > 0 then 'configuration_gap' else 'blocked_elsewhere' end,
           'module', fld.module, 'module_active_version', (select ptr.active_version from ptr where ptr.provider_id = prov.provider_id and ptr.module = fld.module),
           'rules', jsonb_build_object(
             'provider', coalesce((select sum(rp.n) from rp where rp.provider_id = prov.provider_id and rp.field = any (fld.rule_fields)), 0),
             'country', coalesce((select sum(rc.n) from rc where rc.country_code = prov.country and rc.field = any (fld.rule_fields)), 0),
             'global', coalesce((select sum(rg.n) from rg where rg.field = any (fld.rule_fields)), 0)))
         order by prov.code, fld.field), '[]'::jsonb)
    into v_rows
    from prov cross join fld
    left join agg a on a.provider_id = prov.provider_id and a.attribute = fld.field
    left join cats c on c.provider_id = prov.provider_id and c.attribute = fld.field;
  return jsonb_build_object('cohort', p_cohort, 'year', v_year, 'members', v_members,
    'cohorts', coalesce((select jsonb_agg(jsonb_build_object('cohort', c.cohort, 'members', c.n) order by c.cohort)
                           from (select m.cohort, count(*) n from pipeline.maintenance_cohorts m where m.state = 'active' group by 1) c), '[]'::jsonb),
    'members_total', jsonb_array_length(v_members),
    'members_matched', (select count(*) from jsonb_array_elements(v_members) m where m->>'match_state' = 'matched'),
    'rows', v_rows,
    'unclassified_open', (select count(*) from jsonb_array_elements(v_rows) r where (r->'open_by_category') ? 'unclassified'),
    'computed_at', now());
end $f$;
revoke all on function security.reader_gate_maintenance_status_v1(text, uuid, text, integer) from public, anon, authenticated;

create or replace function public.admin_reader_gate_maintenance_v1(p_cohort text, p_provider uuid default null, p_field text default null, p_year integer default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $f$
-- CF-247 s2002 / s2007: the Admin read of MAINT-01 status; the caller's role is checked (Pipeline Operator or above), not the function owner's
begin
  if not security.maintenance_caller_ok_v1(4) then
    raise exception 'INVALID_INPUT: reader and gate maintenance needs the Pipeline Operator role or above' using errcode = '42501'; end if;
  return security.reader_gate_maintenance_status_v1(p_cohort, p_provider, p_field, p_year);
end $f$;
revoke all on function public.admin_reader_gate_maintenance_v1(text, uuid, text, integer) from public, anon;
grant execute on function public.admin_reader_gate_maintenance_v1(text, uuid, text, integer) to authenticated;

create or replace function public.admin_reader_gate_maintenance_members_v1(p_cohort text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $f$
-- CF-247 s2002 / s2007: the cohorts and one cohort's members alone (no aggregate); the caller's role is checked, not the function owner's
begin
  if not security.maintenance_caller_ok_v1(4) then
    raise exception 'INVALID_INPUT: reader and gate maintenance needs the Pipeline Operator role or above' using errcode = '42501'; end if;
  return jsonb_build_object(
    'cohorts', coalesce((select jsonb_agg(jsonb_build_object('cohort', c.cohort, 'members', c.n) order by c.cohort)
                           from (select m.cohort, count(*) n from pipeline.maintenance_cohorts m where m.state = 'active' group by 1) c), '[]'::jsonb),
    'members', coalesce((select jsonb_agg(to_jsonb(r) order by r.code) from security.maintenance_cohort_resolve_v1(p_cohort) r), '[]'::jsonb));
end $f$;
revoke all on function public.admin_reader_gate_maintenance_members_v1(text) from public, anon;
grant execute on function public.admin_reader_gate_maintenance_members_v1(text) to authenticated;

-- the two setters: the same caller check (they stay revoked from public, anon and authenticated)
do $e$
declare d text; a_old text; a_new text; fn text;
begin
  foreach fn in array array['security.maintenance_cohort_set_v1(text,text[],text,text)', 'security.fee_first_year_correct_v1(uuid,integer,integer,text)'] loop
    d := replace(pg_get_functiondef(fn::regprocedure), chr(13), '');
    a_old := $o$  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then$o$;
    a_new := $n$  if not security.maintenance_caller_ok_v1(5) then  -- CF-247 s2007: the caller's role, not the function owner's$n$;
    if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's2007: caller anchor not found once in %', fn; end if;
    execute replace(d, a_old, a_new);
  end loop;
end $e$;

do $rb$
begin
  if pg_get_functiondef('public.admin_reader_gate_maintenance_v1(text,uuid,text,integer)'::regprocedure) ~ 'current_user' then raise exception 's2007 read-back: admin route'; end if;
  if pg_get_functiondef('security.maintenance_cohort_set_v1(text,text[],text,text)'::regprocedure) ~ 'current_user <>' then raise exception 's2007 read-back: setter'; end if;
  if pg_get_functiondef('security.reader_gate_maintenance_status_v1(text,uuid,text,integer)'::regprocedure) ~ 'maintenance_failure_category_v1' then raise exception 's2007 read-back: status'; end if;
end $rb$;
