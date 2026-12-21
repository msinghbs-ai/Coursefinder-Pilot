-- CF-247 s2122 Engine-EvidenceRefresh: bind a course to the verified stored copy of its own bound address (COORD (S2-COORD) release 107 P0-b,
-- the general form of release 104 §4; lane ENGINE lines S3-FIELDCONFIG-2 Western Sydney 12:40 and 14:31, S3-FieldConfig-AE UTS 14:03 and
-- 14:10, S3-FieldConfig UNSW 14:32).
--   * Defect (generic, admission-blocking): a course bound to a domestic-view copy of its page cannot be moved to the signed international-view
--     copy of the same address. course_page_refind_v1 answers already_proven on the address and keeps the copy; course_page_rebind_v1 takes an
--     address, not a copy, and picks the newest course-scoped copy with any reading; the governed job writers admit only from the bound copy.
--     No function takes an evidence id to bind. Western Sydney: 59 proved 2027 dates on 52 courses wait on this alone.
--   * Fix: security.course_page_bind_copy_v1(course, evidence, reason, lane) binds the course to that one stored copy only when:
--       - the course is bound and the copy is of the same address (never another address; the address is never changed), owned by the course or
--         by its university, stored, and read by fields_v1 on the same bytes;
--       - identity (GOLD2) on the copy: its signed reading prints the course's own CRICOS code (a valid code by the university's reader rule), or
--         security.stored_copy_identity_v1 proves this course from it; a reading that prints another course's code and not the course's own is
--         refused (release 102 §3); and security.course_page_check_v1 passes for the course on the address with that identity;
--       - view: a switched-on module of the university declares a page view (a marker, a type other than none), and the copy's newest signed
--         reading has international_view true;
--       - no lock on the course's link (official_url, course_url), no block on the address, no pending Layer 4 link item for the course.
--     Everything else is refused with its reason. Every answer, bound or refused, is logged in pipeline.admin_control_events (bind_copy,
--     bind_copy_refused) with the lane and reason; a binding is reversible with security.course_page_bind_copy_revert_v1(event, reason), which
--     restores the copy, identity and read state it replaced while the binding is still the one the event set. No value is written: the governed
--     writers admit from the newly bound copy as from any bound copy. No lock and no Layer 4 item is read for change or changed.
-- G3 untouched. Nothing dropped or deleted. No catalogue value in code. No job or schedule. No setting.
-- Replaces: nothing (a new route; course_page_rebind_v1 and course_page_refind_v1 unchanged)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2122-bind-verified-copy-contract.spec.mjs; rolled-back database test supabase/tests/s2122_bind_verified_copy.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the new functions

