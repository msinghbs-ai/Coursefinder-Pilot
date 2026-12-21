-- CF-247 s2121 Engine-ReaderGateMaintenance: a stored course page is read again after its module is switched on, after its rules change, and
-- while a field it prints is only partly held (COORD (S2-COORD) release 105 §1 B1, release 106 §5; with release 104 §2; reported by
-- S3-FIELDCONFIG-2 21 Dec 12:40 and 13:12, S3-FieldConfig-EN 12:02).
--   * Defect (generic): a run after a switch-on reads none of the pages that already hold a value.
--       - The cycle (security.mdg_cycle_start_v1) takes only cohort keys that are ready or dirty; a settled key stays out, and a cohort key whose
--         stored bytes match the last checked hash routes UNCHANGED_EVIDENCE and is never read. The module's switch-on is never compared with
--         the page's last good read, so a page read under the old version keeps the old answer.
--       - The read gate (security.read_needed_v1) returns already_filled_skip when the field holds any value (intakes: one dated row; English:
--         any active row), whatever the page prints beyond it and whatever version last read it.
--   * Fix: security.read_due_v1(course, evidence, route, field) answers whether a read of the stored page is due though the field holds a value:
--       - module_switched_on: the course's university has a switched-on module for the field (fees, intakes, English) and no good read of the
--         same bytes on the route proves, by its job's own manifest, that it read that configuration: the version it sent for the university
--         must be a stored version whose own digest equals the digest it sent, and be the switched-on version or carry the same field block
--         (security.mapping_module_digest_v1, a composite). A missing or malformed version or digest is no proof; no timestamp is used (QA 21 Dec
--         14:47 and 15:31). Job settings_sha256 is not used: it differs per job, so it cannot name a configuration;
--       - build_superseded: the newest good read of the bytes came from a reader build other than the confirmed intended build (s2082);
--       - only the newest good read of the bytes is judged; an older matching read never stands in for it (QA 21 Dec 16:22);
--       - rules_changed: the read's own field rule fingerprint (its D74 proof field sha) is not among today's (security.d74_current_shas_v1:
--         global, country and provider scope), or a reader rule of the university was set or retired after the read's job was submitted;
--       - partly_held: that read printed more than is held: a dated intake on or after today with no active row on that date; a printed term
--         with no date whose term and year match no active dated row (label and year, or the printed day when the term is a day; no date is
--         inferred); or a numeric IELTS band the read prints that no active IELTS row of the course holds (with another test alone, none is).
--         A partly held page is re-checked at most once a setting's hours (read.partial_recheck_hours), so a value the writer refuses is
--         not read every run.
--     A page never read on the route is the caller's own branch (copy_never_read), unchanged here.
--       - security.read_needed_v1 returns reread_due with that reason before its re-check branches; a fully held page read after its module's
--         switch-on is still skipped.
--       - security.mdg_cycle_start_v1 marks a settled fees or intakes key dirty when its bound page is due (as s2112 does for a differing fee),
--         and reads a cohort key routed UNCHANGED_EVIDENCE again from its stored page when it is due (no fetch), in a job of that field only.
--         The join that keeps a differing page out of a second job now compares the page's own field (fees as before, and intakes).
--   * No value is written by this migration; reads go through the governed writers as before. G3 untouched. Nothing dropped or deleted. No
--     catalogue value in code. No job or schedule. One setting (G2).
-- Replaces: the already-filled skip and the unchanged-evidence route for a page whose module was switched on, whose rules changed, or whose field is partly held
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2121-read-after-switch-on-contract.spec.mjs; rolled-back database test supabase/tests/s2121_read_after_switch_on.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
values ('pipeline', 'read.partial_recheck_hours', 'Reads: re-check a partly held course page after',
        'A course page whose last good read printed more than the field holds (a dated intake with no row on that date, English bands where the held row has no components) is read again from its stored copy once its last read is older than this.',
        'number', to_jsonb(24), 1, 720, 'hours', 3814, 'CF-247 s2121 (release 105 §1 B1)', 'Job sizes', 'security.read_due_v1 (s2121)')
on conflict (toolset_key, key) do nothing;

