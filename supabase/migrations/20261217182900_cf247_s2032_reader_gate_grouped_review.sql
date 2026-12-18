-- CF-247 s2032 UI-ReaderGateMaintenance MAINT-08 grouped review (Engine-ReaderGateMaintenance and UI-ReaderGateMaintenance, Platform Admin approval
-- by name, admin #3498; PC-V743-AU53-21 #3651 item 3)
-- One immutable review snapshot per cohort scope: for each matched university and course-level field with a module, the active module version and
-- the newest later mapping version (the draft), with its parent, digest, author, change reason, the top-level mapping keys it changes (before and
-- after), and its module qualification (reviewer, reader build, settings, rules dependency, expiry). A draft is reviewable only when it is built on
-- the active version, qualified for that module on the intended reader build, unexpired, with no reader rule of the field changed since, nothing
-- paused and no legacy adapter still admitting the field. The grouped activation re-reads the snapshot under its own transaction: a changed
-- snapshot, an unknown, repeated or unreviewable review id, the caller's own draft or a refused activation rolls the whole request back. Activation
-- is the existing security.mapping_module_activate_v1 (Platform Admin, audited, rollback by activating the previous version). Nothing else is
-- written; no rule, admission, schedule or spend changes.
-- Replaces: nothing
-- Retires: nothing

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
select 'pipeline', 'maintenance.review_qualification_days', 'Grouped review: qualification valid for',
  'A module qualification older than this cannot join a grouped review in Reader & gate maintenance; the version is qualified again first.',
  'number', to_jsonb(14), 1, 90, 'days', 1811,
  (select s.section from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'maintenance.alert_after_minutes'),
  'security.reader_gate_review_v1 (s2032)', 'CF-247 s2032 UI-ReaderGateMaintenance MAINT-08 grouped review (Platform Admin approval admin #3498)'
on conflict (toolset_key, key) do nothing;

create or replace function security.reader_gate_review_v1(p_cohort text, p_provider uuid default null, p_field text default null, p_year integer default null)
returns jsonb language plpgsql stable security definer set search_path to '' as $f$
-- CF-247 s2032 (MAINT-08): the grouped review snapshot; reads only
declare v_year int := coalesce(p_year, extract(year from (now() at time zone 'Australia/Melbourne'))::int
                                       + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int);
        v_image text := security.reader_build_intended_v1()->>'build';
        v_days numeric := security.pipeline_num_v1('maintenance.review_qualification_days', 14);
        v_global_pause boolean := coalesce((select bool_or(m.is_paused) from pipeline.maintenance_state m), false);
        v_rows jsonb;
begin
  if nullif(btrim(coalesce(p_cohort, '')), '') is null then raise exception 'INVALID_INPUT: a cohort is required' using errcode = '22023'; end if;
  with prov as materialized (
    select r.provider_id, r.code from security.maintenance_cohort_resolve_v1(p_cohort) r
     where r.match_state = 'matched' and (p_provider is null or r.provider_id = p_provider)
  ), fld as materialized (
    select f.field, l.module, l.rule_fields from pipeline.field_register f cross join lateral security.maintenance_field_lineage_v1(f.field) l
     where f.active and f.level = 'course' and l.module is not null and (p_field is null or f.field = p_field)
  ), pair as (
    select prov.provider_id, prov.code, fld.field, fld.module, fld.rule_fields, st.active_version,
           av.mapping active_mapping, md5(av.mapping::text) active_digest,
           dv.version draft_version, dv.mapping draft_mapping, md5(dv.mapping::text) draft_digest, dv.state draft_state,
           dv.created_by draft_author, dv.reason draft_reason, dv.created_at draft_created_at,
           (select md5(pv.mapping::text) from pipeline.uni_adapter_mapping_versions pv where pv.provider_id = prov.provider_id and pv.version = dv.version - 1) draft_parent,
           q.id q_id, q.saved_by q_reviewer, q.saved_at q_saved_at, q.reader_build q_image, q.settings_sha256 q_settings, (q.result->>'passed')::boolean q_passed,
           coalesce((select bool_or(e.paused) from pipeline.engine_provider_controls e where e.provider_id = prov.provider_id), false) paused,
           (select coalesce(a.admit, false) and security.mapping_module_field_v1(fld.module) = any (coalesce(a.admit_fields, '{}'))
              from pipeline.uni_adapters a where a.provider_id = prov.provider_id) legacy_admits,
           exists (select 1 from pipeline.uni_adapter_mapping_versions nv where nv.provider_id = prov.provider_id and nv.version > dv.version) newer
      from prov cross join fld
      join pipeline.mapping_module_state st on st.provider_id = prov.provider_id and st.module = fld.module
      join pipeline.uni_adapter_mapping_versions av on av.provider_id = prov.provider_id and av.version = st.active_version
      join lateral (select v.* from pipeline.uni_adapter_mapping_versions v
                     where v.provider_id = prov.provider_id and v.version > st.active_version and v.state in ('draft', 'qualified')
                     order by v.version desc limit 1) dv on true
      left join lateral (select q.* from pipeline.mapping_module_qualifications q
                          where q.provider_id = prov.provider_id and q.version = dv.version and q.module = fld.module
                          order by q.saved_at desc limit 1) q on true
  ), shaped as (
    select p.*,
           security.field_rules_digest_v1(p.provider_id, p.field) deps,
           exists (select 1 from pipeline.reader_rules rr where rr.field = any (p.rule_fields) and (rr.provider_id = p.provider_id or rr.scope = 'global')
                     and greatest(rr.created_at, coalesce(rr.retired_at, rr.created_at)) > p.q_saved_at) rules_changed,
           (select coalesce(jsonb_agg(jsonb_build_object('path', k, 'before', p.active_mapping->k, 'after', p.draft_mapping->k) order by k), '[]'::jsonb)
              from (select jsonb_object_keys(p.active_mapping) k union select jsonb_object_keys(p.draft_mapping)) ks
             where (p.active_mapping->k) is distinct from (p.draft_mapping->k)) diff
      from pair p
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', s.provider_id || ':' || s.module || ':' || s.draft_version,
           'provider_id', s.provider_id, 'field', s.field, 'code', s.code, 'year', v_year, 'cohort', p_cohort, 'module', s.module,
           'active', jsonb_build_object('version', s.active_version, 'digest', s.active_digest),
           'draft', jsonb_build_object('version', s.draft_version, 'state', s.draft_state, 'parent', s.draft_parent, 'digest', s.draft_digest,
                                       'author', s.draft_author, 'reason', s.draft_reason, 'created_at', s.draft_created_at, 'diff', s.diff),
           'qualification', case when s.q_id is null then jsonb_build_object('state', 'none') else jsonb_build_object(
               'state', case when s.q_passed and s.draft_state = 'qualified' then 'passed' else 'failed' end,
               'id', s.q_id::text, 'reviewer', s.q_reviewer, 'digest', s.draft_digest, 'image', s.q_image,
               'gate', 'mapping_module_qualification', 'settings', s.q_settings,
               'dependencies', case when s.rules_changed then 'changed_since_qualification' else s.deps end,
               'review_id', s.provider_id || ':' || s.module || ':' || s.draft_version,
               'saved_at', s.q_saved_at,
               'expires_ms', floor(extract(epoch from s.q_saved_at + make_interval(days => v_days::int)) * 1000)) end,  -- fixed: milliseconds per second
           'image', v_image, 'gate', 'mapping_module_qualification', 'dependencies', s.deps,
           'guard', case when s.draft_parent is distinct from s.active_digest then 'parent_is_not_active'
                         when s.draft_digest = s.active_digest then 'same_as_active'
                         when jsonb_array_length(s.diff) = 0 then 'no_change' else 'clear' end,
           'descendants', case when s.newer then 'newer_version_exists' else 'clear' end,
           'blocked', coalesce(s.legacy_admits, false), 'locked', v_global_pause, 'paused', s.paused,
           'reviewable', coalesce(s.draft_parent = s.active_digest and s.draft_digest <> s.active_digest and jsonb_array_length(s.diff) > 0
                          and not s.newer and not coalesce(s.legacy_admits, false) and not v_global_pause and not s.paused
                          and s.q_id is not null and s.q_passed and s.draft_state = 'qualified' and s.q_image = v_image and not s.rules_changed
                          and s.q_reviewer is distinct from s.draft_author
                          and s.q_saved_at + make_interval(days => v_days::int) > now(), false))
         order by s.code, s.field), '[]'::jsonb)
    into v_rows from shaped s;
  return jsonb_build_object('scope', jsonb_build_object('cohort', p_cohort, 'provider', coalesce(p_provider::text, ''), 'field', coalesce(p_field, ''), 'year', v_year),
                            'rows', v_rows, 'snapshot', md5(v_rows::text), 'image', v_image, 'computed_at', now());
