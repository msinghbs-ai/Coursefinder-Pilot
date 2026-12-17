-- CF-247 s2002 Engine-ReaderGateMaintenance, part 1: MAINT-01 status (Platform Admin approval by name, admin #3498, PC-V743-AU53-01, 17 Dec 2026).
-- What it adds (read-only over the existing gap controller; no new job, queue, writer, cron or spend):
--   1. pipeline.maintenance_cohorts: a named cohort's membership by registration code (for example the AU53 board). Configuration, set only through
--      security.maintenance_cohort_set_v1 with a reason (Platform Admin or the service); a code left out is retired, never deleted. No code is in this file.
--   2. pipeline.maintenance_failure_classes: the engine's vocabulary that maps the gap controller's own first-failed-stage record (action, outcome class,
--      D74 reason) to one of v7.4.3's categories (missing evidence, reader interpretation, gate interpretation, identity conflict, unsupported capability,
--      protected hold, publication failure, technical failure) or a non-failure state (filled, absent on the page, not offered, unread, dependency).
--      Engine reason codes only; no university, course or wording. An unknown combination is 'unclassified' and shown, never guessed.
--   3. security.maintenance_failure_category_v1(action, outcome_class, reason): the D74 reason first, then the outcome class, then the action.
--   4. security.maintenance_cohort_resolve_v1(cohort): each member code joined to exactly one active provider through its active registration;
--      none: 'missing'; several: 'not_unique' (never another provider substituted).
--   5. security.reader_gate_maintenance_status_v1(cohort, provider, field, year): per member provider x course-level field x year, the open keys by
--      category with their owner and whether a configuration draft could address them, the resolved keys, the active module version, the effective
--      rule layers (provider and global counts) and the last time the gap controller checked the scope. Bounded to the cohort, indexed.
--   6. public.admin_reader_gate_maintenance_v1(cohort, provider, field, year): Pipeline Operator role or above; the same read for the Admin screen.
--      A failure of the summary never hides a scoped read: a provider-scoped call reads only that provider.
--   6b. public.admin_reader_gate_maintenance_members_v1(cohort): the cohorts and members alone, so a failed summary never hides a university.
--   7. Index gap_controller_state (provider_id, attribute, reporting_year) so the per-provider reads stay indexed.
-- Replaces: nothing. Retires: nothing.
-- G1: no job. G2: no operational value (the year default is the existing d74.intake_reporting_year_ahead setting). G3: no consumer object.
create table if not exists pipeline.maintenance_cohorts (
  cohort text not null check (cohort ~ '^[A-Za-z0-9_.-]{1,40}$'),
  scheme text not null default 'cricos' check (scheme ~ '^[a-z0-9_]{1,20}$'),
  code text not null check (code ~ '^[A-Za-z0-9]{1,20}$'),
  state text not null default 'active' check (state in ('active', 'retired')),
  reason text not null,
  set_by text not null,
  set_at timestamptz not null default now(),
  retired_at timestamptz,
  primary key (cohort, scheme, code)
);
comment on table pipeline.maintenance_cohorts is 'CF-247 s2002 (v7.4.3 MAINT-01): membership of a named maintenance cohort by registration code (for example the AU53 board). Configuration set only through security.maintenance_cohort_set_v1 with a reason; a code removed is retired, never deleted.';
alter table pipeline.maintenance_cohorts enable row level security;

create table if not exists pipeline.maintenance_failure_classes (
  match_kind text not null check (match_kind in ('d74_reason', 'outcome_class', 'action')),
  match_value text not null,
  category text not null check (category in ('missing_evidence', 'reader_interpretation', 'gate_interpretation', 'identity_conflict',
    'unsupported_capability', 'protected_hold', 'publication_failure', 'technical_failure',
    'filled', 'absent_on_page', 'not_offered', 'unread', 'dependency')),
  owner text not null,
  draftable boolean not null default false,
  note text,
  primary key (match_kind, match_value)
);
comment on table pipeline.maintenance_failure_classes is 'CF-247 s2002 (v7.4.3 MAINT-01): engine vocabulary mapping the gap controller''s first failed stage (D74 reason, outcome class, action) to a v7.4.3 category, its owner and whether a configuration draft could address it. Engine codes only.';
alter table pipeline.maintenance_failure_classes enable row level security;

