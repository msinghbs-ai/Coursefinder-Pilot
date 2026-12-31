-- CF-247 s2341 FeePage-SourceApprovedByQualifiedVersion (COORD-S1 release 575 section 2; author lane S1-Build-2; S1-Build numbers, merges and deploys; named by the Platform Admin on
-- 31 Dec 2026 06:25, release 586 section 1, for the three universities that release names). Database only. Generic engine: no university, address, code, amount or year is written here.
--   A fee is written, and shown on the website and in Zoho, only when its source has an approved row in search.enrichment_source_gates. A fee list gets that row with its first proved receipt; a
--   university's own course pages get it from no route that is still in use. So a university whose page-fee version is qualified and switched on could write nothing (source_not_approved).
--   (1) security.fee_page_source_approve_v1: records that approval for the course-page source of ONE named university, by an explicit call. A preview by default: it writes nothing unless p_apply is
--       true. It needs the Platform Admin's approval reference, S1-Acceptance's PASS, a reason and who calls, and refuses by name when
--         - the university is not active, or its fees module is not switched on;
--         - the version was switched on by the machine (autoswitch), not by a person or by COORD-S1;
--         - the version did not qualify on saved cases, or those cases no longer hold today (security.mapping_case_switch_v1, on the reader build the version qualified on, which must have been confirmed);
--         - the source already has a row: approved (nothing to do) or blocked (never over a blocked row);
--         - the source holds live fees that the caller does not name one by one: approving the source would show them too.
--       The receipt names the version, its qualification, both references, the accepted fees and the way back.
--   (2) security.fee_page_source_approval_reverse_v1: the way back, by receipt. It sets the row to blocked and refreshes the courses, so their fees leave both feeds; nothing is deleted. A blocked row
--       is opened again only by the Platform Admin.
--   Nothing calls either function by itself: no job, no trigger, no worker (execute is taken from every role but the owner). A switch-on or a passed qualification approves nothing.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No setting, no rule row, no temporary objects. No source is approved by this file. Spend: none.
-- Replaces: nothing
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2341-fee-page-source-approval-contract.spec.mjs; rolled-back database test supabase/tests/s2341_fee_page_source_approval.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the new objects

create function security.fee_page_source_approve_v1(p_provider uuid, p_approved_ref text, p_acceptance_ref text, p_reason text, p_actor text, p_accepted_fees uuid[] default '{}'::uuid[], p_apply boolean default false)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2341: the tuition approval of a university's own course-page source, on a named approval and a named acceptance; preview unless p_apply
declare v_ref text := btrim(coalesce(p_approved_ref, '')); v_acc text := btrim(coalesce(p_acceptance_ref, '')); v_reason text := btrim(coalesce(p_reason, '')); v_actor text := btrim(coalesce(p_actor, ''));
        v_ver int; v_by record; q record; v_conf timestamptz; v_case jsonb; v_src uuid; v_status text; v_live uuid[]; v_named uuid[]; v_new int := 0; v_gate_ref text; v_after jsonb; v_event bigint; v_pub jsonb; v_out jsonb;
