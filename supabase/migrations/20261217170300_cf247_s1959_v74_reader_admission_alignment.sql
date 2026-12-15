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

-- ================= A2 (s1961) =================
-- CF-247 s1961: Engine-V74-ReaderAdmissionAlignment A2 (Platform Admin by name, 15 Dec 2026): the D74 write gate checks the module a writer writes.
-- s1959 (A1) made the gate accept a job only when, for EVERY mapping module of its provider, the job's manifest version is the module's active
-- version or carries the same module block (digest). A fee write was therefore refused when only the provider's English or intake block had moved.
-- A2: security.d74_job_mapping_qualified_v1(provider, job, module) checks the named module only (active version or the same block). A named module
-- needs its own explicitly active pointer: when the provider has none for that module the job is not writable, whatever other modules hold
-- (S3-Release-QA 15 Dec 18:35, missing-pointer fallback). Only a null module keeps the A1 all-module rule. Single-module writers pass their module:
--   d74_fee_batch_v1 -> fees; d74_intake_batch_v1, d74_intake_candidates_v1, admit_intake_candidates_v1 -> intakes; d74_english_batch_v1 -> english.
-- Writers that span modules (deadline, duration, the extra and field candidates, field_check_reader_record_v1) keep the all-module A1 rule.
-- Drafts and qualified-only versions are still never accepted. No catalogue value, setting or consumer object changes.
-- A2 replaces: the all-module gate call in the five single-module writers
-- A2 retires: nothing

do $guard$
declare v text; r record;
begin
  if to_regprocedure('security.d74_job_mapping_active_v1(uuid,uuid,text)') is null then raise exception 's1961: needs s1959 (security.d74_job_mapping_active_v1)'; end if;
  for r in select * from (values
      ('security.d74_fee_batch_v1(uuid,uuid,integer,integer)', '3b1406091b1f70d55f89c531fb4cd6f9'),
      ('security.d74_intake_batch_v1(uuid,uuid,integer,integer)', 'f3f21fa4262f1667d0298e3d55dc63e4'),
      ('security.d74_english_batch_v1(uuid,uuid,integer,integer)', '82e00cb5d7341a876355032de3e59e83'),
      ('security.d74_intake_candidates_v1(integer,integer)', 'b8c78ad8b4f2893dd9c20cf790bc1a89'),
      ('security.admit_intake_candidates_v1(integer,integer)', '72b5d0ddfe17297d45cfa86f446262bb')) x(sig, want) loop
    select md5(regexp_replace(prosrc, '^--[^\n]*(\n|$)', '', 'gn')) into v from pg_proc where oid = r.sig::regprocedure;
    if v is distinct from r.want then raise exception 's1961: % is not the reviewed body (%)', r.sig, v; end if;
  end loop;
end $guard$;

create or replace function security.d74_job_mapping_qualified_v1(p_provider uuid, p_job uuid, p_module text)
 returns boolean language sql stable security definer set search_path to ''
as $function$
  select case
    when p_module is null then security.d74_job_mapping_qualified_v1(p_provider, p_job)
    else exists (select 1 from pipeline.mapping_module_state s where s.provider_id = p_provider and s.module = p_module)
         and security.d74_job_mapping_active_v1(p_provider, p_job, p_module)
  end
$function$;
comment on function security.d74_job_mapping_qualified_v1(uuid, uuid, text) is
  'CF-247 s1961 (A2): the D74 write gate for one mapping module: the job''s manifest version is the module''s active version or carries the same module block; a named module with no active pointer is never writable; only a null module uses the all-module rule of s1959.';
revoke all on function security.d74_job_mapping_qualified_v1(uuid, uuid, text) from public, anon, authenticated;

do $edit$
declare r record; v_src text; v_n int;
begin
  for r in select * from (values
      ('security.d74_fee_batch_v1(uuid,uuid,integer,integer)', 'security.d74_job_mapping_qualified_v1(p_provider,p_job)', 'security.d74_job_mapping_qualified_v1(p_provider,p_job,''fees'')'),
      ('security.d74_intake_batch_v1(uuid,uuid,integer,integer)', 'security.d74_job_mapping_qualified_v1(p_provider,p_job)', 'security.d74_job_mapping_qualified_v1(p_provider,p_job,''intakes'')'),
      ('security.d74_english_batch_v1(uuid,uuid,integer,integer)', 'security.d74_job_mapping_qualified_v1(p_provider,p_job)', 'security.d74_job_mapping_qualified_v1(p_provider,p_job,''english'')'),
      ('security.d74_intake_candidates_v1(integer,integer)', 'security.d74_job_mapping_qualified_v1(uni.pid, cand.jid)', 'security.d74_job_mapping_qualified_v1(uni.pid, cand.jid, ''intakes'')'),
      ('security.admit_intake_candidates_v1(integer,integer)', 'security.d74_job_mapping_qualified_v1(uni.pid, cand.jid)', 'security.d74_job_mapping_qualified_v1(uni.pid, cand.jid, ''intakes'')')) x(sig, old_call, new_call) loop
    v_src := pg_get_functiondef(r.sig::regprocedure);
    v_n := (length(v_src) - length(replace(v_src, r.old_call, ''))) / length(r.old_call);
    if v_n <> 1 then raise exception 's1961: % has the gate call % times, expected once', r.sig, v_n; end if;
    execute replace(v_src, r.old_call, r.new_call);
  end loop;
end $edit$;