insert into pipeline.maintenance_failure_classes (match_kind, match_value, category, owner, draftable, note) values
  -- D74 reasons (the most specific record)
  ('d74_reason', 'DATE_NOT_IN_QUOTE', 'gate_interpretation', 'configuration (date formats)', true, 'the date is printed in a form the configured formats do not cover'),
  ('d74_reason', 'TARGET_YEAR_UNPROVED', 'gate_interpretation', 'configuration (year sources)', true, null),
  ('d74_reason', 'FEE_BASIS_UNPROVED', 'gate_interpretation', 'configuration (fee basis vocabulary)', true, null),
  ('d74_reason', 'INTERNATIONAL_VIEW_UNPROVED', 'gate_interpretation', 'configuration (audience markers)', true, null),
  ('d74_reason', 'DEADLINE_NOT_SCOPED_TO_INTAKE', 'gate_interpretation', 'configuration (deadline wording)', true, null),
  ('d74_reason', 'IELTS_BLOCK_INCOMPLETE', 'gate_interpretation', 'configuration (entry structures)', true, null),
  ('d74_reason', 'CAMPUS_UNPROVED', 'gate_interpretation', 'configuration (campus vocabulary)', true, null),
  ('d74_reason', 'DEADLINE_TOO_FAR_BEFORE_START', 'gate_interpretation', 'engine gate (interval setting)', false, 'a protected interval; never widened by a draft'),
  ('d74_reason', 'QUOTE_NOT_ON_PAGE', 'missing_evidence', 'evidence management', false, 'the stored copy does not hold the quoted text'),
  ('d74_reason', 'DOMESTIC_VIEW_SELECTED', 'missing_evidence', 'evidence management (international view)', false, null),
  ('d74_reason', 'OFFICIAL_COURSE_BINDING_MISSING', 'identity_conflict', 'identity (link binding)', false, null),
  ('d74_reason', 'DEADLINE_INTAKE_NOT_HELD', 'dependency', 'intakes field', false, 'the round''s intake is not held yet'),
  ('d74_reason', 'NO_REPORTING_YEAR_INTAKE_AFTER_DEADLINE', 'dependency', 'intakes field', false, null),
  ('d74_reason', 'DEADLINE_INTAKE_AMBIGUOUS', 'identity_conflict', 'identity (offering)', false, null),
  ('d74_reason', 'MANUAL_LOCK', 'protected_hold', 'Platform Admin', false, null),
  ('d74_reason', 'GOLDEN_PAGE_HOLD', 'protected_hold', 'Platform Admin', false, null),
  ('d74_reason', 'FIELD_ALREADY_FILLED', 'filled', 'none', false, null),
  ('d74_reason', 'RETAINED_HASH_MISMATCH', 'technical_failure', 'S1-Build', false, null),
  ('d74_reason', 'SUPERSEDE_ROLLED_BACK', 'technical_failure', 'S1-Build', false, null),
  -- outcome classes
  ('outcome_class', 'identity_unresolved', 'identity_conflict', 'identity (link binding)', false, null),
  ('outcome_class', 'not_on_this_page', 'absent_on_page', 'none', false, 'read on the intended build: the page does not state it'),
  ('outcome_class', 'explicitly_not_stated', 'absent_on_page', 'none', false, null),
  ('outcome_class', 'not_published_for_year', 'not_offered', 'none', false, null),
  ('outcome_class', 'needs_source_discovery', 'missing_evidence', 'evidence management (discovery)', false, null),
  -- actions (the least specific)
  ('action', 'rule_needed', 'reader_interpretation', 'configuration (reader rules or mapping)', true, 'no qualified or active mapping, or no working pattern'),
  ('action', 'refind_page', 'missing_evidence', 'evidence management (course page)', false, null),
  ('action', 'capture_needed', 'missing_evidence', 'evidence management (capture)', false, null),
  ('action', 'recapture_declared_view', 'missing_evidence', 'evidence management (declared view)', false, null),
  ('action', 'queue_read', 'unread', 'dispatcher', false, 'stored, not yet read on the intended build and mapping'),
  ('action', 'held', 'protected_hold', 'Layer 4 / Platform Admin', false, null),
  ('action', 'publish_pending', 'publication_failure', 'publication', false, null),
  ('action', 'unsupported', 'unsupported_capability', 'S1-Build (engine)', false, null),
  ('action', 'closed', 'reader_interpretation', 'configuration (reader rules or mapping)', true, 'read on the intended build; no governed value produced'),
  ('action', 'fee_list', 'dependency', 'fee schedule route', false, 'the university''s fee list applies; its schedule decides'),
  ('action', 'calendar_decision', 'protected_hold', 'Platform Admin (approved calendar)', false, null),
  ('d74_reason', 'RULE_B_APPROVED_CALENDAR_REQUIRED', 'protected_hold', 'Platform Admin (approved calendar)', false, null),
  ('d74_reason', 'RULE_B_NO_MATCHING_START', 'gate_interpretation', 'engine gate (Rule B)', false, 'a protected rule; never widened by a draft'),
  ('d74_reason', 'NATIVE_FEE_ROW_REFUSED', 'technical_failure', 'S1-Build (writer)', false, null),
  ('d74_reason', 'NATIVE_FEE_ROW_CONFLICT_OR_KEY_MISSING', 'technical_failure', 'S1-Build (writer)', false, null),
  ('d74_reason', 'FEE_LEVEL_BAND_MISSING', 'gate_interpretation', 'engine gate (level band)', false, 'a protected band; never widened by a draft')