create or replace function security.read_due_v1(p_course uuid, p_evidence uuid, p_route text, p_field text)
returns jsonb
language plpgsql
volatile security definer  -- the fingerprint cache below is transaction-local configuration
set search_path to ''
as $function$
-- CF-247 s2121 (release 105 §1 B1; S3-Build QA 21 Dec 14:47 and 15:31): whether a read of this stored course page is due though its field holds a
-- value. A read counts for the switched-on configuration only on positive proof from its job's own manifest: the version it sent for this
-- university, with that version's own stored digest, is the switched-on version or carries the same field block (security.mapping_module_digest_v1);
-- a missing or malformed version or digest is no proof. Rule changes are judged by the read's own field rule fingerprint (its D74 proof field
-- sha against security.d74_current_shas_v1: global, country and provider scope) and by its job's submission time, never by when its result arrived.
declare e pipeline.evidence_artifacts; c catalogue.courses; v_mod text; v_act int; v_act_dig text; v_on timestamptz;
        v_any timestamptz; v_last timestamptz; v_out jsonb; v_rule timestamptz; v_yr int; v_job_at timestamptz; v_fsha text; v_cur jsonb; v_pyear int;
        v_build text; v_intended jsonb; v_mp jsonb; v_proved boolean;
begin
  select * into e from pipeline.evidence_artifacts where id = p_evidence;
  select * into c from catalogue.courses where id = p_course;
  if e.id is null or c.id is null then return jsonb_build_object('due', false, 'why', 'no_page'); end if;
  -- the newest good read of these bytes on the route, its job's build, submission time and manifest entry for the university; this read alone
  -- is judged (QA 16:22): an older read never stands in for it
  select r.recorded_at, r.output, j.created_at, r.reader_build,
         (select a from jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) a
           where a ->> 'provider_id' = c.provider_id::text limit 1)
    into v_any, v_out, v_job_at, v_build, v_mp
    from pipeline.reader_job_results r join pipeline.reader_jobs j on j.id = r.job_id left join pipeline.reader_job_manifests m on m.job_id = r.job_id
   where r.evidence_id = e.id and r.route = p_route and r.status = 'ok' and r.evidence_sha256 = e.content_hash
   order by r.recorded_at desc, j.created_at desc limit 1;
  if v_any is null then return jsonb_build_object('due', false, 'why', 'never_read'); end if;  -- the caller's own branch (copy_never_read)
  v_last := v_any;
  -- the result must come from the confirmed intended reader build (s2082), whether or not a module is switched on; an older or unrecorded
  -- build is due, and so is every read while no build is confirmed (none_confirmed, setting_differs_from_confirmation: QA HOLD 16:50)
  v_intended := security.reader_build_intended_v1();
  if v_intended ->> 'state' is distinct from 'confirmed' or v_intended ->> 'build' is null then
    return jsonb_build_object('due', true, 'why', 'build_unconfirmed', 'build_state', v_intended ->> 'state', 'read_build', v_build, 'last_read', v_last);
  end if;
  if v_build is null or v_build is distinct from v_intended ->> 'build' then
    return jsonb_build_object('due', true, 'why', 'build_superseded', 'read_build', v_build, 'intended_build', v_intended ->> 'build', 'last_read', v_last);
  end if;
  v_mod := case when p_field in ('fee', 'fees') then 'fees' when p_field in ('intake', 'intakes') then 'intakes' when p_field = 'english' then 'english' end;
  if v_mod is not null then
    select s.active_version into v_act from pipeline.mapping_module_state s
     where s.provider_id = c.provider_id and s.module = v_mod and s.active_version is not null;
  end if;
  if v_act is not null then
    v_act_dig := case when security.workflow_requalify_block_v1(
                             (select v.mapping from pipeline.uni_adapter_mapping_versions v where v.provider_id = c.provider_id and v.version = v_act), v_mod) is not null
                      then security.mapping_module_digest_v1(c.provider_id, v_act, v_mod) end;
    select coalesce(max(h.at), (select s.updated_at from pipeline.mapping_module_state s where s.provider_id = c.provider_id and s.module = v_mod)) into v_on
      from pipeline.mapping_module_activations h where h.provider_id = c.provider_id and h.module = v_mod and h.version = v_act;
    -- positive proof by the newest read's own manifest: the version it sent is a stored version whose own digest equals the digest it sent, and
    -- that version is the switched-on one or carries the same field block (a composite)
    select exists (select 1 from pipeline.uni_adapter_mapping_versions mv
                    where mv.provider_id = c.provider_id and pg_input_is_valid(v_mp ->> 'mapping_version', 'integer') and mv.version = (v_mp ->> 'mapping_version')::int
                      and nullif(v_mp ->> 'mapping_sha256', '') is not null
                      and v_mp ->> 'mapping_sha256' = encode(sha256(convert_to(mv.mapping::text, 'UTF8')), 'hex')
                      and (mv.version = v_act
                           or (v_act_dig is not null and security.workflow_requalify_block_v1(mv.mapping, v_mod) is not null
                               and security.mapping_module_digest_v1(c.provider_id, mv.version, v_mod) = v_act_dig)))
      into v_proved;
    if not coalesce(v_proved, false) then
      return jsonb_build_object('due', true, 'why', 'module_switched_on', 'module', v_mod, 'active_version', v_act, 'active_field_digest', v_act_dig,
                                'read_version', v_mp ->> 'mapping_version', 'switched_on', v_on, 'last_read', v_any);
    end if;
  end if;
  -- rules: the read's own field rule fingerprint against today's (global, country and provider scope), and any rule of the university set or
  -- retired after the read's job was submitted
  if v_mod is not null then
    v_fsha := v_out -> 'd74_proof' -> 'field_shas' ->> v_mod;
    v_pyear := case when pg_input_is_valid(v_out -> 'd74_proof' ->> 'year', 'integer') then (v_out -> 'd74_proof' ->> 'year')::int end;
    if v_fsha is not null and v_pyear is not null then
      -- today's fingerprints are computed once per university and year in a transaction (a cycle asks for every course of a university)
      v_cur := nullif(current_setting('cf.s2121_shas_' || replace(c.provider_id::text, '-', '') || '_' || v_pyear, true), '')::jsonb;
      if v_cur is null then
        v_cur := security.d74_current_shas_v1(c.provider_id, v_pyear);
        perform set_config('cf.s2121_shas_' || replace(c.provider_id::text, '-', '') || '_' || v_pyear, coalesce(v_cur, '{}'::jsonb)::text, true);
      end if;
      if jsonb_typeof(v_cur -> v_mod) = 'array' and not (v_cur -> v_mod) ? v_fsha then
        return jsonb_build_object('due', true, 'why', 'rules_changed', 'field', v_mod, 'read_field_sha', v_fsha, 'last_read', v_last);
      end if;
    end if;
  end if;
  select max(greatest(r.created_at, coalesce(r.retired_at, r.created_at))) into v_rule from pipeline.reader_rules r where r.provider_id = c.provider_id;
  if v_rule > v_job_at then return jsonb_build_object('due', true, 'why', 'rules_changed', 'rules_changed_at', v_rule, 'read_job_submitted', v_job_at, 'last_read', v_last); end if;
  if v_last < now() - make_interval(hours => security.pipeline_num_v1('read.partial_recheck_hours', 24)::int) then
    v_yr := extract(year from (now() at time zone 'Australia/Melbourne'))::int;
    if p_field in ('intake', 'intakes') and exists (
         select 1 from jsonb_array_elements(case when jsonb_typeof(v_out -> 'intakes') = 'array' then v_out -> 'intakes' else '[]'::jsonb end) i
          where case
                  -- a printed date on or after today with no active row on that date
                  when pg_input_is_valid(i ->> 'date', 'date') then (i ->> 'date')::date >= current_date
                       and not exists (select 1 from catalogue.course_intakes x where x.course_id = c.id and x.status = 'active' and x.start_date = (i ->> 'date')::date)
                  -- a printed term with no date: its term and year are matched against the held dated rows (label and year, or the printed day when
                  -- the term is itself a day); a held row with no start date does not count; no date is inferred
                  else pg_input_is_valid(i ->> 'year', 'integer') and (i ->> 'year')::int >= v_yr and nullif(btrim(i ->> 'period'), '') is not null
                       and not exists (select 1 from catalogue.course_intakes x
                                        where x.course_id = c.id and x.status = 'active' and x.start_date is not null and x.intake_year = (i ->> 'year')::int
                                          and (lower(regexp_replace(btrim(x.intake_label), '\s+', ' ', 'g')) = lower(regexp_replace(btrim(i ->> 'period'), '\s+', ' ', 'g'))
                                               or (pg_input_is_valid(i ->> 'period', 'date') and x.start_date = (i ->> 'period')::date)))
                end) then
      return jsonb_build_object('due', true, 'why', 'partly_held', 'field', 'intakes', 'last_read', v_last);
    end if;
    -- English: every numeric IELTS band the read prints must be held on an active IELTS row of the course; with no active IELTS row (another
    -- test alone, or none) the printed bands are not held
    if p_field = 'english' and jsonb_typeof(v_out -> 'ielts' -> 'bands') = 'object'
       and exists (select 1 from jsonb_each(v_out -> 'ielts' -> 'bands') b where jsonb_typeof(b.value) = 'number')
       and not exists (select 1 from catalogue.course_english_requirements x join ref.english_tests t on t.id = x.english_test_id and t.code = 'IELTS'
                        where x.course_id = c.id and x.status = 'active' and x.overall_score is not null
                          and not exists (select 1 from jsonb_each(v_out -> 'ielts' -> 'bands') b
                                           where jsonb_typeof(b.value) = 'number'
                                             and (jsonb_typeof(x.component_scores) is distinct from 'object' or jsonb_typeof(x.component_scores -> b.key) is distinct from 'number'))) then
      return jsonb_build_object('due', true, 'why', 'partly_held', 'field', 'english', 'last_read', v_last);
    end if;
  end if;
  return jsonb_build_object('due', false, 'why', 'held', 'last_read', v_last, 'active_version', v_act);
