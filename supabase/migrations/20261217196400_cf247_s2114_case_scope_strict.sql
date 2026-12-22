-- CF-247 s2114 Engine-ReaderGateMaintenance: the qualification case scope is strict, one helper for fees, intakes, english and entry
-- (COORD-S1 release 96 §2 and release 97 §3(a) and §6; S3-Build QA-10 on s2106 lines 88-105 and QA-11 on s2110 lines 108-121).
--   * Defect: security.case_evidence_in_scope_v1 filtered inactive courses out before counting bindings, so an inactive sole binding fell through
--     to the stored identity or the official link; and a copy bound to two active courses was in scope when its identity named either.
--   * Fix (one body, so the english and entry case route of s2110 takes the same rule): raw bindings of the copy are counted first, whatever
--     the course's state, and take precedence. A bound copy is in scope only when it is bound to exactly one course, that course is active and
--     of this university, and any stored identity names it; an inactive sole binding, two bindings, or a disagreeing identity refuse, with no
--     fall-through. With no raw binding (release 97 §6, the GOLD2 path): for entry, the registered entry source (genuinely unbound evidence
--     only); else a stored identity (CRICOS, own code, exact unique title) naming exactly one active course, with no binding of the same address
--     (fragment ignored, the wider refusal) to another course; else, with no identity, the exact address bound to exactly one course, that
--     course active, or with no such binding one active official link to the same course page. The own-host and companion checks are unchanged.
--   * Effect: the switch-on re-check reads case scope through the case verdict, so no active reader's switch-on is affected (the rolled-back
--     test re-checks every case of every live passing cases qualification); cases that no longer qualify (UTS v32 intakes case f602f072, two
--     active bindings) are replaced by S3-FieldConfig (FC-11 §4).
-- No mapping, case, qualification or switch is changed by this migration. G3 untouched. Nothing dropped or deleted. No catalogue value in code.
-- Replaces: the s2106 active-only binding count and either-of-two identity rule in the case scope
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2114-case-scope-strict-contract.spec.mjs; rolled-back database test supabase/tests/s2114_case_scope_strict.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definition

do $pin$
begin
  if md5(replace(pg_get_functiondef('security.case_evidence_in_scope_v1(uuid,text,uuid)'::regprocedure), chr(13), '')) <> 'a59692afe88ce9bd78ef144aae59e9c9' then
    raise exception 's2114 pre-check: case_evidence_in_scope_v1 changed since it was read'; end if;
end $pin$;