do $rb$
declare r record;
begin
  for r in select * from (values
      ('security.d74_fee_batch_v1(uuid,uuid,integer,integer)', '''fees'')'),
      ('security.d74_intake_batch_v1(uuid,uuid,integer,integer)', '''intakes'')'),
      ('security.d74_english_batch_v1(uuid,uuid,integer,integer)', '''english'')'),
      ('security.d74_intake_candidates_v1(integer,integer)', '''intakes'')'),
      ('security.admit_intake_candidates_v1(integer,integer)', '''intakes'')')) x(sig, tail) loop
    if position('d74_job_mapping_qualified_v1(' in (select prosrc from pg_proc where oid = r.sig::regprocedure)) = 0
       or position(r.tail in (select prosrc from pg_proc where oid = r.sig::regprocedure)) = 0 then
      raise exception 's1961 read-back: % does not pass its module', r.sig;
    end if;
  end loop;
end $rb$;

-- ================= A3: re-prepare keys read under a non-active mapping, from stored pages =================
-- Keys in pipeline.admit_ready_items (ready or judged) whose job fails the module gate (A1/A2) can never be written. A3 sends their stored
-- evidence back to the reader under the explicitly active mapping (svc_ondemand_submit_v1 now defaults to it, A1) and holds the stale keys with
-- reason MAPPING_STALE_REPREPARED and the request in settle_detail. Stored copies only: no capture, no paid call. Providers paused in
-- pipeline.engine_provider_controls, or under a D74 write stop for the field and year, are left untouched. Bounded per run by the setting
-- admit.reprepare_per_run (keys). One provider and year per submission, each isolated: a refusal holds nothing and is reported.
-- Run by the existing rollup dispatcher (group A, every 10 minutes); no new cron job.

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
 ('pipeline', 'admit.reprepare_per_run', 'Admission: stale-mapping keys re-prepared per run', 'Keys read under a mapping version that is not the module''s active configuration are sent back to the reader from their stored pages, at most this many per run (0 stops re-preparation).',
  'number', to_jsonb(100), 0, 2000, 'keys', 4060, 'D74 checks', 'security.admit_reprepare_stale_mapping_v1 (s1959 A3)', 'CF-247 s1959 Engine-V74-ReaderAdmissionAlignment A3 (Platform Admin by name, 15 Dec 2026 12:06)'),
 ('pipeline', 'admit.reprepare_retry_minutes', 'Admission: wait before re-offering a refused re-preparation', 'When the reader refuses a re-preparation request, its keys are not offered again for this many minutes, so other providers are not starved.',
  'number', to_jsonb(60), 5, 1440, 'minutes', 4061, 'D74 checks', 'security.admit_reprepare_stale_mapping_v1 (s1959 A3)', 'CF-247 s1959 Engine-V74-ReaderAdmissionAlignment A3 (Platform Admin by name, 15 Dec 2026 12:06)'),
 ('pipeline', 'admit.reprepare_max_attempts', 'Admission: re-preparation attempts per key', 'A key whose stored page could not be sent under its module''s active configuration is tried this many times, then held REPREPARE_EXHAUSTED.',
  'number', to_jsonb(3), 1, 20, 'attempts', 4063, 'D74 checks', 'security.admit_reprepare_stale_mapping_v1 (s1959 A3)', 'CF-247 s1959 Engine-V74-ReaderAdmissionAlignment A3 (S3-Release-QA #2504 follow-up)');

create or replace function security.admit_reprepare_covered_v1(p_provider uuid, p_module text, p_target integer, p_year integer, p_evidence uuid)
 returns text language sql stable security definer set search_path to ''
as $function$
  -- s1959 A3: has this stored page (same evidence id and content hash) been sent to the reader for this reporting year under the module's active
  -- configuration (the active version, or a version with the same module block), and is that job in flight, or done with an ok result for it on
-- the route's current reader build?
  -- 'done' / 'in_flight' / null. Creation time does not matter: the page is the same stored copy. A failed, stopped or refused job, or a finished
  -- job with no ok result for this page, does not count.
  select case when bool_or(j.state = 'done') then 'done' when bool_or(j.state in ('open', 'running')) then 'in_flight' end
    from pipeline.reader_job_manifests m
    join pipeline.reader_jobs j on j.id = m.job_id
    cross join lateral jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) map
    join pipeline.evidence_artifacts e on e.id = p_evidence and e.content_hash is not null  -- an unpinned page (no content hash) is never covered
   where m.route = 'fields_v1' and m.fee_year = p_year
     and map->>'provider_id' = p_provider::text and pg_input_is_valid(map->>'mapping_version', 'integer')
     and ((map->>'mapping_version')::int = p_target
          or security.mapping_module_digest_v1(p_provider, (map->>'mapping_version')::int, p_module) = security.mapping_module_digest_v1(p_provider, p_target, p_module))
     and m.items @> jsonb_build_array(jsonb_build_object('evidence_id', p_evidence::text, 'sha256', e.content_hash))
     and (j.state in ('open', 'running')
          or (j.state = 'done' and exists (select 1 from pipeline.reader_job_item_results r
                                            where r.job_id = m.job_id and r.evidence_id = p_evidence and r.status = 'ok')
              -- a finished read counts only on the route's current reader build (the build the submit route itself reuses on); with no
              -- known build, or an older one, it does not count and the page is sent again (fail closed)
              and j.reader_build is not distinct from (select b.reader_build from pipeline.reader_jobs b
                                                         where b.route = 'fields_v1' and b.slot <> '-' and nullif(b.reader_build, 'unknown') is not null
                                                           and b.items_done > b.items_reused
                                                         order by b.created_at desc limit 1)
              and j.reader_build is not null))
$function$;
comment on function security.admit_reprepare_covered_v1(uuid, text, integer, integer, uuid) is
  'CF-247 s1959 A3: whether a stored page was sent for this year under the module''s active configuration and is in flight or done with an ok result (S3-Release-QA #2504 follow-up: no time window, exact evidence and hash, fee year, job and item outcome).';
revoke all on function security.admit_reprepare_covered_v1(uuid, text, integer, integer, uuid) from public, anon, authenticated;

create or replace function security.admit_reprepare_stale_mapping_v1()
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
-- s1959 A3. A key read under a version that is not its module's active configuration is never written. Per key:
--  * its stored page has no content hash: held EVIDENCE_UNPINNED, nothing is sent (an unpinned page is never re-read or counted as covered);
--  * its page (same evidence id and content hash) was already sent for the same year under the module's active configuration and that job is done
--    with an ok result for it, or in flight: held MAPPING_STALE_SUPERSEDED, nothing is sent;
--  * otherwise its page is sent with the module's active version as an explicit mapping; afterwards the key is held MAPPING_STALE_REPREPARED only
--    if that page is now covered. A key whose page was not dispatched records the attempt and waits admit.reprepare_retry_minutes; after
--    admit.reprepare_max_attempts it is held REPREPARE_EXHAUSTED.
-- Every page actually sent counts as one attempt for its key (S3-Release-QA 19:25 T15), so repeated failures end in REPREPARE_EXHAUSTED; a key
-- is looked at again only admit.reprepare_retry_minutes after a send or a refusal. A key whose module has no active pointer is held
-- NO_ACTIVE_MAPPING with what is left of the run's budget (T16).
-- A key held while its covering job was in flight is looked at again (S3-Release-QA 15 Dec 18:35): when that job finishes done with an ok result
-- the hold becomes final (covered 'done'); when it failed, stopped, was refused or finished with no ok result for the page, the key is reopened
-- (held REPREPARE_PENDING) and goes through the steps above again (it is never left superseded by a job that did not read it).
-- Every update re-checks the key's state under its row lock, so a key settled meanwhile by the writer is never overwritten.
declare v_limit int := greatest(0, security.pipeline_num_v1('admit.reprepare_per_run', 100)::int);
        v_retry interval := make_interval(mins => security.pipeline_num_v1('admit.reprepare_retry_minutes', 60)::int);
        v_max int := greatest(1, security.pipeline_num_v1('admit.reprepare_max_attempts', 3)::int);
        g record; v_res jsonb; v_out jsonb := '[]'::jsonb; v_held int := 0; v_superseded int := 0; v_waiting int := 0; v_exhausted int := 0;
        v_unpinned int := 0; v_final int := 0; v_nopointer int := 0; v_map jsonb; v_cand jsonb; v_err text; v_h int; v_w int;
begin
  if v_limit = 0 then return jsonb_build_object('state', 'off'); end if;
  with src as materialized (
    select i.* from pipeline.admit_ready_items i
     where i.evidence_id is not null and i.job_id is not null
       and (i.state in ('ready', 'judged')
            or (i.state = 'held' and (i.reason = 'REPREPARE_PENDING' or (i.reason in ('MAPPING_STALE_SUPERSEDED', 'MAPPING_STALE_REPREPARED') and i.settle_detail->>'covered' = 'in_flight'))))
  ), jm as materialized (
    select d.provider_id, d.job_id, d.module, security.d74_job_mapping_qualified_v1(d.provider_id, d.job_id, d.module) ok
      from (select distinct s.provider_id, s.job_id,
                   case s.field when 'fees' then 'fees' when 'intakes' then 'intakes' when 'english' then 'english' end module
              from src s) d
  ), cand as (
    select i.id, i.state, i.provider_id, i.reporting_year, i.evidence_id, jm.module,
           coalesce((i.settle_detail->>'reprepare_attempts')::int, 0) attempts,
           exists (select 1 from pipeline.evidence_artifacts e where e.id = i.evidence_id and e.content_hash is not null) pinned
      from src i
      join jm on jm.provider_id = i.provider_id and jm.job_id = i.job_id
             and jm.module is not distinct from (case i.field when 'fees' then 'fees' when 'intakes' then 'intakes' when 'english' then 'english' end)
     where not jm.ok and jm.module is not null
       -- the module's own pointer is part of selection, before the limit (S3-Release-QA 19:25 T16); keys with none are disposed of below
       and exists (select 1 from pipeline.mapping_module_state s where s.provider_id = i.provider_id and s.module = jm.module)
       and not exists (select 1 from catalogue.courses c where c.id = i.course_id and c.lifecycle_status <> 'active')
       and security.engine_pick_ok_v1(i.provider_id)
       and security.d74_write_stop_v1(i.provider_id, i.field, i.reporting_year) is null
       -- wait admit.reprepare_retry_minutes after a refusal and after a send (a send is looked at again only after the wait)
       and greatest(coalesce((i.settle_detail->>'reprepare_refused_at')::timestamptz, '-infinity'),
                    coalesce((i.settle_detail->>'reprepare_sent_at')::timestamptz, '-infinity')) < now() - v_retry
     order by i.updated_at nulls first, i.id
     limit v_limit
  )
  select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'state', c.state, 'provider_id', c.provider_id, 'reporting_year', c.reporting_year,
                                               'evidence_id', c.evidence_id, 'module', c.module, 'target', s.active_version, 'attempts', c.attempts,
                                               'pinned', c.pinned,
                                               'covered', case when c.pinned then security.admit_reprepare_covered_v1(c.provider_id, c.module, s.active_version, c.reporting_year, c.evidence_id) end)), '[]'::jsonb)
    into v_cand
    from cand c join pipeline.mapping_module_state s on s.provider_id = c.provider_id and s.module = c.module;

  -- keys whose module has no explicitly active pointer can never be written or re-prepared: held NO_ACTIVE_MAPPING, using what is left of the
  -- run's budget after the candidates above (one budget; the oldest are held first, so a valid sibling is never starved)
  update pipeline.admit_ready_items i
     set state = 'held', reason = 'NO_ACTIVE_MAPPING', updated_at = now(),
         settle_detail = coalesce(i.settle_detail, '{}'::jsonb) || jsonb_build_object('held_at', now(), 'previous', i.state || '/' || coalesce(i.reason, ''))
   where i.id in (select k.id from pipeline.admit_ready_items k
                   where (k.state in ('ready', 'judged') or (k.state = 'held' and k.reason = 'REPREPARE_PENDING'))
                     and k.evidence_id is not null and k.job_id is not null
                     and not exists (select 1 from pipeline.mapping_module_state s where s.provider_id = k.provider_id and s.module = k.field)
                     and not exists (select 1 from catalogue.courses c where c.id = k.course_id and c.lifecycle_status <> 'active')
                     and security.engine_pick_ok_v1(k.provider_id)
                     and security.d74_write_stop_v1(k.provider_id, k.field, k.reporting_year) is null
                   order by k.updated_at nulls first, k.id
                   limit greatest(0, v_limit - jsonb_array_length(v_cand)))
     and (i.state in ('ready', 'judged') or (i.state = 'held' and i.reason = 'REPREPARE_PENDING'))
     and not exists (select 1 from pipeline.mapping_module_state s where s.provider_id = i.provider_id and s.module = i.field);
  get diagnostics v_nopointer = row_count;

  -- the key's state is re-read under the row lock in every update below (a key settled meanwhile is left alone)
  -- no content hash: hold, nothing sent
  update pipeline.admit_ready_items i
     set state = 'held', reason = 'EVIDENCE_UNPINNED', updated_at = now(),
         settle_detail = coalesce(i.settle_detail, '{}'::jsonb) || jsonb_build_object('held_at', now(), 'previous', i.state || '/' || coalesce(i.reason, ''))
    from jsonb_to_recordset(v_cand) r(id bigint, pinned boolean) where r.id = i.id and not r.pinned and i.state in ('ready', 'judged');
  get diagnostics v_unpinned = row_count;

  -- already sent under the module's active configuration: hold, nothing sent
  update pipeline.admit_ready_items i
     set state = 'held', reason = 'MAPPING_STALE_SUPERSEDED', updated_at = now(),
         settle_detail = coalesce(i.settle_detail, '{}'::jsonb) || jsonb_build_object('superseded_at', now(), 'module', r.module, 'active_version', r.target, 'covered', r.covered)
    from jsonb_to_recordset(v_cand) r(id bigint, module text, target int, covered text) where r.id = i.id and r.covered is not null and (i.state in ('ready', 'judged') or (i.state = 'held' and i.reason = 'REPREPARE_PENDING'));
  get diagnostics v_superseded = row_count;

  -- a hold whose covering job was in flight: final once done; still in flight, looked at again later
  update pipeline.admit_ready_items i
     set updated_at = now(),
         settle_detail = i.settle_detail || case when r.covered = 'done' then jsonb_build_object('covered', 'done', 'covered_done_at', now()) else '{}'::jsonb end
    from jsonb_to_recordset(v_cand) r(id bigint, state text, covered text)
   where r.id = i.id and r.state = 'held' and r.covered is not null and i.state = 'held' and i.reason in ('MAPPING_STALE_SUPERSEDED', 'MAPPING_STALE_REPREPARED')
     and i.settle_detail->>'covered' = 'in_flight';
  get diagnostics v_final = row_count;

  -- attempts used up: hold
  update pipeline.admit_ready_items i
     set state = 'held', reason = 'REPREPARE_EXHAUSTED', updated_at = now(),
         settle_detail = coalesce(i.settle_detail, '{}'::jsonb) || jsonb_build_object('exhausted_at', now(), 'active_version', r.target)
    from jsonb_to_recordset(v_cand) r(id bigint, target int, attempts int, covered text, pinned boolean)
   where r.id = i.id and r.pinned and r.covered is null and r.attempts >= v_max
     and (i.state in ('ready', 'judged') or (i.state = 'held' and (i.reason = 'REPREPARE_PENDING' or (i.reason in ('MAPPING_STALE_SUPERSEDED', 'MAPPING_STALE_REPREPARED') and i.settle_detail->>'covered' = 'in_flight'))));
  get diagnostics v_exhausted = row_count;

  for g in select r.provider_id, r.reporting_year, r.target, r.module, array_agg(r.id order by r.id) ids, array_agg(distinct r.evidence_id) ev
             from jsonb_to_recordset(v_cand) r(id bigint, provider_id uuid, reporting_year int, evidence_id uuid, module text, target int, attempts int, covered text, pinned boolean)
            where r.pinned and r.covered is null and r.attempts < v_max group by r.provider_id, r.reporting_year, r.target, r.module
  loop
    v_res := null; v_err := null;
    begin
      select v.mapping into v_map from pipeline.uni_adapter_mapping_versions v where v.provider_id = g.provider_id and v.version = g.target;
      if v_map is null then raise exception 'active version % of this module has no mapping', g.target; end if;
      v_res := public.svc_ondemand_submit_v1(g.provider_id, 'fields_v1', g.ev, null, jsonb_build_object('by_provider', jsonb_build_object(g.provider_id::text, v_map)),
                 g.reporting_year, format('Engine-V74 A3 (s1959): stored pages re-read under the module''s active mapping v%s; keys read under a non-active version are held', g.target), null, null);
    exception when others then
      v_err := left(sqlerrm, 200);
    end;
    -- the outcome is read from the manifests, not from the response: only a page now covered under the active configuration holds its key
    with k as (
      select i.id, security.admit_reprepare_covered_v1(g.provider_id, g.module, g.target, g.reporting_year, i.evidence_id) cov
        from pipeline.admit_ready_items i where i.id = any (g.ids)
    ), held as (
      update pipeline.admit_ready_items i
         set state = 'held', reason = 'MAPPING_STALE_REPREPARED', updated_at = now(),
             -- every replacement actually sent counts as an attempt (bounded by admit.reprepare_max_attempts, lineage kept in settle_detail)
             settle_detail = coalesce(i.settle_detail, '{}'::jsonb) || jsonb_build_object('reprepared_at', now(), 'active_version', g.target, 'covered', k.cov,
                                                                                         'reprepare_request', v_res, 'reprepare_sent_at', now(),
                                                                                         'reprepare_attempts', coalesce((i.settle_detail->>'reprepare_attempts')::int, 0) + 1,
                                                                                         'reprepare_jobs', coalesce(i.settle_detail->'reprepare_jobs', '[]'::jsonb) || coalesce(v_res->'jobs', '[]'::jsonb))
        from k where k.id = i.id and k.cov is not null
         and (i.state in ('ready', 'judged') or (i.state = 'held' and (i.reason = 'REPREPARE_PENDING' or (i.reason in ('MAPPING_STALE_SUPERSEDED', 'MAPPING_STALE_REPREPARED') and i.settle_detail->>'covered' = 'in_flight'))))
      returning i.id
    ), waiting as (
      update pipeline.admit_ready_items i
         set updated_at = now(),
             -- a reopened hold (its covering job did not read the page) waits as a re-preparation, never as a final supersession
             state = case when i.state = 'held' then 'held' else i.state end,
             reason = case when i.state = 'held' then 'REPREPARE_PENDING' else i.reason end,
             settle_detail = coalesce(i.settle_detail, '{}'::jsonb)
                             || jsonb_build_object('reprepare_refused_at', now(),
                                                   'reprepare_attempts', coalesce((i.settle_detail->>'reprepare_attempts')::int, 0) + 1,
                                                   'covered', null,
                                                   'reprepare_refusal', coalesce(v_err, 'NOT_DISPATCHED: ' || left(coalesce(v_res::text, 'no response'), 160)))
        from k where k.id = i.id and k.cov is null
         and (i.state in ('ready', 'judged') or (i.state = 'held' and (i.reason = 'REPREPARE_PENDING' or (i.reason in ('MAPPING_STALE_SUPERSEDED', 'MAPPING_STALE_REPREPARED') and i.settle_detail->>'covered' = 'in_flight'))))
      returning i.id
    )
    select (select count(*) from held), (select count(*) from waiting) into v_h, v_w;
    v_held := v_held + v_h; v_waiting := v_waiting + v_w;
    v_out := v_out || jsonb_build_object('provider_id', g.provider_id, 'year', g.reporting_year, 'module', g.module, 'version', g.target,
                                         'keys', cardinality(g.ids), 'pages', cardinality(g.ev), 'reprepared', v_h, 'waiting', v_w, 'error', v_err);
  end loop;
  return jsonb_build_object('state', 'done', 'reprepared', v_held, 'superseded', v_superseded, 'waiting', v_waiting, 'exhausted', v_exhausted,
                            'unpinned', v_unpinned, 'in_flight_rechecked', v_final, 'held_no_active_mapping', v_nopointer, 'groups', v_out);
end $function$;
comment on function security.admit_reprepare_stale_mapping_v1() is
  'CF-247 s1959 A3: keys read under a mapping version that is not the module''s active configuration are held (MAPPING_STALE_REPREPARED) and their stored pages re-read under the active mapping; bounded by admit.reprepare_per_run.';
revoke all on function security.admit_reprepare_stale_mapping_v1() from public, anon, authenticated;

insert into pipeline.rollup_targets (target_code, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, max_age, note)
values ('admit-reprepare-stale', 'select security.admit_reprepare_stale_mapping_v1()', md5('select security.admit_reprepare_stale_mapping_v1()'),
        '*/10 * * * *', 'A', 5, true, 'live', 20000, interval '1 hour',
        'CF-247 s1959 A3: stale-mapping keys re-prepared from stored pages under the active mapping (admit.reprepare_per_run).');

do $rb3$
begin
  if not exists (select 1 from pipeline.rollup_targets where target_code = 'admit-reprepare-stale' and call_md5 = md5(call_sql) and enabled) then
    raise exception 's1959 A3 read-back: dispatcher target missing';
  end if;
end $rb3$;

-- ================= D: stranded judged keys (NO_ROW_OFFERED) =================
-- Keys judged NO_ROW_OFFERED before s1955 (Engine-NoDecisionRequeue: "no decision is never judged") were never offered again. D sends them back
-- through the current fast path in bounded batches: a key whose job passes its module gate (A1/A2) returns to ready, where today's rules decide
-- it (a decision, a bounded new offer, or a hold with a reason). A key read under a non-active version is left to A3. A key whose module has no
-- explicitly active pointer (or, for a field with no module, whose provider has none) is held NO_ACTIVE_MAPPING. Keys of inactive courses are held
-- COURSE_INACTIVE first; both steps share one budget per run, and every update re-checks the key under its row lock. Paused providers and D74 write stops are untouched. Bounded by admit.judged_requeue_per_run.
-- Run by the existing rollup dispatcher (group A, every 10 minutes); no new cron job.

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
 ('pipeline', 'admit.judged_requeue_per_run', 'Admission: stranded judged keys offered again per run', 'Keys judged NO_ROW_OFFERED before the no-decision rule are returned to the fast path, at most this many per run (0 stops it).',
  'number', to_jsonb(200), 0, 2000, 'keys', 4062, 'D74 checks', 'security.admit_judged_requeue_v1 (s1959 D)', 'CF-247 s1959 Engine-V74-ReaderAdmissionAlignment D (Platform Admin by name, 15 Dec 2026 12:06)');

create or replace function security.admit_judged_requeue_v1()
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
declare v_limit int := greatest(0, security.pipeline_num_v1('admit.judged_requeue_per_run', 200)::int); v_ready int := 0; v_held int := 0; v_cand jsonb; v_inactive int := 0;
begin
  if v_limit = 0 then return jsonb_build_object('state', 'off'); end if;
  -- a key of a course that is no longer active (retired from the register, withdrawn) is never offered: hold it COURSE_INACTIVE (bounded)
  update pipeline.admit_ready_items i
     set state = 'held', reason = 'COURSE_INACTIVE', updated_at = now(),
         settle_detail = coalesce(i.settle_detail, '{}'::jsonb) || jsonb_build_object('held_at', now(), 'previous', i.state || '/' || coalesce(i.reason, ''))
   where i.id in (select k.id from pipeline.admit_ready_items k join catalogue.courses c on c.id = k.course_id
                   where k.state in ('ready', 'judged') and c.lifecycle_status <> 'active' order by k.id limit v_limit)
     -- re-checked on the locked row: a key settled meanwhile, or a course made active again, is left alone
     and i.state in ('ready', 'judged')
     and exists (select 1 from catalogue.courses c where c.id = i.course_id and c.lifecycle_status <> 'active');
  get diagnostics v_inactive = row_count;
  -- one budget per run: the inactive sweep and the requeue together never exceed admit.judged_requeue_per_run
  v_limit := v_limit - v_inactive;
  if v_limit <= 0 then
    return jsonb_build_object('state', 'done', 'requeued', 0, 'held_no_active_mapping', 0, 'held_course_inactive', v_inactive);
  end if;
  with jm as materialized (
    select d.provider_id, d.job_id, d.module,
           security.d74_job_mapping_qualified_v1(d.provider_id, d.job_id, d.module) ok,
           -- a named module needs its own pointer (A2); a field with no module uses any pointer of the provider
           exists (select 1 from pipeline.mapping_module_state s where s.provider_id = d.provider_id and (d.module is null or s.module = d.module)) has_state
      from (select distinct i.provider_id, i.job_id,
                   case i.field when 'fees' then 'fees' when 'intakes' then 'intakes' when 'english' then 'english' end module
              from pipeline.admit_ready_items i where i.state = 'judged' and i.reason = 'NO_ROW_OFFERED' and i.job_id is not null) d
  )
  select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'ok', c.ok, 'has_state', c.has_state)), '[]'::jsonb) into v_cand
    from (select i.id, jm.ok, jm.has_state
            from pipeline.admit_ready_items i
            join jm on jm.provider_id = i.provider_id and jm.job_id = i.job_id
                   and jm.module is not distinct from (case i.field when 'fees' then 'fees' when 'intakes' then 'intakes' when 'english' then 'english' end)
           where i.state = 'judged' and i.reason = 'NO_ROW_OFFERED' and (jm.ok or not jm.has_state)
             and not exists (select 1 from catalogue.courses c where c.id = i.course_id and c.lifecycle_status <> 'active')
             and security.engine_pick_ok_v1(i.provider_id)
             and security.d74_write_stop_v1(i.provider_id, i.field, i.reporting_year) is null
           order by i.checked_at nulls first, i.id
           limit v_limit) c;
  update pipeline.admit_ready_items i
     set state = 'ready', reason = 'REQUEUED_JUDGED_LEGACY', run_id = null, next_at = now(), updated_at = now(),
         settle_detail = coalesce(i.settle_detail, '{}'::jsonb) || jsonb_build_object('requeued_at', now(), 'previous', 'judged/NO_ROW_OFFERED')
    from jsonb_to_recordset(v_cand) r(id bigint, ok boolean, has_state boolean)
   where r.id = i.id and r.ok and i.state = 'judged' and i.reason = 'NO_ROW_OFFERED'
     and not exists (select 1 from catalogue.courses c where c.id = i.course_id and c.lifecycle_status <> 'active');
  get diagnostics v_ready = row_count;
  update pipeline.admit_ready_items i
     set state = 'held', reason = 'NO_ACTIVE_MAPPING', updated_at = now(),
         settle_detail = coalesce(i.settle_detail, '{}'::jsonb) || jsonb_build_object('held_at', now(), 'previous', 'judged/NO_ROW_OFFERED')
    from jsonb_to_recordset(v_cand) r(id bigint, ok boolean, has_state boolean)
   where r.id = i.id and not r.ok and not r.has_state and i.state = 'judged' and i.reason = 'NO_ROW_OFFERED';
  get diagnostics v_held = row_count;
  return jsonb_build_object('state', 'done', 'requeued', v_ready, 'held_no_active_mapping', v_held, 'held_course_inactive', v_inactive);
end $function$;
comment on function security.admit_judged_requeue_v1() is
  'CF-247 s1959 D: keys judged NO_ROW_OFFERED before the no-decision rule return to the fast path (gate-passing) or are held NO_ACTIVE_MAPPING; stale-mapping keys are left to A3; bounded by admit.judged_requeue_per_run.';
revoke all on function security.admit_judged_requeue_v1() from public, anon, authenticated;

insert into pipeline.rollup_targets (target_code, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, max_age, note)
values ('admit-judged-requeue', 'select security.admit_judged_requeue_v1()', md5('select security.admit_judged_requeue_v1()'),
        '5-59/10 * * * *', 'A', 5, true, 'live', 10000, interval '1 hour',
        'CF-247 s1959 D: stranded judged NO_ROW_OFFERED keys returned to the fast path (admit.judged_requeue_per_run).');

do $rbd$
begin
  if not exists (select 1 from pipeline.rollup_targets where target_code = 'admit-judged-requeue' and call_md5 = md5(call_sql) and enabled) then
    raise exception 's1959 D read-back: dispatcher target missing';
  end if;
end $rbd$;


-- ================= E: bounded, durable presence wake and NO_WRITER_ROW recheck (Engine-BoundedIntakePresenceWake, folded into Engine-V74) =================
-- Acceptance conditions (Platform Admin, P0 decision part D): 1 durable retry state survives re-hold and settlement (columns, not settle_detail);
-- 2 each unchanged key reconsidered once per input revision (presence_input_rev = fingerprint of the course's intakes for the year); 3 no repeated
-- scanning of exhausted keys (row_recheck_count, presence checked marks); 4 bounded selection and work (admit.presence_check_per_run,
-- admit.row_recheck_per_run, admit.row_recheck_max); 5 one key cannot consume the tick (bounded batches in key order, skip locked); 6 and 7 are
-- shown on the disposable copy (admin evidence s1959 E). The existing containment settings (presence_wake_per_run and row_recheck_per_run at 0)
-- keep both steps off until the Platform Admin restores them.

alter table pipeline.admit_ready_items add column if not exists presence_checked_at timestamptz;
alter table pipeline.admit_ready_items add column if not exists presence_input_rev text;
alter table pipeline.admit_ready_items add column if not exists presence_offers integer not null default 0;
alter table pipeline.admit_ready_items add column if not exists row_recheck_count integer not null default 0;
comment on column pipeline.admit_ready_items.presence_checked_at is 'CF-247 s1959 E: when the intake presence step last examined this key.';
comment on column pipeline.admit_ready_items.presence_input_rev is 'CF-247 s1959 E: fingerprint of the course''s intakes for the year when last examined; unchanged means not examined again.';
comment on column pipeline.admit_ready_items.presence_offers is 'CF-247 s1959 E: presence offers made (durable; was settle_detail.presence_offers).';
comment on column pipeline.admit_ready_items.row_recheck_count is 'CF-247 s1959 E: NO_WRITER_ROW rechecks made (durable; was settle_detail.row_recheck).';
create index if not exists admit_ready_items_presence_idx on pipeline.admit_ready_items (presence_checked_at nulls first, id)
  where field = 'intakes' and state in ('not_lacking', 'already_filled');

-- carry the s1957 marks into the durable columns; every key held NO_WRITER_ROW now has already been reclaimed by the s1957 loop, so it counts as rechecked
update pipeline.admit_ready_items set presence_offers = greatest(presence_offers, coalesce((settle_detail->>'presence_offers')::integer, 0))
 where (settle_detail->>'presence_offers') is not null;
update pipeline.admit_ready_items set row_recheck_count = greatest(row_recheck_count, 1)
 where (settle_detail->>'row_recheck') is not null or (state = 'held' and reason = 'NO_WRITER_ROW');

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
 ('pipeline', 'admit.presence_check_per_run', 'Admission: intake keys examined for presence per tick', 'At most this many already-filled or not-lacking intake keys are examined per tick, never examined first, then the longest ago; a key whose course intakes have not changed is not checked again.',
  'number', to_jsonb(200), 0, 5000, 'keys', 4064, 'D74 checks', 'security.admit_ready_tick_v1 presence step (s1959 E)', 'CF-247 s1959 Engine-V74 E (Engine-BoundedIntakePresenceWake)'),
 ('pipeline', 'admit.row_recheck_max', 'Admission: NO_WRITER_ROW rechecks per key', 'A key held NO_WRITER_ROW is offered again at most this many times in its life (counted in a column, so a re-hold does not reset it).',
  'number', to_jsonb(1), 0, 10, 'rechecks', 4065, 'D74 checks', 'security.admit_ready_tick_v1 row recheck step (s1959 E)', 'CF-247 s1959 Engine-V74 E (Engine-BoundedIntakePresenceWake)');

do $edite$
declare v text; v_src text; v_old text := $o$  -- s1957 Engine-IntakePresenceByStart: a dated intake key parked or settled already filled while its own start is not held is offered once more
  with h as (
    select i.id from pipeline.admit_ready_items i
     where i.state in ('not_lacking', 'already_filled') and i.field = 'intakes' and i.reporting_year = v_year and i.course_id is not null
       and coalesce((i.settle_detail->>'presence_offers')::integer, 0) < 1
       and security.admit_key_missing_v1(i.course_id, i.field, i.reporting_year, i.source, i.source_row_id)
     order by i.id limit security.pipeline_num_v1('admit.presence_wake_per_run', 50)::integer
     for update skip locked
  ), u3 as (
    update pipeline.admit_ready_items i set state = 'ready', reason = null, run_id = null, next_at = null, offers = 0, checked_at = now(), updated_at = now(),
           settle_detail = coalesce(i.settle_detail, '{}'::jsonb) || jsonb_build_object('presence_offers', 1, 'earlier_reason', i.reason)
      from h where i.id = h.id returning i.id
  )
  select v_woken + count(*) into v_woken from u3;
  -- s1957: a key held NO_WRITER_ROW (its row was measured on another proof source, or was not yet readable) is offered once more
  with h as (
    select i.id from pipeline.admit_ready_items i
     where i.state = 'held' and i.reason = 'NO_WRITER_ROW' and (i.settle_detail->>'row_recheck') is null
     order by i.id limit security.pipeline_num_v1('admit.row_recheck_per_run', 50)::integer
     for update skip locked
  ), u4 as (
    update pipeline.admit_ready_items i set state = 'ready', reason = null, run_id = null, next_at = null, offers = 0, checked_at = now(), updated_at = now(),
           settle_detail = coalesce(i.settle_detail, '{}'::jsonb) || jsonb_build_object('row_recheck', 1, 'earlier_reason', i.reason)
      from h where i.id = h.id returning i.id
  )
  select v_woken + count(*) into v_woken from u4;$o$; v_new text := $n$  -- s1959 E (Engine-BoundedIntakePresenceWake): bounded and durable. At most admit.presence_check_per_run keys are examined per tick (never
  -- examined first, then the longest ago). A key is checked for a missing start only when its course's intakes for the year changed since it
  -- was last examined (presence_input_rev), so each unchanged key is reconsidered once per input revision; the marks are columns, not the
  -- settlement detail, so a re-hold or settlement cannot reset them. admit.presence_wake_per_run = 0 still stops the whole step.
  with c as (
    select i.id, i.course_id, i.reporting_year, i.source, i.source_row_id, i.presence_input_rev
      from pipeline.admit_ready_items i
     where i.state in ('not_lacking', 'already_filled') and i.field = 'intakes' and i.reporting_year = v_year and i.course_id is not null
       and security.pipeline_num_v1('admit.presence_wake_per_run', 50)::integer > 0
     order by i.presence_checked_at nulls first, i.id
     limit security.pipeline_num_v1('admit.presence_check_per_run', 200)::integer
     for update skip locked
  ), e as (
    select c.*, (select md5(coalesce(string_agg(ci.id::text || ':' || ci.status || ':' || coalesce(ci.start_date::text, '') || ':' || coalesce(ci.campus_id::text, ''), '|' order by ci.id), ''))
                   from catalogue.course_intakes ci where ci.course_id = c.course_id and ci.intake_year = c.reporting_year) rev
      from c
  ), m as (
    select e.id, e.rev,
           (e.rev is distinct from e.presence_input_rev) and security.admit_key_missing_v1(e.course_id, 'intakes', e.reporting_year, e.source, e.source_row_id) missing
      from e
  ), stamp as (
    update pipeline.admit_ready_items i set presence_checked_at = now(), presence_input_rev = m.rev
      from m where i.id = m.id and not m.missing returning i.id
  ), u3 as (
    update pipeline.admit_ready_items i set state = 'ready', reason = null, run_id = null, next_at = null, offers = 0, checked_at = now(), updated_at = now(),
           presence_checked_at = now(), presence_input_rev = m.rev, presence_offers = i.presence_offers + 1,
           settle_detail = coalesce(i.settle_detail, '{}'::jsonb) || jsonb_build_object('presence_offers', i.presence_offers + 1, 'earlier_reason', i.reason)
      from m where i.id = m.id and m.missing returning i.id
  )
  select v_woken + count(*) into v_woken from u3;
  -- s1959 E: a key held NO_WRITER_ROW is offered again at most admit.row_recheck_max times; the count is a column (row_recheck_count), so the
  -- settlement detail being replaced on re-hold can no longer reset it (the s1957 marker defect: the same 26 keys reclaimed every tick)
  with h as (
    select i.id from pipeline.admit_ready_items i
     where i.state = 'held' and i.reason = 'NO_WRITER_ROW' and i.row_recheck_count < security.pipeline_num_v1('admit.row_recheck_max', 1)::integer
     order by i.id limit security.pipeline_num_v1('admit.row_recheck_per_run', 50)::integer
     for update skip locked
  ), u4 as (
    update pipeline.admit_ready_items i set state = 'ready', reason = null, run_id = null, next_at = null, offers = 0, checked_at = now(), updated_at = now(),
           row_recheck_count = i.row_recheck_count + 1,
           settle_detail = coalesce(i.settle_detail, '{}'::jsonb) || jsonb_build_object('row_recheck', i.row_recheck_count + 1, 'earlier_reason', i.reason)
      from h where i.id = h.id returning i.id
  )
  select v_woken + count(*) into v_woken from u4;$n$; v_n int;
begin
  select md5(regexp_replace(prosrc, '^--[^\n]*(\n|$)', '', 'gn')) into v from pg_proc where oid = 'security.admit_ready_tick_v1()'::regprocedure;
  if v is distinct from '044e70a1295bdc8ecabdfb80b250b350' then raise exception 's1959 E: security.admit_ready_tick_v1 is not the reviewed body (%)', v; end if;
  v_src := pg_get_functiondef('security.admit_ready_tick_v1()'::regprocedure);
  v_n := (length(v_src) - length(replace(v_src, v_old, ''))) / length(v_old);
  if v_n <> 1 then raise exception 's1959 E: presence and recheck blocks found % times, expected once', v_n; end if;
  execute replace(v_src, v_old, v_new);
end $edite$;

do $rbe$
declare s text := (select prosrc from pg_proc where oid = 'security.admit_ready_tick_v1()'::regprocedure);
begin
  if position('i.row_recheck_count < security.pipeline_num_v1(''admit.row_recheck_max'', 1)' in s) = 0
     or position('(e.rev is distinct from e.presence_input_rev) and security.admit_key_missing_v1' in s) = 0
     or position('(i.settle_detail->>''row_recheck'') is null' in s) > 0 then
    raise exception 's1959 E read-back: the tick does not carry the durable presence and recheck steps';
  end if;
end $rbe$;

-- ================= F (SQL twin): a quote that prints another year never borrows the target year =================
-- S2-Reader's correction (patch b9917527…, carried by S2-Build-Reader into coverage-sweep/d74-proof.ts, slot 3): a fee or intake quote that prints
-- a year (20xx), but not the target year, is never proved for the target year from another source (the address or the page). The SQL proofs
-- (security.d74_fee_proofs_v2; the borrowed-year branch of security.d74_intake_proofs_v1) take the same rule in this release, so the reader and
-- the write gate agree (the equivalence report shows no difference). Generic: no year, provider or pattern is written in.
create or replace function security.d74_quote_other_year_only_v1(p_quote text, p_year integer)
 returns boolean language sql immutable set search_path to ''
as $function$
  select p_quote is not null and p_quote ~ '(^|[^0-9])20[0-9]{2}([^0-9]|$)' and p_quote !~ ('(^|[^0-9])' || p_year::text || '([^0-9]|$)')
$function$;
comment on function security.d74_quote_other_year_only_v1(text, integer) is
  'CF-247 s1959 F: true when a quote prints a year but not the target year; such a quote never borrows the target year from another source (SQL twin of the reader rule in d74-proof.ts).';

do $editf$
declare r record; v text; v_src text; v_n int;
begin
  for r in select * from (values
      ('security.d74_fee_proofs_v2', '8f0c4a56a5626152eef5f2237237e0ce',
       $o$        or security.d74_year_source_v2(p_provider,p_job,p_year,cfg.year_sources,f.quote,f.source_url,f.printed) is null then 'TARGET_YEAR_UNPROVED'$o$,
       $n$        or security.d74_quote_other_year_only_v1(f.quote,p_year)  -- s1959 F: a quote printing another year never borrows the target year
        or security.d74_year_source_v2(p_provider,p_job,p_year,cfg.year_sources,f.quote,f.source_url,f.printed) is null then 'TARGET_YEAR_UNPROVED'$n$),
      ('security.d74_intake_proofs_v1', 'dc0709ebf7b0c5db5a834b5c5b22bc85',
       $o$             or (security.d74_year_source_v2(p_provider,p_job,p_year,cfg.year_sources-'quote',r.fact->>'quote',r.source_url,r.printed) is not null$o$,
       $n$             or (not security.d74_quote_other_year_only_v1(r.fact->>'quote',p_year)  -- s1959 F: a quote printing another year never borrows the target year
                 and security.d74_year_source_v2(p_provider,p_job,p_year,cfg.year_sources-'quote',r.fact->>'quote',r.source_url,r.printed) is not null$n$)) x(fn, want, old_text, new_text) loop
    select md5(regexp_replace(prosrc, '^--[^\n]*(\n|$)', '', 'gn')), pg_get_functiondef(oid) into v, v_src from pg_proc where proname = split_part(r.fn, '.', 2) and pronamespace = 'security'::regnamespace;
    if v is distinct from r.want then raise exception 's1959 F: % is not the reviewed body (%)', r.fn, v; end if;
    v_n := (length(v_src) - length(replace(v_src, r.old_text, ''))) / length(r.old_text);
    if v_n <> 1 then raise exception 's1959 F: % year check found % times, expected once', r.fn, v_n; end if;
    execute replace(v_src, r.old_text, r.new_text);
  end loop;
end $editf$;

do $rbf$
declare y int := extract(year from now() at time zone 'Australia/Melbourne')::int + 1;  -- fixed: read-back probes use the coming year, not a literal
begin
  if position('d74_quote_other_year_only_v1(f.quote,p_year)' in (select prosrc from pg_proc where proname = 'd74_fee_proofs_v2' and pronamespace = 'security'::regnamespace)) = 0
     or position('not security.d74_quote_other_year_only_v1(r.fact->>''quote'',p_year)' in (select prosrc from pg_proc where proname = 'd74_intake_proofs_v1' and pronamespace = 'security'::regnamespace)) = 0
     or security.d74_quote_other_year_only_v1(format('fee %s: 1', y - 1), y) is not true
     or security.d74_quote_other_year_only_v1(format('fee %s: 1 (%s: 1)', y, y - 1), y) is not false
     or security.d74_quote_other_year_only_v1('fee: 1', y) is not false
     or security.d74_quote_other_year_only_v1(format('code %s1 fee 1', y - 1), y) is not false then
    raise exception 's1959 F read-back failed';
  end if;
end $rbf$;

-- s1959 (Build-Write #2772; COORD-S1 01:41): declare this release's own security.d74_* bodies in pipeline.d74_build_identity, so
-- security.d74_build_drift_v1() is empty after release. The build key is kept (rejudge false): these changes hold more, they do not re-judge
-- finished jobs. The declaration refuses if the drift holds any body this migration did not change, so it never absorbs another change.
do $declare$
declare v_unexpected text;
begin
  select string_agg(fn, ', ' order by fn) into v_unexpected
    from security.d74_build_drift_v1()
   where fn not in ('d74_english_batch_v1(p_provider uuid, p_job uuid, p_year integer, p_limit integer)',
                    'd74_fee_batch_v1(p_provider uuid, p_job uuid, p_year integer, p_limit integer)',
                    'd74_fee_proofs_v2(p_provider uuid, p_job uuid, p_year integer)',
                    'd74_intake_batch_v1(p_provider uuid, p_job uuid, p_year integer, p_limit integer)',
                    'd74_intake_candidates_v1(p_year integer, p_limit integer)',
                    'd74_intake_proofs_v1(p_provider uuid, p_job uuid, p_year integer)',
                    'd74_job_mapping_active_v1(p_provider uuid, p_job uuid, p_module text)',
                    'd74_job_mapping_qualified_v1(p_provider uuid, p_job uuid)',
                    'd74_job_mapping_qualified_v1(p_provider uuid, p_job uuid, p_module text)',
                    'd74_quote_other_year_only_v1(p_quote text, p_year integer)');
  if v_unexpected is not null then raise exception 's1959: build drift holds bodies this release did not change: %', v_unexpected; end if;
  perform security.d74_build_declare_v1('s1959 Engine-V74 release: declares its own security.d74_* bodies (Build-Write #2772); key kept', false);
  if exists (select from security.d74_build_drift_v1()) then raise exception 's1959 read-back: build drift is not empty after the declaration'; end if;
end $declare$;