on conflict (match_kind, match_value) do nothing;

create index if not exists gap_controller_state_provider_idx on pipeline.gap_controller_state (provider_id, attribute, reporting_year);

create or replace function security.maintenance_failure_category_v1(p_action text, p_outcome_class text, p_reason text)
returns table (category text, owner text, draftable boolean)
language sql stable security definer set search_path = '' as $f$
  -- CF-247 s2002: the most specific record wins: the D74 reason, then the outcome class, then the action; otherwise 'unclassified'
  select coalesce(x.category, 'unclassified'), coalesce(x.owner, 'S1-Build (classify)'), coalesce(x.draftable, false)
    from (select null::int) d
    left join lateral (
      select c.category, c.owner, c.draftable from pipeline.maintenance_failure_classes c
       where (c.match_kind = 'd74_reason' and c.match_value = substring(coalesce(p_reason, '') from '^D74: ([A-Z_]+)'))
          or (c.match_kind = 'outcome_class' and c.match_value = p_outcome_class)
          or (c.match_kind = 'action' and c.match_value = p_action)
       order by case c.match_kind when 'd74_reason' then 1 when 'outcome_class' then 2 else 3 end
       limit 1) x on true
$f$;
revoke all on function security.maintenance_failure_category_v1(text, text, text) from public, anon, authenticated;

create or replace function security.maintenance_cohort_set_v1(p_cohort text, p_codes text[], p_reason text, p_scheme text default 'cricos')
returns jsonb language plpgsql security definer set search_path = '' as $f$
-- CF-247 s2002: replace a cohort's membership; codes left out are retired (kept). Platform Admin or the service.
declare v_by text := coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user); v_added int; v_retired int; v_codes text[];
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select array_agg(distinct upper(btrim(c))) into v_codes from unnest(coalesce(p_codes, '{}')) c where btrim(c) <> '';
  if coalesce(cardinality(v_codes), 0) = 0 then raise exception 'INVALID_INPUT: at least one code is required' using errcode = '22023'; end if;
  insert into pipeline.maintenance_cohorts (cohort, scheme, code, state, reason, set_by)
  select p_cohort, p_scheme, c, 'active', btrim(p_reason), v_by from unnest(v_codes) c
  on conflict (cohort, scheme, code) do update set state = 'active', retired_at = null, reason = excluded.reason, set_by = excluded.set_by, set_at = now()
    where pipeline.maintenance_cohorts.state <> 'active';
  get diagnostics v_added = row_count;
  update pipeline.maintenance_cohorts m set state = 'retired', retired_at = now(), reason = btrim(p_reason), set_by = v_by
   where m.cohort = p_cohort and m.scheme = p_scheme and m.state = 'active' and not (m.code = any (v_codes));
  get diagnostics v_retired = row_count;
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('maintenance', 'cohort_set', p_cohort, jsonb_build_object('scheme', p_scheme, 'codes', cardinality(v_codes), 'added_or_restored', v_added,
          'retired', v_retired, 'reason', btrim(p_reason), 'by', v_by, 'change_ref', 'CF-247 s2002'));
  return jsonb_build_object('cohort', p_cohort, 'members', cardinality(v_codes), 'added_or_restored', v_added, 'retired', v_retired);