end $function$;
revoke all on function security.read_due_v1(uuid, uuid, text, text) from public, anon, authenticated;
comment on function security.read_due_v1(uuid, uuid, text, text) is
  'CF-247 s2121 (release 105 §1 B1; QA 21 Dec 14:47 and 15:31): due when no good read of the same bytes proves by its job manifest the switched-on version (or the same field block) with its own digest, when the read''s field rule fingerprint is no longer current or a rule changed after its job was submitted, or (at most once per read.partial_recheck_hours) when that read printed a date, an undated term or an IELTS band that is not held.';

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2121 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2121 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- the read gate
select pg_temp.cf_edit_def('security.read_needed_v1(uuid,text)'::regprocedure, '8d1f279c5c0d81802a61b0b771eccab0',
  array[
$o1$declare e pipeline.evidence_artifacts; c catalogue.courses; fields jsonb;$o1$,
$o2$  if last_ok is null then return jsonb_build_object('decision', 'reread_due', 'why', 'copy_never_read', 'filled', filled, 'course_id', c.id); end if;
$o2$],
  array[
$n1$declare e pipeline.evidence_artifacts; c catalogue.courses; fields jsonb; v_due jsonb;$n1$,
$n2$  if last_ok is null then return jsonb_build_object('decision', 'reread_due', 'why', 'copy_never_read', 'filled', filled, 'course_id', c.id); end if;
  -- CF-247 s2121 (release 105 §1 B1): a held page is read again after its module's switch-on or a rule change, or while a field is partly held
  for f in select jsonb_array_elements_text(fields) loop
    v_due := security.read_due_v1(c.id, e.id, p_route, f);
    if coalesce((v_due ->> 'due')::boolean, false) then
      return jsonb_build_object('decision', 'reread_due', 'why', v_due ->> 'why', 'field', f, 'filled', filled, 'course_id', c.id, 'last_read', last_ok);
    end if;
  end loop;
$n2$]);

