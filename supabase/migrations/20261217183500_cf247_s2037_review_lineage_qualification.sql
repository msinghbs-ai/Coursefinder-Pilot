-- CF-247 s2037 Engine-ReaderGateMaintenance MAINT-03 (Platform Admin approval by name, admin #3498; PC-V743-AU53-26: "Resolve why the 43 configuration
-- drafts currently produce zero reviewable configurations ... separate stale drafts, unqualified differences and identical rows").
-- security.reader_gate_review_v1 (s2032) judged two things wrongly and said too little:
--   1. Lineage. A draft's parent was the digest of version (draft - 1), which is any other version of the university (often another module's draft),
--      so 21 drafts built while the active version was in place read as "parent is not active". A draft's base is now the version that was active
--      for its module when the draft was made: the draft is current when it was created after the module's latest activation (or after the active
--      version itself where no activation is logged), and stale otherwise.
--   2. Qualification source. Only pipeline.mapping_module_qualifications rows were read; most qualified drafts carry their D19 qualification on the
--      version itself (state qualified, qualification.check.ok, reader_build, bound_at, version_tested). That qualification now counts when it tested
--      this exact version and passed; a qualification carried from another version, a failed check or another reader build does not.
--   3. Every row now names its first blocking reason (null when reviewable), and the snapshot carries counts by reason and by distinct draft, so the
--      Admin screen and the outbox report why nothing can be selected instead of a bare zero.
-- Reviewable stays strict: changed content, current lineage, no newer version, exact passed qualification on the intended reader build, unexpired, an
-- independent qualifier, no rule change since, nothing paused, no legacy admission. Activation is unchanged (grouped, Platform Admin, all or nothing).
-- Replaces: security.reader_gate_review_v1(text, uuid, text, integer) (live md5 8eaa7a6990190196f1ec87641efefafc, s2032; guarded replacement)
-- Retires: nothing
do $g$ begin
  if md5(pg_get_functiondef('security.reader_gate_review_v1(text,uuid,text,integer)'::regprocedure)) <> '8eaa7a6990190196f1ec87641efefafc' then
    raise exception 's2037: reader_gate_review_v1 changed since it was read'; end if;
end $g$;