end $f$;
revoke all on function security.maintenance_cohort_set_v1(text, text[], text, text) from public, anon, authenticated;

create or replace function security.maintenance_cohort_resolve_v1(p_cohort text)
returns table (code text, scheme text, provider_id uuid, provider_name text, match_state text)
language sql stable security definer set search_path = '' as $f$
  -- CF-247 s2002: one active provider per member through its active registration; never a substitute
  select m.code, m.scheme,
         case when count(distinct p.id) = 1 then (array_agg(distinct p.id))[1] end,
         case when count(distinct p.id) = 1 then max(p.display_name) end,
         case count(distinct p.id) when 0 then 'missing' when 1 then 'matched' else 'not_unique' end
    from pipeline.maintenance_cohorts m
    left join catalogue.provider_registrations pr on pr.status = 'active' and lower(pr.registration_scheme) = m.scheme
                                                and upper(btrim(pr.registration_code)) = m.code
    left join catalogue.providers p on p.id = pr.provider_id and p.lifecycle_status = 'active'
   where m.cohort = p_cohort and m.state = 'active'
   group by m.code, m.scheme
   order by m.code
$f$;
revoke all on function security.maintenance_cohort_resolve_v1(text) from public, anon, authenticated;

create or replace function security.reader_gate_maintenance_status_v1(p_cohort text, p_provider uuid default null, p_field text default null, p_year integer default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $f$
-- CF-247 s2002 (v7.4.3 MAINT-01): per member provider x course-level field x year, the open keys by first-failed-stage category, the active module
-- version, the effective rule layers and the last check. Read-only and bounded to the cohort (or one provider).
declare v_year int := coalesce(p_year, extract(year from (now() at time zone 'Australia/Melbourne'))::int
                                       + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int);
        v_members jsonb; v_rows jsonb;
begin
  select coalesce(jsonb_agg(to_jsonb(r) order by r.code), '[]'::jsonb) into v_members
    from security.maintenance_cohort_resolve_v1(p_cohort) r where p_provider is null or r.provider_id = p_provider;
  with prov as (
    select r.provider_id, r.code, r.provider_name from security.maintenance_cohort_resolve_v1(p_cohort) r
     where r.match_state = 'matched' and (p_provider is null or r.provider_id = p_provider)
  ), fld as (
    select f.field from pipeline.field_register f where f.active and f.level = 'course' and (p_field is null or f.field = p_field)
  ), g as (
    select s.provider_id, s.attribute, s.resolved_at, s.checked_at, c.category, c.owner, c.draftable
      from pipeline.gap_controller_state s
      join prov on prov.provider_id = s.provider_id
      join fld on fld.field = s.attribute
      cross join lateral security.maintenance_failure_category_v1(s.action, s.outcome_class, s.reason) c
     where s.reporting_year = v_year
  ), agg as (
    select g.provider_id, g.attribute,
           count(*) keys, count(*) filter (where g.resolved_at is not null) resolved,
           count(*) filter (where g.resolved_at is null and g.draftable) draftable_open,
           max(g.checked_at) last_checked,
           (select jsonb_object_agg(x.category, jsonb_build_object('open', x.n, 'owner', x.owner)) from (
              select g2.category, max(g2.owner) owner, count(*) n from g g2
               where g2.provider_id = g.provider_id and g2.attribute = g.attribute and g2.resolved_at is null group by 1) x) open_by_category
      from g group by g.provider_id, g.attribute
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'code', prov.code, 'provider_id', prov.provider_id, 'provider', prov.provider_name, 'field', fld.field, 'year', v_year,
           'keys', coalesce(a.keys, 0), 'resolved', coalesce(a.resolved, 0), 'open_by_category', coalesce(a.open_by_category, '{}'::jsonb),
           'draftable_open', coalesce(a.draftable_open, 0), 'last_checked', a.last_checked,
           'state', case when a.keys is null then 'no_record' when a.keys = a.resolved then 'complete'
                         when a.draftable_open > 0 then 'configuration_gap' else 'blocked_elsewhere' end,
           'module_active_version', (select st.active_version from pipeline.mapping_module_state st where st.provider_id = prov.provider_id
                                        and st.module = case fld.field when 'provider_tuition' then 'fees' when 'english' then 'english'
                                                                       when 'intakes' then 'intakes' when 'deadline' then 'intakes' end),
           'rules', jsonb_build_object(
             'provider', (select count(*) from pipeline.reader_rules rr where rr.state = 'active' and rr.scope = 'provider' and rr.provider_id = prov.provider_id
                             and rr.field = case fld.field when 'provider_tuition' then 'fees' when 'deadline' then 'intakes' else fld.field end),
             'global', (select count(*) from pipeline.reader_rules rr where rr.state = 'active' and rr.scope = 'global'
                           and rr.field = case fld.field when 'provider_tuition' then 'fees' when 'deadline' then 'intakes' else fld.field end)))
         order by prov.code, fld.field), '[]'::jsonb)
    into v_rows
    from prov cross join fld left join agg a on a.provider_id = prov.provider_id and a.attribute = fld.field;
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
-- CF-247 s2002: the Admin read of MAINT-01 status (Pipeline Operator role or above, checked on the server)
begin
  if coalesce(security.current_role_rank(), 0) < 4 and coalesce(auth.role(), '') <> 'service_role' and current_user <> 'postgres' then
    raise exception 'INVALID_INPUT: reader and gate maintenance needs the Pipeline Operator role or above' using errcode = '42501'; end if;
  return security.reader_gate_maintenance_status_v1(p_cohort, p_provider, p_field, p_year);