-- the cycle
select pg_temp.cf_edit_def('security.mdg_cycle_start_v1(uuid[],text,text,uuid)'::regprocedure, '7757f964fb6b548b252898a0339b7c3d',
  array[
$o1$      and security.fee_canonical_differs_v1(c.id, g.evidence_id);
$o1$,
$o2$      v_differs := v_differs || jsonb_build_array(jsonb_build_object('e', k.evidence_id, 'p', k.provider_id, 'd', 'fees', 'o', true));
    end if;
$o2$,
$o3$where r->>'e' = x->>'e' and (r->>'d' = 'fees' or v_plans->(r->>'p')->'fees' = v_plans->(r->>'p')->'intakes'))),$o3$],
  array[
$n1$      and security.fee_canonical_differs_v1(c.id, g.evidence_id);
  -- CF-247 s2121 (release 105 §1 B1): a settled fees or intakes key whose bound page is due a read (its module was switched on or its rules
  -- changed after the last good read of the same bytes, or the field is partly held) is marked dirty, so it enters this cycle's cohort
  perform security.mdg_completeness_mark_v1(e.entity_type, e.entity_id, e.domain, e.scope_payload, e.country_id, e.target_mask, e.target_mask, 's2121:read_due')
     from pipeline.entity_completeness e
     join catalogue.courses c on c.id = e.entity_id and c.lifecycle_status = 'active'
     join lateral (select g.evidence_id from pipeline.coverage_course_pages g where g.course_id = c.id and g.status = 'bound' and g.evidence_id is not null
                    order by g.bound_at desc nulls last limit 1) g on true
    where e.entity_type = 'course' and e.domain in ('fees', 'intakes') and e.ready_mask = 0 and e.dirty_mask = 0 and e.country_id is not distinct from v_country
      and c.provider_id = any (array(select x.key::uuid from jsonb_each(v_plans) x where jsonb_typeof(x.value -> e.domain) = 'number'))
      and coalesce((security.read_due_v1(c.id, g.evidence_id, 'fields_v1', e.domain) ->> 'due')::boolean, false);
$n1$,
$n2$      v_differs := v_differs || jsonb_build_array(jsonb_build_object('e', k.evidence_id, 'p', k.provider_id, 'd', 'fees', 'o', true));
    end if;
    -- CF-247 s2121 (release 105 §1 B1): unchanged evidence whose page is due a read is read again from its stored page (no fetch), in a job of
    -- this field only, and handed to the governed writer
    if v_route = 'UNCHANGED_EVIDENCE' and k.evidence_id is not null and k.provider_id is not null
       and coalesce((security.read_due_v1(k.entity_id, k.evidence_id, 'fields_v1', k.domain) ->> 'due')::boolean, false) then
      v_route := 'UNCHANGED_EVIDENCE_READ_DUE';
      v_differs := v_differs || jsonb_build_array(jsonb_build_object('e', k.evidence_id, 'p', k.provider_id, 'd', k.domain, 'o', true));
    end if;
$n2$,
$n3$where r->>'e' = x->>'e' and (r->>'d' = x->>'d' or v_plans->(r->>'p')->'fees' = v_plans->(r->>'p')->'intakes'))),$n3$]);

-- read-back
do $rb$
declare a text := pg_get_functiondef('security.read_needed_v1(uuid,text)'::regprocedure);
        b text := pg_get_functiondef('security.mdg_cycle_start_v1(uuid[],text,text,uuid)'::regprocedure);
begin
  if strpos(a, 'security.read_due_v1(c.id, e.id, p_route, f)') = 0 or strpos(a, 'security.read_due_v1') > strpos(a, 'yearly_refresh') then
    raise exception 's2121 read-back: the read gate does not ask read_due_v1 before its re-check branches'; end if;
  if strpos(b, '''s2121:read_due''') = 0 or strpos(b, '''UNCHANGED_EVIDENCE_READ_DUE''') = 0 or strpos(b, '(r->>''d'' = x->>''d'' or') = 0 then
    raise exception 's2121 read-back: the cycle does not read a due page'; end if;
  if not exists (select 1 from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'read.partial_recheck_hours') then
    raise exception 's2121 read-back: the setting is missing'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2121 read-back: build drift is not empty'; end if;
end $rb$;
