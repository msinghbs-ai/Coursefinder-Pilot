-- CF-247 s1959: Engine-V74-ReaderAdmissionAlignment, part A1: explicitly active mapping versions only, at dispatch and at the write gate.
--   Approved by name: Platform Admin via SS-Programme-Control PC-AU-S2-20261215-02 / PC-V74-20261215-01, 15 Dec 2026 12:06 AEDT
--   ("Approve implementation, Pilot PR and governed deployment after required checks"); build direction 15 Dec 2026 12:41 AEDT.
-- 1. security.d74_job_mapping_qualified_v1 (the gate read by 11 D74 candidate and batch functions) accepted a reader job whose manifest named a
--    version in state 'qualified' OR the active version. Qualification alone therefore made a version writable: 636 receipts since 12 Dec came from
--    versions newer than the active one (Curtin v31, Newcastle v51, CSU v15 and others). The gate now accepts a job only when, for every module
--    that has an explicitly active version (pipeline.mapping_module_state), the job's version holds the same module configuration as the active
--    version (pinned digest of security.workflow_requalify_block_v1). State and version order never decide: a qualified, tested or draft
--    version is writable only where its configuration is identical to the active one; any difference re-prepares the key (part A3).
--    Measured live 15 Dec 12:55: of 4,156 judged keys 2,838 match the active configuration, 1,248 differ; the 319 Curtin ready keys (v31) differ.
-- 2. security.d74_job_mapping_active_v1(provider, job, module): the per-module test, the job version's block for that module equals the active
--    version's block. Part A2 switches the 11 callers to it with the field's module (UNSW: intakes read under the fees module's version).
--    security.mapping_module_digest_v1(provider, version, module): the pinned digest, recorded with results from part A3.
-- 3. public.svc_ondemand_submit_v1, default mapping (no mapping given): it chose per provider "qualified or active first, newest version", so the
--    newest qualified version (or the newest draft when nothing was qualified) was dispatched. It now chooses only an explicitly active version
--    (the newest of the provider's module active versions). A provider with no active version gets no default mapping (the reader runs unmapped,
--    as for a provider with no mapping). Version order never implies activation.
-- No catalogue value, consumer object, job, setting or spend changes. No row is changed. Drafts, tests and qualification stay as they are.
-- Replaces: security.d74_job_mapping_qualified_v1 (body; adds security.mapping_module_digest_v1, security.d74_job_mapping_active_v1); public.svc_ondemand_submit_v1 default-mapping clause (in place, guarded)
-- Retires: qualified-as-writable at the D74 gate; newest-qualified-or-draft as the default dispatch mapping
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

do $guard$
declare v text;
begin
  select md5(regexp_replace(prosrc, '^--[^\n]*(\n|$)', '', 'gn')) into v from pg_proc where oid = 'security.d74_job_mapping_qualified_v1(uuid,uuid)'::regprocedure;
  if v is distinct from 'fd8e54956558da4bcc371eb651cd0ae3' then raise exception 's1959: security.d74_job_mapping_qualified_v1 is not the reviewed body (%)', v; end if;
  select md5(regexp_replace(prosrc, '^--[^\n]*(\n|$)', '', 'gn')) into v from pg_proc where oid = 'public.svc_ondemand_submit_v1'::regproc;
  if v is distinct from 'd2a9bfa4af6de3e8de1023036366527b' then raise exception 's1959: public.svc_ondemand_submit_v1 is not the reviewed body (%)', v; end if;
end $guard$;

create or replace function security.mapping_module_digest_v1(p_provider uuid, p_version integer, p_module text)
 returns text language sql stable security definer set search_path to ''
as $function$
  select md5(coalesce(security.workflow_requalify_block_v1(v.mapping, p_module)::text, ''))
    from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider and v.version = p_version
$function$;
comment on function security.mapping_module_digest_v1(uuid, integer, text) is
  'CF-247 s1959 Engine-V74 A1: digest of one module''s configuration block in a mapping version (security.workflow_requalify_block_v1); equal digests read identically.';
revoke all on function security.mapping_module_digest_v1(uuid, integer, text) from public;

create or replace function security.d74_job_mapping_active_v1(p_provider uuid, p_job uuid, p_module text)
 returns boolean language sql stable security definer set search_path to ''
as $function$
  -- s1959: the job's version holds the same configuration for this module as the module's explicitly active version
  select exists (
    select 1 from pipeline.reader_job_manifests m
     cross join lateral jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) map
     join pipeline.mapping_module_state s on s.provider_id = p_provider and s.module = p_module
     where m.job_id = p_job and map->>'provider_id' = p_provider::text and pg_input_is_valid(map->>'mapping_version', 'integer')
       and ((map->>'mapping_version')::integer = s.active_version
            or security.mapping_module_digest_v1(p_provider, (map->>'mapping_version')::integer, p_module)
               = security.mapping_module_digest_v1(p_provider, s.active_version, p_module)))
$function$;
comment on function security.d74_job_mapping_active_v1(uuid, uuid, text) is
  'CF-247 s1959 Engine-V74 A1/A2: true when the reader job''s mapping version holds the same configuration for the module as its explicitly active version.';
revoke all on function security.d74_job_mapping_active_v1(uuid, uuid, text) from public;

create or replace function security.d74_job_mapping_qualified_v1(p_provider uuid, p_job uuid)
 returns boolean language sql stable security definer set search_path to ''
as $function$
  -- s1959: writable only when, for every module with an explicitly active version, the job read the same configuration (state never decides)
  select exists (select 1 from pipeline.mapping_module_state s where s.provider_id = p_provider)
     and not exists (select 1 from pipeline.mapping_module_state s
                      where s.provider_id = p_provider and not security.d74_job_mapping_active_v1(p_provider, p_job, s.module))
$function$;

-- 3. default dispatch mapping: explicitly active versions only (guarded text edit, exactly one occurrence)
do $edit$
declare v_def text; v_old text; v_new text;
begin
  v_old := $o$      select distinct on (m.provider_id) m.provider_id, m.mapping from pipeline.uni_adapter_mapping_versions m
       where m.provider_id in (select pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) /* s1616 */
                                 from pipeline.evidence_artifacts e left join catalogue.courses c on c.id = e.entity_id where e.id = any (v_ids))
       order by m.provider_id, (m.state in ('qualified', 'active')) desc, m.version desc) z;$o$;
  v_new := $n$      select distinct on (m.provider_id) m.provider_id, m.mapping from pipeline.uni_adapter_mapping_versions m
       where m.provider_id in (select pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) /* s1616 */
                                 from pipeline.evidence_artifacts e left join catalogue.courses c on c.id = e.entity_id where e.id = any (v_ids))
         and exists (select 1 from pipeline.mapping_module_state s where s.provider_id = m.provider_id and s.active_version = m.version)  -- s1959: active only
       order by m.provider_id, m.version desc) z;$n$;
  v_def := pg_get_functiondef('public.svc_ondemand_submit_v1'::regproc);
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
    raise exception 's1959: the default-mapping clause of public.svc_ondemand_submit_v1 is not found exactly once';
  end if;
  execute replace(v_def, v_old, v_new);
end $edit$;

-- read-back
do $rb$
begin
  if position('s1959: active only' in pg_get_functiondef('public.svc_ondemand_submit_v1'::regproc)) = 0 then raise exception 's1959: dispatch edit not applied'; end if;
  if position('state in' in (select prosrc from pg_proc where oid = 'security.d74_job_mapping_qualified_v1(uuid,uuid)'::regprocedure)) > 0 then
    raise exception 's1959: the gate still tests mapping state';
  end if;
end $rb$;