create or replace function security.course_page_bind_copy_v1(p_course uuid, p_evidence uuid, p_reason text, p_lane text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s2122 (release 107 P0-b, Engine-EvidenceRefresh): bind a course to one verified stored copy of the address it is already bound to
declare c catalogue.courses; g pipeline.coverage_course_pages; e pipeline.evidence_artifacts; o jsonb; v_job uuid; v_build text; v_at timestamptz;
        v_code text; v_basis text; v_chk jsonb; v_mod text; v_pv jsonb; v_why text; v_detail jsonb := '{}'::jsonb; v_event bigint;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if nullif(btrim(p_reason), '') is null or nullif(btrim(p_lane), '') is null then
    raise exception 'INVALID_INPUT: a reason and the lane are required' using errcode = '22023';
  end if;
  loop  -- one pass; each check leaves with its reason
    select * into c from catalogue.courses where id = p_course;
    if c.id is null then v_why := 'unknown_course'; exit; end if;
    select * into g from pipeline.coverage_course_pages where course_id = p_course for update;
    if g.course_id is null or g.status <> 'bound' or nullif(btrim(g.url), '') is null then v_why := 'not_bound'; exit; end if;
    if g.evidence_id is not distinct from p_evidence then v_why := 'already_bound'; exit; end if;
    -- locks, blocks and Layer 4 are respected, never changed
    if exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id and l.field in ('official_url', 'course_url')) then
      v_why := 'locked'; exit; end if;
    if exists (select 1 from pipeline.course_page_blocks b where b.course_id = c.id and b.url = g.url) then v_why := 'blocked'; exit; end if;
    if exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = c.id and i.status = 'pending'
                  and i.field_code in ('official_course_link', 'official_course_url', 'course_link')) then
      v_why := 'layer4_pending'; exit; end if;
    -- the copy: the same address, the course's or its university's, stored, read on the same bytes
    select * into e from pipeline.evidence_artifacts where id = p_evidence;
    if e.id is null or e.storage_path is null then v_why := 'no_stored_copy'; exit; end if;
    if e.source_url is distinct from g.url then v_why := 'other_address'; v_detail := jsonb_build_object('copy_url', e.source_url, 'bound_url', g.url); exit; end if;
    if not (e.entity_id = c.id or (e.entity_id is null and e.metadata ->> 'provider_id' = c.provider_id::text)) then v_why := 'other_owner'; exit; end if;
    select r.output, r.job_id, r.reader_build, r.recorded_at into o, v_job, v_build, v_at from pipeline.reader_job_results r
     where r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
     order by r.recorded_at desc limit 1;
    if o is null then v_why := 'copy_never_read'; exit; end if;
    v_detail := jsonb_build_object('read', jsonb_build_object('job', v_job, 'build', v_build, 'at', v_at));
    -- identity (GOLD2) on the copy
    v_code := upper(nullif(btrim(c.course_code), ''));
    if v_code is not null and security.cricos_code_ok_v1(c.provider_id, v_code)
       and ((jsonb_typeof(o -> 'cricos_codes') = 'array' and (o -> 'cricos_codes') ? v_code) or upper(coalesce(o ->> 'cricos', '')) = v_code) then
      v_basis := 'cricos_code';
    else
      select i.basis into v_basis from security.stored_copy_identity_v1(c.provider_id, e.id) i where i.course_id = c.id limit 1;
    end if;
    if v_basis is distinct from 'cricos_code'
       and exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(o -> 'cricos_codes') = 'array' then o -> 'cricos_codes' else '[]'::jsonb end) x
                    where upper(x) is distinct from v_code) then
      v_why := 'other_code'; v_detail := v_detail || jsonb_build_object('printed', o -> 'cricos_codes'); exit; end if;
    if v_basis is null then v_why := 'identity_unproven'; exit; end if;
    v_chk := security.course_page_check_v1(c.id, g.url, null, v_basis);
    if v_chk ->> 'verdict' is distinct from 'pass' then v_why := 'page_check'; v_detail := v_detail || jsonb_build_object('check', v_chk); exit; end if;
    -- the switched-on module's declared view
    select s.module, v.mapping -> 'page_view' into v_mod, v_pv
      from pipeline.mapping_module_state s
      join pipeline.uni_adapter_mapping_versions v on v.provider_id = s.provider_id and v.version = s.active_version
     where s.provider_id = c.provider_id and s.active_version is not null and s.module in ('intakes', 'fees', 'english')
       and jsonb_typeof(v.mapping -> 'page_view') = 'object' and nullif(btrim(v.mapping -> 'page_view' ->> 'marker'), '') is not null
       and coalesce(v.mapping -> 'page_view' ->> 'type', 'none') not in ('none', 'not_found')
     order by array_position(array['intakes', 'fees', 'english'], s.module) limit 1;
    if v_pv is null then v_why := 'no_declared_view'; exit; end if;
    if o -> 'international_view' is distinct from 'true'::jsonb then
      v_why := 'not_international_view'; v_detail := v_detail || jsonb_build_object('module', v_mod, 'international_view', o -> 'international_view'); exit; end if;
    exit;
  end loop;

  if v_why is not null then
    insert into pipeline.admin_control_events (area, action, target, detail)
    values ('coverage', 'bind_copy_refused', 'course: ' || p_course,
            jsonb_build_object('course_id', p_course, 'evidence_id', p_evidence, 'refused', v_why, 'reason', p_reason, 'lane', p_lane) || v_detail)
    returning id into v_event;
    return jsonb_build_object('bound', false, 'refused', v_why, 'event', v_event, 'course_id', p_course, 'evidence_id', p_evidence) || v_detail;
  end if;

  update pipeline.coverage_course_pages set evidence_id = e.id, identity_basis = v_basis, read_status = 'read', read_at = now()
   where course_id = c.id;
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('coverage', 'bind_copy', 'course: ' || c.id,
          jsonb_build_object('course_id', c.id, 'url', g.url, 'evidence_id', e.id, 'identity_basis', v_basis, 'check_rule', v_chk ->> 'rule', 'module', v_mod,
                             'old', jsonb_build_object('evidence_id', g.evidence_id, 'identity_basis', g.identity_basis, 'read_status', g.read_status, 'read_at', g.read_at),
                             'reason', p_reason, 'lane', p_lane) || v_detail)
  returning id into v_event;
  return jsonb_build_object('bound', true, 'event', v_event, 'course_id', c.id, 'url', g.url, 'evidence_id', e.id, 'old_evidence_id', g.evidence_id,
                            'identity_basis', v_basis, 'module', v_mod) || v_detail;