begin
  if p_provider is null then raise exception 'INVALID_INPUT: name the university' using errcode = '22023'; end if;
  if length(v_ref) < 8 then raise exception 'INVALID_INPUT: the Platform Admin''s approval reference is required' using errcode = '22023'; end if;  -- fixed: a reference of a few words
  if length(v_acc) < 8 then raise exception 'INVALID_INPUT: the reference of S1-Acceptance''s PASS is required' using errcode = '22023'; end if;  -- fixed: a reference of a few words
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if length(v_actor) < 2 then raise exception 'INVALID_INPUT: name who approves' using errcode = '22023'; end if;
  if not exists (select 1 from catalogue.providers p where p.id = p_provider and p.lifecycle_status = 'active') then
    return jsonb_build_object('ok', false, 'applied', false, 'refused', 'UNIVERSITY_NOT_ACTIVE'); end if;

  -- the fees version that is switched on, and who switched it on
  select s.active_version into v_ver from pipeline.mapping_module_state s where s.provider_id = p_provider and s.module = 'fees' for update;
  if v_ver is null then return jsonb_build_object('ok', false, 'applied', false, 'refused', 'FEES_NOT_SWITCHED_ON'); end if;
  select a.id, a.actor, a.actor_label into v_by from pipeline.mapping_module_activations a
   where a.provider_id = p_provider and a.module = 'fees' and a.version = v_ver order by a.at desc, a.id desc limit 1;
  if v_by.id is null or (v_by.actor is null and v_by.actor_label is distinct from 'coordination') then
    return jsonb_build_object('ok', false, 'applied', false, 'refused', 'NOT_SWITCHED_ON_BY_A_PERSON', 'version', v_ver, 'switched_on_by', v_by.actor_label); end if;

  -- qualified on its saved cases, and they still hold
  select x.id, x.reader_build, x.saved_at, x.baseline into q from pipeline.mapping_module_qualifications x
   where x.provider_id = p_provider and x.module = 'fees' and x.version = v_ver order by x.saved_at desc, x.id desc limit 1;
  if q.id is null or q.baseline is distinct from 'cases' then
    return jsonb_build_object('ok', false, 'applied', false, 'refused', 'NOT_QUALIFIED_ON_CASES', 'version', v_ver, 'baseline', q.baseline); end if;
  select c.confirmed_at into v_conf from pipeline.reader_build_confirmations c where c.build = q.reader_build and c.confirmed_at <= q.saved_at order by c.confirmed_at desc limit 1;
  if v_conf is null then return jsonb_build_object('ok', false, 'applied', false, 'refused', 'QUALIFICATION_BUILD_NOT_CONFIRMED', 'version', v_ver, 'reader_build', q.reader_build); end if;
  v_case := security.mapping_case_switch_v1(p_provider, 'fees', v_ver, q.reader_build, v_conf);
  if v_case -> 'applies' is distinct from 'true'::jsonb or v_case ->> 'why' is not null then
    return jsonb_build_object('ok', false, 'applied', false, 'refused', 'QUALIFICATION_NO_LONGER_HOLDS', 'version', v_ver, 'why', v_case ->> 'why'); end if;

  -- the source the page-fee writer names, and its row
  if not exists (select 1 from pipeline.sources s where s.source_type = 'provider_course_page_sweep' and s.provider_id = p_provider and s.status = 'active') then
    return jsonb_build_object('ok', false, 'applied', false, 'refused', 'NO_COURSE_PAGE_SOURCE'); end if;
  v_src := security.coverage_sweep_source(p_provider);
  select g.gate_status into v_status from search.enrichment_source_gates g
   where g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition' and g.source_id = v_src for update;
  if v_status = 'approved' then return jsonb_build_object('ok', true, 'applied', false, 'already_approved', true, 'source_id', v_src); end if;
  if v_status is not null then return jsonb_build_object('ok', false, 'applied', false, 'refused', 'SOURCE_BLOCKED', 'source_id', v_src, 'status', v_status); end if;  -- never over a blocked row

  -- the live fees the approval would also show: each one named, and no other
  v_live := array(select f.id from catalogue.course_fees f where f.source_id = v_src and f.fee_type = 'provider_current_tuition' and f.status = 'active' order by f.id);
  v_named := array(select distinct x from unnest(coalesce(p_accepted_fees, '{}'::uuid[])) x where x is not null order by x);
  if v_live is distinct from v_named then
    return jsonb_build_object('ok', false, 'applied', false, 'refused', 'LIVE_FEES_NOT_NAMED', 'source_id', v_src,
      'live_not_named', array(select x from unnest(v_live) x where x <> all (v_named)), 'named_not_live', array(select x from unnest(v_named) x where x <> all (v_live))); end if;

  v_out := jsonb_build_object('ok', true, 'provider_id', p_provider, 'source_id', v_src, 'version', v_ver, 'qualification', q.id, 'activation', v_by.id, 'accepted_fees', to_jsonb(v_live),
                              'approved_ref', v_ref, 'acceptance_ref', v_acc);
  if p_apply is distinct from true then return v_out || jsonb_build_object('applied', false, 'would_approve', true); end if;

  v_gate_ref := 'CF-247 s2341 FeePage-SourceApprovedByQualifiedVersion; ' || left(v_ref, 200) || '; acceptance: ' || left(v_acc, 200) || '; fees version ' || v_ver || ', qualification ' || q.id;
  insert into search.enrichment_source_gates as g (projection_code, domain_code, source_id, gate_status, approval_ref, approved_at, created_at, updated_at)
  values ('courses', 'provider_current_tuition', v_src, 'approved', v_gate_ref, now(), now(), now())
  on conflict (projection_code, domain_code, source_id) do nothing;
  get diagnostics v_new = row_count;
  select to_jsonb(g) into v_after from search.enrichment_source_gates g where g.projection_code = 'courses' and g.domain_code = 'provider_current_tuition' and g.source_id = v_src;
  if v_new <> 1 then return jsonb_build_object('ok', false, 'applied', false, 'refused', 'SOURCE_ROW_WRITTEN_MEANWHILE', 'source_id', v_src, 'status', v_after ->> 'gate_status'); end if;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('fees', 'page_source_approve', v_src::text,
          v_out || jsonb_build_object('contract', 'fee_page_source_approve_v1', 'reason', v_reason, 'actor', v_actor, 'before', null, 'after', v_after, 'cases', v_case -> 'figures',
                                      'reverse', 'security.fee_page_source_approval_reverse_v1(<this receipt>, reason, actor)'), null)
  returning id into v_event;
  if cardinality(v_live) > 0 then
    v_pub := security.gdam_publish_v1(array(select distinct f.course_id from catalogue.course_fees f where f.id = any (v_live)), 'courses', 'fees'); end if;
  return v_out || jsonb_build_object('applied', true, 'receipt', v_event, 'publish', v_pub);