end $f$;
revoke all on function public.admin_reader_gate_maintenance_v1(text, uuid, text, integer) from public, anon;
grant execute on function public.admin_reader_gate_maintenance_v1(text, uuid, text, integer) to authenticated;

create or replace function public.admin_reader_gate_maintenance_members_v1(p_cohort text default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $f$
-- CF-247 s2002: the cohorts and one cohort's members alone (no aggregate), so the screen can always pick a university and read it on its own,
-- even when the whole-cohort summary fails (Pipeline Operator role or above, checked on the server)
begin
  if coalesce(security.current_role_rank(), 0) < 4 and coalesce(auth.role(), '') <> 'service_role' and current_user <> 'postgres' then
    raise exception 'INVALID_INPUT: reader and gate maintenance needs the Pipeline Operator role or above' using errcode = '42501'; end if;
  return jsonb_build_object(
    'cohorts', coalesce((select jsonb_agg(jsonb_build_object('cohort', c.cohort, 'members', c.n) order by c.cohort)
                           from (select m.cohort, count(*) n from pipeline.maintenance_cohorts m where m.state = 'active' group by 1) c), '[]'::jsonb),
    'members', coalesce((select jsonb_agg(to_jsonb(r) order by r.code) from security.maintenance_cohort_resolve_v1(p_cohort) r), '[]'::jsonb));
end $f$;
revoke all on function public.admin_reader_gate_maintenance_members_v1(text) from public, anon;
grant execute on function public.admin_reader_gate_maintenance_members_v1(text) to authenticated;

do $rb$
begin
  if to_regproc('public.admin_reader_gate_maintenance_members_v1') is null then raise exception 's2002 read-back: members route'; end if;
  if to_regclass('pipeline.maintenance_cohorts') is null or to_regclass('pipeline.maintenance_failure_classes') is null then raise exception 's2002 read-back: tables'; end if;
  if (select count(*) from pipeline.maintenance_failure_classes) < 40 then raise exception 's2002 read-back: classes'; end if;
  if to_regproc('public.admin_reader_gate_maintenance_v1') is null then raise exception 's2002 read-back: route'; end if;
end $rb$;