create or replace function security.reader_gate_review_v1(p_cohort text, p_provider uuid default null, p_field text default null, p_year integer default null)
returns jsonb language plpgsql stable security definer set search_path to '' as $f$
-- CF-247 s2032 (MAINT-08), s2037 (MAINT-03): the grouped review snapshot; reads only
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
           -- s2037: the active version's own start for this module: its latest activation, else the version's creation
           coalesce((select max(a.at) from pipeline.mapping_module_activations a
                      where a.provider_id = prov.provider_id and a.module = fld.module and a.version = st.active_version and a.action = 'activate'), av.created_at) active_since,
           dv.version draft_version, dv.mapping draft_mapping, md5(dv.mapping::text) draft_digest, dv.state draft_state,
           dv.created_by draft_author, dv.reason draft_reason, dv.created_at draft_created_at, dv.qualification vq,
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
  ), qual as (
    -- s2037: the module qualification first; else the version's own D19 qualification of exactly this version
    select p.*,
           case when p.q_id is not null then case when p.q_passed then 'passed' else 'failed' end
                when p.vq is null or jsonb_typeof(p.vq) <> 'object' or p.draft_state <> 'qualified' then 'none'
                when coalesce((p.vq->'check'->>'ok')::boolean, false) is not true then 'failed'
                when (p.vq->>'version_tested') is distinct from p.draft_version::text then 'carried'
                when p.vq->>'bound_at' is null then 'none'
                else 'passed' end q_state,
           case when p.q_id is not null then 'm:' || p.q_id::text when p.vq ? 'bound_at' then 'v:' || p.draft_version::text end q_ref,
           case when p.q_id is not null then p.q_reviewer when p.vq ? 'bound_at' then 'mapping_qualification' end reviewer,
           case when p.q_id is not null then p.q_image else p.vq->>'reader_build' end image,
           case when p.q_id is not null then p.q_saved_at else (p.vq->>'bound_at')::timestamptz end saved_at,
           case when p.q_id is not null then p.q_settings else p.vq->>'settings_sha256' end settings
      from pair p
  ), shaped as (
    select q.*,
           q.draft_created_at > q.active_since current_base,
           security.field_rules_digest_v1(q.provider_id, q.field) deps,
           exists (select 1 from pipeline.reader_rules rr where rr.field = any (q.rule_fields) and (rr.provider_id = q.provider_id or rr.scope = 'global')
                     and greatest(rr.created_at, coalesce(rr.retired_at, rr.created_at)) > q.saved_at) rules_changed,
           (select coalesce(jsonb_agg(jsonb_build_object('path', k, 'before', q.active_mapping->k, 'after', q.draft_mapping->k) order by k), '[]'::jsonb)
              from (select jsonb_object_keys(q.active_mapping) k union select jsonb_object_keys(q.draft_mapping)) ks
             where (q.active_mapping->k) is distinct from (q.draft_mapping->k)) diff
      from qual q
  ), judged as (
    select s.*, case
        when s.draft_digest = s.active_digest or jsonb_array_length(s.diff) = 0 then 'identical_to_active'
        when not s.current_base then 'built_before_current_active'
        when s.newer then 'newer_version_exists'
        when s.q_state = 'failed' then 'qualification_failed'
        when s.q_state = 'carried' then 'qualification_carried_from_another_version'
        when s.q_state <> 'passed' then 'not_qualified'
        when s.image is distinct from v_image then 'qualified_on_another_build'
        when s.reviewer is not distinct from s.draft_author then 'self_qualified'
        when s.saved_at + make_interval(days => v_days::int) <= now() then 'qualification_expired'
        when s.rules_changed then 'rules_changed_since_qualification'
        when coalesce(s.legacy_admits, false) then 'legacy_adapter_admits_field'
        when v_global_pause or s.paused then 'paused'
        end blocking
      from shaped s
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', j.provider_id || ':' || j.module || ':' || j.draft_version,
           'provider_id', j.provider_id, 'field', j.field, 'code', j.code, 'year', v_year, 'cohort', p_cohort, 'module', j.module,
           'active', jsonb_build_object('version', j.active_version, 'digest', j.active_digest, 'since', j.active_since),
           'draft', jsonb_build_object('version', j.draft_version, 'state', j.draft_state,
                                       'parent', case when j.current_base then j.active_digest end, 'digest', j.draft_digest,
                                       'author', j.draft_author, 'reason', j.draft_reason, 'created_at', j.draft_created_at, 'diff', j.diff),
           'qualification', case when j.q_state = 'none' then jsonb_build_object('state', 'none') else jsonb_build_object(
               'state', j.q_state, 'id', j.q_ref, 'reviewer', j.reviewer, 'digest', j.draft_digest, 'image', j.image,
               'gate', 'mapping_module_qualification', 'settings', j.settings,
               'dependencies', case when j.rules_changed then 'changed_since_qualification' else j.deps end,
               'review_id', j.provider_id || ':' || j.module || ':' || j.draft_version,
               'saved_at', j.saved_at,
               'expires_ms', floor(extract(epoch from j.saved_at + make_interval(days => v_days::int)) * 1000)) end,  -- fixed: milliseconds per second
           'image', v_image, 'gate', 'mapping_module_qualification', 'dependencies', j.deps,
           'guard', case when j.blocking in ('identical_to_active') then 'same_as_active' when j.blocking = 'built_before_current_active' then 'parent_is_not_active'
                         else 'clear' end,
           'descendants', case when j.newer then 'newer_version_exists' else 'clear' end,
           'blocked', coalesce(j.legacy_admits, false), 'locked', v_global_pause, 'paused', j.paused,
           'blocking', j.blocking, 'reviewable', j.blocking is null)
         order by j.code, j.field), '[]'::jsonb)
    into v_rows from judged j;
  return jsonb_build_object('scope', jsonb_build_object('cohort', p_cohort, 'provider', coalesce(p_provider::text, ''), 'field', coalesce(p_field, ''), 'year', v_year),
                            'rows', v_rows, 'snapshot', md5(v_rows::text), 'image', v_image, 'computed_at', now(),
                            'summary', jsonb_build_object(  -- s2037: why rows are not reviewable, by row and by distinct draft
                              'rows', jsonb_array_length(v_rows),
                              'drafts', (select count(distinct x->>'id') from jsonb_array_elements(v_rows) x),
                              'by_reason', (select coalesce(jsonb_object_agg(k, n), '{}'::jsonb) from (select coalesce(x->>'blocking', 'reviewable') k, count(*) n
                                                                                              from jsonb_array_elements(v_rows) x group by 1) z),
                              'drafts_by_reason', (select coalesce(jsonb_object_agg(k, n), '{}'::jsonb) from (select coalesce(x->>'blocking', 'reviewable') k, count(distinct x->>'id') n
                                                                                                     from jsonb_array_elements(v_rows) x group by 1) z)));
end $f$;
comment on function security.reader_gate_review_v1(text, uuid, text, integer) is
  'CF-247 s2032/s2037 MAINT-08 and MAINT-03: grouped review snapshot; lineage by the module''s active start, the exact qualification of the draft, and a blocking reason for every row; reads only.';