end $function$;
revoke all on function security.course_page_bind_copy_v1(uuid, uuid, text, text) from public, anon, authenticated;
comment on function security.course_page_bind_copy_v1(uuid, uuid, text, text) is
  'CF-247 s2122 (release 107 P0-b, Engine-EvidenceRefresh): bind a course to one verified stored copy of the address it is already bound to (same address, own CRICOS or stored-copy identity, course_page_check_v1 pass, the declared view read as international); refuses everything else with a reason; logged (bind_copy, bind_copy_refused) and reversible with course_page_bind_copy_revert_v1.';

create or replace function security.course_page_bind_copy_revert_v1(p_event bigint, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s2122: put back what one bind_copy replaced, while the binding is still the one that event set
declare a pipeline.admin_control_events; g pipeline.coverage_course_pages; v_event bigint;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select * into a from pipeline.admin_control_events where id = p_event and area = 'coverage' and action = 'bind_copy';
  if a.id is null then return jsonb_build_object('reverted', false, 'refused', 'no_bind_copy_event'); end if;
  select * into g from pipeline.coverage_course_pages where course_id = (a.detail ->> 'course_id')::uuid for update;
  if g.course_id is null or g.evidence_id::text is distinct from a.detail ->> 'evidence_id' or g.url is distinct from a.detail ->> 'url' then
    return jsonb_build_object('reverted', false, 'refused', 'binding_changed_since', 'course_id', a.detail ->> 'course_id');
  end if;
  update pipeline.coverage_course_pages
     set evidence_id = (a.detail #>> '{old,evidence_id}')::uuid, identity_basis = a.detail #>> '{old,identity_basis}',
         read_status = a.detail #>> '{old,read_status}', read_at = (a.detail #>> '{old,read_at}')::timestamptz
   where course_id = g.course_id;
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('coverage', 'bind_copy_reverted', 'course: ' || g.course_id,
          jsonb_build_object('course_id', g.course_id, 'event', p_event, 'restored', a.detail -> 'old', 'removed_evidence_id', g.evidence_id, 'reason', p_reason))
  returning id into v_event;
  return jsonb_build_object('reverted', true, 'event', v_event, 'course_id', g.course_id, 'evidence_id', a.detail #>> '{old,evidence_id}');
end $function$;
revoke all on function security.course_page_bind_copy_revert_v1(bigint, text) from public, anon, authenticated;
comment on function security.course_page_bind_copy_revert_v1(bigint, text) is
  'CF-247 s2122: reverses one course_page_bind_copy_v1 binding (restores the copy, identity and read state it replaced) while the binding is still the one that event set; logged as bind_copy_reverted.';

-- read-back
do $rb$
begin
  if to_regprocedure('security.course_page_bind_copy_v1(uuid,uuid,text,text)') is null or to_regprocedure('security.course_page_bind_copy_revert_v1(bigint,text)') is null then
    raise exception 's2122 read-back: the bind-copy route is missing'; end if;
  if has_function_privilege('authenticated', 'security.course_page_bind_copy_v1(uuid,uuid,text,text)', 'execute')
     or has_function_privilege('anon', 'security.course_page_bind_copy_v1(uuid,uuid,text,text)', 'execute') then
    raise exception 's2122 read-back: the bind-copy route is open to signed-in users'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2122 read-back: build drift is not empty'; end if;
end $rb$;
