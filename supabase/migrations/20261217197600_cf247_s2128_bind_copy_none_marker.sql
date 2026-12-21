-- CF-247 s2128 Engine-EvidenceRefresh: a declared view of type none binds only with a marker, a positive JSON-true audience on every path, and the
-- active version's own digest for none (COORD-S1 release 115 §2 and release 116 item 2, P0; S3-Build QA HOLDs on #2462 at ce635331, 21 Dec 2026
-- 20:18:47).
--   * Defect (generic, in s2124, live since #2462): security.course_page_bind_copy_v1 is looser than release 115 §2:
--       - a module declaring page_view type none with no marker counts as a declared view (QA HOLD 1: dual-panel pages can carry domestic values
--         beside international ones, so `none` needs a marker);
--       - an intakes-only university (none, no fees or English module switched on) binds with no audience proof at all (QA HOLD 2: the neutral
--         exemption);
--       - for `none`, a read whose job sent an earlier version with the same field block and page view stands in for a read under the switched-on
--         version (QA HOLD 3: `none` needs a fresh signed read under the active version's own digest).
--   * Fix, inside the same function (every other check unchanged: binding, locks, blocks, Layer 4, address and declared query, open copy, owner,
--     fenced newest read on the intended build, GOLD2 identity, course_page_check_v1, logging, revert):
--       - `none` is a declared view only with a non-blank marker; `none` with no marker or a blank one is no view (no_declared_view);
--       - the audience-neutral exemption is removed: every bind needs the read's international_view as JSON boolean true (false, missing, null and
--         the string "true" are refused, not_international_view);
--       - for `none`, the read's job must have sent the switched-on version with that version's own digest; the same-block equivalence (s2121) stays
--         for a marker-proved view and a declared query (release 114 §2(b) stands).
-- G3 untouched. Nothing dropped or deleted. No catalogue value in code. No job, schedule or setting.
-- Replaces: the s2124 declared-view selection and audience exemption in security.course_page_bind_copy_v1 (none without a marker, intakes-only neutral exemption, same-block equivalence for none)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2128-bind-copy-none-marker-contract.spec.mjs; rolled-back database test supabase/tests/s2128_bind_copy_none_marker.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

-- the definition replaced is the one s2124 installed
do $pre$
begin
  if md5(pg_get_functiondef('security.course_page_bind_copy_v1(uuid,uuid,text,text)'::regprocedure)) <> '1357868045b70e4262709ed7b896af28' then
    raise exception 's2128 pre-check: security.course_page_bind_copy_v1 is not the s2124 definition this migration replaces'; end if;
end $pre$;

create or replace function security.course_page_bind_copy_v1(p_course uuid, p_evidence uuid, p_reason text, p_lane text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s2122 (release 107 P0-b, Engine-EvidenceRefresh): bind a course to one verified stored copy of the address it is already bound to.
-- s2124 (release 114 §2, release 113 addendum §3): the view a switched-on module declares, whether a marker, a query or none; an earlier version
-- with the same field block and page view counts.
-- s2128 (release 115 §2, release 116 item 2): none only with a marker; JSON true from the read on every path; none reads under the switched-on
-- version's own digest only.
declare c catalogue.courses; g pipeline.coverage_course_pages; e pipeline.evidence_artifacts; o jsonb; v_job uuid; v_build text; v_at timestamptz;
        v_code text; v_basis text; v_chk jsonb; v_mod text; v_pv jsonb; v_ver int; v_bld text; v_why text; v_detail jsonb := '{}'::jsonb;
        v_event bigint; v_mfst boolean; v_kind text; v_q text; v_qurl text; v_addr text := 'same'; v_mp jsonb;
        v_act_dig text;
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
    if exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = c.id and l.field in ('official_url', 'course_url', 'all')) then
      v_why := 'locked'; exit; end if;
    if exists (select 1 from pipeline.course_page_blocks b where b.course_id = c.id and b.url = g.url) then v_why := 'blocked'; exit; end if;
    if exists (select 1 from pipeline.layer4_review_items i where i.entity_type = 'course' and i.entity_id = c.id and i.status = 'pending'
                  and i.field_code in ('official_course_link', 'official_course_url', 'course_link')) then
      v_why := 'layer4_pending'; exit; end if;
    select * into e from pipeline.evidence_artifacts where id = p_evidence;
    if e.id is null or e.storage_path is null or e.content_hash is null then v_why := 'no_stored_copy'; exit; end if;
    -- the switched-on module's declared view (s2124: a marker-proved view first, then a declared query, then none; not_found is no view;
    -- s2128: none only with a non-blank marker, release 115 §2)
    select s.module, s.active_version, v.mapping -> 'page_view',
           case when nullif(btrim(v.mapping -> 'page_view' ->> 'marker'), '') is not null
                     and coalesce(v.mapping -> 'page_view' ->> 'type', 'none') not in ('none', 'not_found') then 'marker'
                when v.mapping -> 'page_view' ->> 'type' = 'query' and nullif(btrim(v.mapping -> 'page_view' ->> 'query'), '') is not null then 'query'
                when coalesce(v.mapping -> 'page_view' ->> 'type', 'none') = 'none' and nullif(btrim(v.mapping -> 'page_view' ->> 'marker'), '') is not null then 'none' end
      into v_mod, v_ver, v_pv, v_kind
      from pipeline.mapping_module_state s
      join pipeline.uni_adapter_mapping_versions v on v.provider_id = s.provider_id and v.version = s.active_version
     where s.provider_id = c.provider_id and s.active_version is not null and s.module in ('intakes', 'fees', 'english')
       and jsonb_typeof(v.mapping -> 'page_view') = 'object'
       and (case when nullif(btrim(v.mapping -> 'page_view' ->> 'marker'), '') is not null
                      and coalesce(v.mapping -> 'page_view' ->> 'type', 'none') not in ('none', 'not_found') then 'marker'
                 when v.mapping -> 'page_view' ->> 'type' = 'query' and nullif(btrim(v.mapping -> 'page_view' ->> 'query'), '') is not null then 'query'
                 when coalesce(v.mapping -> 'page_view' ->> 'type', 'none') = 'none' and nullif(btrim(v.mapping -> 'page_view' ->> 'marker'), '') is not null then 'none' end) is not null
     order by array_position(array['marker', 'query', 'none'],
                case when nullif(btrim(v.mapping -> 'page_view' ->> 'marker'), '') is not null
                          and coalesce(v.mapping -> 'page_view' ->> 'type', 'none') not in ('none', 'not_found') then 'marker'
                     when v.mapping -> 'page_view' ->> 'type' = 'query' and nullif(btrim(v.mapping -> 'page_view' ->> 'query'), '') is not null then 'query'
                     else 'none' end),
              array_position(array['intakes', 'fees', 'english'], s.module)
     limit 1;
    if v_pv is null then v_why := 'no_declared_view'; exit; end if;
    -- the copy: the bound address, or (a declared query) the bound address plus exactly that query; open, owned by the course or its university,
    -- stored (QA HOLD 15:31: ownership by IS TRUE, never a NULL that slips past; an explicit university entity counts, as in s1988)
    if v_kind = 'query' then
      v_q := btrim(v_pv ->> 'query');
      v_qurl := g.url || case when position('?' in g.url) > 0 then '&' else '?' end || v_q;
    end if;
    if e.source_url is not distinct from g.url then v_addr := 'same';
    elsif v_qurl is not null and e.source_url = v_qurl then v_addr := 'declared_query';
    else v_why := 'other_address'; v_detail := jsonb_build_object('copy_url', e.source_url, 'bound_url', g.url, 'declared_query', v_q); exit; end if;
    if e.valid_to is not null and e.valid_to <= now() then v_why := 'closed_copy'; v_detail := jsonb_build_object('valid_to', e.valid_to); exit; end if;
    if (e.entity_id = c.id or e.entity_id = c.provider_id
        or (e.entity_id is null and pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = c.provider_id)) is not true then
      v_why := 'other_owner'; exit; end if;
    -- the newest signed (fenced) fields_v1 read of these bytes, over every reader version of the bytes (s1574), is selected first; it must then be
    -- on the intended reader build, and its job must have sent a stored version of the university with that version's own digest, which is the
    -- switched-on version or carries the same field block of the module and the same page view (s2121's equivalence; s2124). An older matching
    -- read never stands in for it (QA HOLD 16:22). For none the job must have sent the switched-on version itself (s2128, QA HOLD 3 on #2462)
    v_bld := security.reader_build_intended_v1() ->> 'build';
    select r.output, r.job_id, r.reader_build, r.recorded_at,
           (select a from jsonb_array_elements(case when jsonb_typeof(m.mappings) = 'array' then m.mappings else '[]'::jsonb end) a
             where a ->> 'provider_id' = c.provider_id::text limit 1)
      into o, v_job, v_build, v_at, v_mp
      from pipeline.reader_job_results r
      left join pipeline.reader_job_manifests m on m.job_id = r.job_id
     where r.evidence_id = e.id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
       and exists (select 1 from pipeline.reader_job_items i where i.evidence_id = r.evidence_id and i.route = r.route
                     and i.result_reader_version = r.reader_version and i.fenced
                     and i.job_id = r.job_id)  -- QA HOLD 16:50: fenced by the job that stored this result, never by another job's reused item
     order by r.recorded_at desc limit 1;
    v_act_dig := case when security.workflow_requalify_block_v1(
                             (select v.mapping from pipeline.uni_adapter_mapping_versions v where v.provider_id = c.provider_id and v.version = v_ver), v_mod) is not null
                      then security.mapping_module_digest_v1(c.provider_id, v_ver, v_mod) end;
    select exists (select 1 from pipeline.uni_adapter_mapping_versions mv
                    where mv.provider_id = c.provider_id and pg_input_is_valid(v_mp ->> 'mapping_version', 'integer')
                      and mv.version = (v_mp ->> 'mapping_version')::int
                      and nullif(v_mp ->> 'mapping_sha256', '') is not null
                      and v_mp ->> 'mapping_sha256' = encode(sha256(convert_to(mv.mapping::text, 'UTF8')), 'hex')
                      and (mv.version = v_ver
                           or (v_kind <> 'none' and v_act_dig is not null and security.workflow_requalify_block_v1(mv.mapping, v_mod) is not null
                               and security.mapping_module_digest_v1(c.provider_id, mv.version, v_mod) = v_act_dig
                               and mv.mapping -> 'page_view' is not distinct from v_pv)))
      into v_mfst;
    if o is null or v_build is distinct from v_bld or not coalesce(v_mfst, false) then
      v_why := 'no_read_under_declared_view';
      v_detail := jsonb_build_object('module', v_mod, 'version', v_ver, 'view', v_kind, 'build', v_bld, 'newest_read',
                                     jsonb_build_object('job', v_job, 'build', v_build, 'at', v_at, 'read_version', v_mp ->> 'mapping_version',
                                                        'declared_view_version', coalesce(v_mfst, false))); exit; end if;
    v_detail := jsonb_build_object('read', jsonb_build_object('job', v_job, 'build', v_build, 'at', v_at, 'read_version', v_mp ->> 'mapping_version'),
                                   'module', v_mod, 'version', v_ver, 'view', v_kind, 'address', v_addr);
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
    -- the read found the international view (JSON boolean true), on every path (s2128: no audience-neutral exemption, QA HOLD 2 on #2462)
    if o -> 'international_view' is distinct from 'true'::jsonb then
      v_why := 'not_international_view'; v_detail := v_detail || jsonb_build_object('international_view', o -> 'international_view'); exit; end if;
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
  'CF-247 s2122, s2124, s2128 (release 107 P0-b, 114 §2, 115 §2, 116 item 2; Engine-EvidenceRefresh): bind a course to one verified stored copy of the address it is already bound to (the bound address, or that address plus the switched-on module''s declared view query), under a declared view (a marker, a declared query, or none with a non-blank marker), with own CRICOS or stored-copy identity, a course_page_check_v1 pass, and a newest signed fenced read on the intended build under the switched-on version (for a marker or query view also one with the same field block and page view; for none only the switched-on version''s own digest) that reports international_view as JSON true; refuses everything else with a reason; logged (bind_copy, bind_copy_refused) and reversible with course_page_bind_copy_revert_v1.';

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.course_page_bind_copy_v1(uuid,uuid,text,text)'::regprocedure);
begin
  if position('v_addr := ''declared_query''' in d) = 0 or position('v_neutral' in d) > 0
     or position('or (v_kind <> ''none'' and v_act_dig is not null' in d) = 0
     or position('= ''none'' and nullif(btrim(v.mapping -> ''page_view'' ->> ''marker''), '''') is not null then ''none'' end' in d) = 0
     or position('if o -> ''international_view'' is distinct from ''true''::jsonb then' in d) = 0 then
    raise exception 's2128 read-back: the declared-view gate is not the new definition'; end if;
  if has_function_privilege('authenticated', 'security.course_page_bind_copy_v1(uuid,uuid,text,text)', 'execute')
     or has_function_privilege('anon', 'security.course_page_bind_copy_v1(uuid,uuid,text,text)', 'execute') then
    raise exception 's2128 read-back: the bind-copy route is open to signed-in users'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2128 read-back: build drift is not empty'; end if;
end $rb$;