CREATE OR REPLACE FUNCTION security.case_evidence_in_scope_v1(p_provider uuid, p_field text, p_evidence uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 s2104 (release 93 §1): a qualification case's evidence is in scope when it is a page the read path uses for one course of this
-- university and this field: the university's own page, bound to one of its courses, or tied to exactly one of its active courses by the stored
-- copy's identity (GOLD2 order) or, with no identity, by its address. Another field's companion page alone is not this field's page.
-- CF-247 s2106 (QA-9): a binding counts only for an active course; the stored copy's identity must agree with it, and with no identity the page
-- must be bound to exactly one active course.
-- CF-247 s2110 (release 94 §4(a)): for entry, the university's registered entry source (its exact stored copy, read) is in scope unbound.
-- CF-247 s2114 (releases 96 §2 and 97 §3(a), §6): strict. Raw bindings of this copy are counted first, whatever the course's state, and take
-- precedence: the copy must be bound to exactly one course, that course active and of this university, and any stored identity must name it
-- (an inactive sole binding, two bindings, or an identity that disagrees all refuse, with no fall-through). With no raw binding: the registered
-- entry source (entry only); else a stored identity naming exactly one active course, with no binding of the same address (fragment ignored,
-- so the refusal is the wider one) to another course; else, with no identity, the exact address bound to exactly one course, that course active,
-- or with no such binding one active official link to the same course page.
declare v_url text; v_ident uuid[]; v_tied uuid[]; v_bound uuid[]; v_raw uuid[];  -- CF-247 s2114: v_raw
begin
  select e.source_url into v_url from pipeline.evidence_artifacts e where e.id = p_evidence;
  if v_url is null or security.provider_page_host_v1(p_provider, v_url) is distinct from 'own' then return false; end if;
  -- another field's configured companion page, and not this field's
  if exists (select 1 from (select distinct s.module from pipeline.mapping_module_state s where s.provider_id = p_provider and s.module <> p_field) f
              cross join lateral jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, f.module, 'companion_pages', '[]'::jsonb)) = 'array'
                                                                then security.reader_rule_v1(p_provider, f.module, 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
              where v_url ~ cp)
     and not exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, p_field, 'companion_pages', '[]'::jsonb)) = 'array'
                                                                then security.reader_rule_v1(p_provider, p_field, 'companion_pages', '[]'::jsonb) else '[]'::jsonb end) cp
                      where v_url ~ cp) then
    return false;
  end if;
  -- GOLD2 order: the stored copy's identity (CRICOS, own code, exact title) must name at most one active course of this university
  v_ident := array(select distinct s.course_id from security.stored_copy_identity_v1(p_provider, p_evidence) s
                     join catalogue.courses co on co.id = s.course_id and co.provider_id = p_provider and co.lifecycle_status = 'active');
  if cardinality(v_ident) > 1 then return false; end if;
  -- CF-247 s2114 (96 §2, 97 §6): raw bindings first; any binding takes precedence
  v_raw := array(select distinct g.course_id from pipeline.coverage_course_pages g where g.evidence_id = p_evidence and g.status = 'bound');
  if cardinality(v_raw) > 0 then
    if cardinality(v_raw) <> 1 then return false; end if;
    if not exists (select 1 from catalogue.courses co where co.id = v_raw[1] and co.provider_id = p_provider and co.lifecycle_status = 'active') then return false; end if;
    return cardinality(v_ident) = 0 or v_ident[1] = v_raw[1];
  end if;
  -- no raw binding: for entry, the university's registered entry source (genuinely unbound evidence only)
  if p_field = 'entry' and exists (select 1 from pipeline.entry_matrix_sources s where s.provider_id = p_provider and s.evidence_id = p_evidence and s.status = 'read') then
    return true;
  end if;
  -- GOLD2 path: the identity names exactly one active course, and the same address (fragment ignored) is bound to no other course
  if cardinality(v_ident) = 1 then
    return not exists (select 1 from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e2 on e2.id = g.evidence_id
                        where g.status = 'bound' and g.course_id <> v_ident[1] and split_part(e2.source_url, '#', 1) = split_part(v_url, '#', 1));
  end if;
  -- no identity: the exact address bound to exactly one course, and that course active; with no such binding, one active official link
  v_tied := array(select distinct g.course_id from pipeline.coverage_course_pages g join pipeline.evidence_artifacts e2 on e2.id = g.evidence_id
                   where g.status = 'bound' and e2.source_url = v_url);
  if cardinality(v_tied) > 0 then
    return cardinality(v_tied) = 1
           and exists (select 1 from catalogue.courses co where co.id = v_tied[1] and co.provider_id = p_provider and co.lifecycle_status = 'active');
  end if;
  v_tied := array(select distinct l.course_id from catalogue.course_links l
                    join catalogue.courses co on co.id = l.course_id and co.provider_id = p_provider and co.lifecycle_status = 'active'
                   where l.status = 'active' and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(p_provider, l.url, v_url));
  return cardinality(v_tied) = 1;
end $function$;

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.case_evidence_in_scope_v1(uuid,text,uuid)'::regprocedure);
begin
  if strpos(d, 'v_raw := array(select distinct g.course_id from pipeline.coverage_course_pages g where g.evidence_id = p_evidence and g.status = ''bound'');') = 0
     or strpos(d, 'if cardinality(v_ident) = 1 then return v_ident[1] = any (v_bound); end if;') > 0 then
    raise exception 's2114 read-back: the case scope does not count raw bindings first'; end if;
  if has_function_privilege('authenticated', 'security.case_evidence_in_scope_v1(uuid,text,uuid)', 'execute') then
    raise exception 's2114 read-back: the case scope is open to signed-in users'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2114 read-back: build drift is not empty'; end if;
end $rb$;