end $function$;
comment on function security.fee_page_source_approve_v1(uuid, text, text, text, text, uuid[], boolean) is 'CF-247 s2341: records the tuition approval of one university''s course-page source on the Platform Admin''s reference and S1-Acceptance''s PASS, only for a fees version qualified on cases and switched on by a person or COORD-S1; preview unless p_apply; never over a blocked row.';
revoke all on function security.fee_page_source_approve_v1(uuid, text, text, text, text, uuid[], boolean) from public, anon, authenticated, service_role;

create function security.fee_page_source_approval_reverse_v1(p_receipt bigint, p_reason text, p_actor text)
returns jsonb
language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2341: takes back one approval of security.fee_page_source_approve_v1: the row is blocked, the source's courses leave both feeds; nothing is deleted
declare v_reason text := btrim(coalesce(p_reason, '')); v_actor text := btrim(coalesce(p_actor, '')); e record; g search.enrichment_source_gates%rowtype; v_after jsonb; v_event bigint; v_courses uuid[]; v_pub jsonb;
begin
  if length(v_reason) < 8 then raise exception 'INVALID_INPUT: give the reason' using errcode = '22023'; end if;  -- fixed: a reason of a few words
  if length(v_actor) < 2 then raise exception 'INVALID_INPUT: name who takes it back' using errcode = '22023'; end if;
  select x.id, x.detail into e from pipeline.admin_control_events x where x.id = p_receipt and x.area = 'fees' and x.action = 'page_source_approve';
  if e.id is null then return jsonb_build_object('ok', false, 'refused', 'NOT_AN_APPROVAL_RECEIPT'); end if;
  select * into g from search.enrichment_source_gates x where x.projection_code = 'courses' and x.domain_code = 'provider_current_tuition' and x.source_id = (e.detail ->> 'source_id')::uuid for update;
  if g.source_id is null or g.gate_status <> 'approved' or g.approval_ref is distinct from e.detail #>> '{after,approval_ref}' then
    return jsonb_build_object('ok', false, 'refused', 'SOURCE_ROW_CHANGED_SINCE', 'status', g.gate_status); end if;
  update search.enrichment_source_gates x set gate_status = 'blocked', updated_at = now(), approval_ref = x.approval_ref || '; taken back: ' || left(v_reason, 200)
   where x.projection_code = g.projection_code and x.domain_code = g.domain_code and x.source_id = g.source_id returning to_jsonb(x) into v_after;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('fees', 'page_source_approve_reverse', g.source_id::text, jsonb_build_object('contract', 'fee_page_source_approval_reverse_v1', 'reverses', e.id, 'before', to_jsonb(g), 'after', v_after, 'reason', v_reason, 'actor', v_actor), null)
  returning id into v_event;
  v_courses := array(select distinct f.course_id from catalogue.course_fees f where f.source_id = g.source_id and f.fee_type = 'provider_current_tuition' and f.status = 'active');
  if cardinality(v_courses) > 0 then v_pub := security.gdam_publish_v1(v_courses, 'courses', 'fees'); end if;
  return jsonb_build_object('ok', true, 'receipt', v_event, 'reverses', e.id, 'source_id', g.source_id, 'courses', cardinality(v_courses), 'publish', v_pub);
end $function$;
comment on function security.fee_page_source_approval_reverse_v1(bigint, text, text) is 'CF-247 s2341: takes back an approval recorded by security.fee_page_source_approve_v1: the source''s row is set to blocked and its courses are refreshed; nothing is deleted.';
revoke all on function security.fee_page_source_approval_reverse_v1(bigint, text, text) from public, anon, authenticated, service_role;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('function', 'security.fee_page_source_approve_v1', 'Pipeline', 'Fee writing', 'Records the tuition approval of one university''s course-page source, on named references, for a fees version qualified on cases', 'active', '{}'::text[], 's2341', 'COORD-S1 release 575; called by hand only'),
  ('function', 'security.fee_page_source_approval_reverse_v1', 'Pipeline', 'Fee writing', 'Takes such an approval back by its receipt', 'active', '{}'::text[], 's2341', 'COORD-S1 release 575; called by hand only')
on conflict do nothing;

do $post$
declare f text;
begin
  foreach f in array array['security.fee_page_source_approve_v1(uuid,text,text,text,text,uuid[],boolean)', 'security.fee_page_source_approval_reverse_v1(bigint,text,text)'] loop
    if has_function_privilege('anon', f, 'execute') or has_function_privilege('authenticated', f, 'execute') or has_function_privilege('service_role', f, 'execute') then
      raise exception 's2341 read-back: % is open to a role', f; end if;
  end loop;
end $post$;