end $f$;
comment on function security.reader_gate_review_v1(text, uuid, text, integer) is
  'CF-247 s2032 MAINT-08: grouped review snapshot of active vs draft module versions per cohort university and field; reads only.';

create or replace function security.reader_gate_review_activate_v1(p_cohort text, p_provider uuid, p_field text, p_year integer,
                                                                   p_snapshot text, p_review_ids text[], p_reason text)
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s2032 (MAINT-08): grouped activation of reviewed drafts; all or nothing
declare v jsonb; r jsonb; ids text[]; done jsonb := '[]'::jsonb; a jsonb; me text;
begin
  if coalesce(security.current_role_rank(), 0) < 6 then raise exception 'Platform Admin role required' using errcode = '42501'; end if;  -- fixed: activation is the Platform Admin's (D19)
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  ids := coalesce(p_review_ids, '{}');
  if cardinality(ids) = 0 then raise exception 'INVALID_INPUT: no review selected' using errcode = '22023'; end if;
  if cardinality(ids) <> (select count(distinct x) from unnest(ids) x) then raise exception 'REVIEW_SELECTION_REFUSED: a review is selected twice' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtext('cf247_s2032_reader_gate_review'));  -- fixed: one grouped activation at a time
  v := security.reader_gate_review_v1(p_cohort, p_provider, p_field, p_year);
  if v->>'snapshot' is distinct from p_snapshot then
    raise exception 'REVIEW_SNAPSHOT_CHANGED: the review changed after it was shown; read it again' using errcode = '40001'; end if;
  me := coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), auth.uid()::text, current_user);
  for r in select x from jsonb_array_elements(v->'rows') x where x->>'id' = any (ids) loop
    if not coalesce((r->>'reviewable')::boolean, false) then
      raise exception 'REVIEW_SELECTION_REFUSED: % is not reviewable', r->>'id' using errcode = '22023'; end if;
    if r#>>'{draft,author}' = me then
      raise exception 'REVIEW_SELECTION_REFUSED: % is your own draft', r->>'id' using errcode = '22023'; end if;
  end loop;
  if (select count(*) from jsonb_array_elements(v->'rows') x where x->>'id' = any (ids)) <> cardinality(ids) then
    raise exception 'REVIEW_SELECTION_REFUSED: a selected review is not in this snapshot' using errcode = '22023'; end if;
  for r in select x from jsonb_array_elements(v->'rows') x where x->>'id' = any (ids) order by x->>'id' loop
    a := security.mapping_module_activate_v1((r->>'provider_id')::uuid, r->>'module', (r#>>'{draft,version}')::int,
                                             'MAINT-08 grouped review ' || left(p_snapshot, 12) || ': ' || btrim(p_reason), false);
    if not coalesce((a->>'activated')::boolean, false) then
      raise exception 'REVIEW_ACTIVATION_REFUSED: % %', r->>'id', coalesce(a->>'refused', '') using errcode = '22023'; end if;
    done := done || jsonb_build_object('id', r->>'id', 'code', r->>'code', 'field', r->>'field', 'module', r->>'module',
                                       'version', a->'version', 'previous_version', a->'previous_version');
  end loop;
  return jsonb_build_object('activated', done, 'snapshot', p_snapshot, 'count', jsonb_array_length(done));
end $f$;
comment on function security.reader_gate_review_activate_v1(text, uuid, text, integer, text, text[], text) is
  'CF-247 s2032 MAINT-08: activates the selected reviewable drafts of one review snapshot through mapping_module_activate_v1; all or nothing.';

create or replace function public.admin_reader_gate_review_v1(p_cohort text, p_provider uuid default null, p_field text default null, p_year integer default null)
returns jsonb language plpgsql stable security definer set search_path to '' as $f$
-- CF-247 s2032: the Admin read; the caller's role is checked (Pipeline Operator or above)
begin
  if not security.maintenance_caller_ok_v1(4) then
    raise exception 'INVALID_INPUT: reader and gate maintenance needs the Pipeline Operator role or above' using errcode = '42501'; end if;
  return security.reader_gate_review_v1(p_cohort, p_provider, p_field, p_year);
end $f$;

create or replace function public.admin_reader_gate_review_activate_v1(p_cohort text, p_provider uuid, p_field text, p_year integer,
                                                                       p_snapshot text, p_review_ids text[], p_reason text)
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s2032: grouped activation from Admin; the caller must be the Platform Admin
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then  -- fixed: role rule (Platform Admin)
    raise exception 'Platform Admin required' using errcode = '42501'; end if;
  return security.reader_gate_review_activate_v1(p_cohort, p_provider, p_field, p_year, p_snapshot, p_review_ids, p_reason);
end $f$;

revoke all on function security.reader_gate_review_v1(text, uuid, text, integer) from public, anon, authenticated;
revoke all on function security.reader_gate_review_activate_v1(text, uuid, text, integer, text, text[], text) from public, anon, authenticated;
revoke all on function public.admin_reader_gate_review_v1(text, uuid, text, integer) from public, anon;
revoke all on function public.admin_reader_gate_review_activate_v1(text, uuid, text, integer, text, text[], text) from public, anon;
grant execute on function public.admin_reader_gate_review_v1(text, uuid, text, integer) to authenticated;
grant execute on function public.admin_reader_gate_review_activate_v1(text, uuid, text, integer, text, text[], text) to authenticated;
