-- CF-247 s1426 (30 Nov 2026, S2-RM-Design; Platform Admin 11:40 and 12:11 AEDT, PC-20261130-NATIVE-GDAM / S2-RM-END-TO-END DW-03.N1; S1-Build
-- shared-function claim accepted 12:30 AEDT, admin #1293 comment 7265916633): the native GDAM Layer 4 decision adapter. A governed decision reaches the
-- existing Layer 4 writer (security.layer4_review_decide_impl, unchanged: its curator and Platform Admin authority, its field dispatch to the domain
-- writers and its pipeline.layer4_decisions audit) only through security.gdam_l4_decision_admit_v1, which adds native identity, provenance and
-- protected supersession:
--   * identity (DW-19.N1 boundary, s1398): no API call (request.jwt claims or role set) is accepted; the function that called the adapter, read from
--     the server's own call stack by security.native_caller_frame_v1 (new, below), must be the registered caller of an enabled native module of layer l4 with domain l4_decision in
--     pipeline.native_intake_modules, a SECURITY DEFINER function in schema security that no client role may execute. The module is taken from that
--     register, never from what the caller states;
--   * provenance: the module, its caller function and the caller's own provenance (rule, evidence) are recorded with the decision in
--     pipeline.admin_control_events (area gdam), with the item, decision, evidence, actor and the writer's result;
--   * manual locks win: an approving decision on a field a person has locked (official URL, English, intakes, tuition) is refused, the lock is
--     kept and is never removed here;
--   * protected supersession: an approving decision on an item that a newer pending item for the same course or provider field replaces is
--     refused; a decided item (approved, edited, rejected, superseded, returned) is never decided again;
--   * the actor is the session actor (auth.uid()) the native module set; the adapter never supplies one.
-- Needs s1398 (pipeline.native_intake_modules). No new table, job, lock or approval; no existing decision is changed.
-- Also: security.native_caller_frame_v1(context, self), the call-stack reader, by the same rule as the s1400 entrypoint.
-- Replaces: nothing
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $g$
begin
  if to_regclass('pipeline.native_intake_modules') is null then
    raise exception 'CF-247 s1426: the native module register (s1398) is not applied';
  end if;
  if md5(pg_get_functiondef('security.layer4_review_decide_impl(uuid,text,text,jsonb)'::regprocedure)) <> '55353f1903c97b268255c8c1e4f5ca6f' then
    raise exception 'CF-247 s1426: security.layer4_review_decide_impl is not the definition this adapter was qualified against (md5 55353f19)';
  end if;
end $g$;

create temporary table s1426_guard on commit drop as
  select (select count(*) from cron.job where active) cron_before, (select count(*) from pipeline.manual_locks) locks_before,
         md5(pg_get_functiondef('security.layer4_review_decide_impl(uuid,text,text,jsonb)'::regprocedure)) writer_md5;

-- The calling function of a native boundary, read from the server call stack (PG_CONTEXT), by the same rule as the DW-19.N1 entrypoint (s1400,
-- Pilot #1802): the caller is the first function frame after the callee's own; statement frames (an assignment, PERFORM, SELECT INTO or EXECUTE,
-- whose quoted text may run over several lines) are skipped; a SQL function frame first is refused (a SQL wrapper is not a module).
-- Measured in rolled-back probes 46337213956 and 46337524686: a simple assignment and RETURN add no frame; PERFORM and SELECT INTO add a
-- single-line 'SQL statement "..."' frame; a call over several lines adds a multi-line statement frame. Residual (as recorded in the DW-19.N1
-- contract): statement text is not escaped by PostgreSQL, so code that can already create SECURITY DEFINER functions in schema security could forge
-- a frame; no client role can call either boundary.
create function security.native_caller_frame_v1(p_ctx text, p_self regprocedure)
returns text language plpgsql stable
set search_path = ''
as $function$
declare l text[] := string_to_array(coalesce(p_ctx, ''), E'\n'); v_self text := p_self::text; v_i int; v_inq boolean := false; v_line text;
begin
  if coalesce(l[1], '') not like ('PL/pgSQL function ' || v_self || ' line % at %') then return null; end if;
  for v_i in 2 .. coalesce(array_length(l, 1), 0) loop
    if v_inq then
      if l[v_i] like '%"' then v_inq := false; end if;
      continue;
    end if;
    if l[v_i] like 'PL/pgSQL function %' or l[v_i] like 'SQL function %' then v_line := l[v_i]; exit; end if;
    if l[v_i] ~ '^(PL/pgSQL assignment|SQL statement|PL/pgSQL expression|SQL expression) "' and l[v_i] !~ '"$' then v_inq := true; end if;
  end loop;
  if v_line is null or v_line not like 'PL/pgSQL function %' then return null; end if;
  return substring(v_line from '^PL/pgSQL function (.+) line [0-9]+ at [A-Za-z ]+$');
end
$function$;
comment on function security.native_caller_frame_v1(text, regprocedure) is
  'CF-247 s1426 (GDAM): the function that called p_self, read from a PG_CONTEXT taken inside p_self. Same rule as the DW-19.N1 entrypoint (s1400): the first function frame after p_self, statement frames skipped; null when it is a SQL function or cannot be read, so the boundary refuses.';
revoke all on function security.native_caller_frame_v1(text, regprocedure) from public, anon, authenticated, service_role;

create function security.gdam_l4_decision_admit_v1(p_review_item_id uuid, p_action text, p_reason text, p_final_value jsonb, p_provenance jsonb)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, pg_temp
as $function$
declare
  m pipeline.native_intake_modules%rowtype;
  v_item pipeline.layer4_review_items%rowtype;
  v_ctx text; v_caller text; v_p regprocedure; v_lock_field text; v_newer uuid; r jsonb;
begin
  -- identity: never from the API; the caller is a registered, enabled native Layer 4 module (server call stack)
  if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then
    raise exception 'NATIVE_REFUSED: a governed Layer 4 decision never comes through the API' using errcode = '42501';
  end if;
  get diagnostics v_ctx = pg_context;
  v_caller := security.native_caller_frame_v1(v_ctx, 'security.gdam_l4_decision_admit_v1(uuid,text,text,jsonb,jsonb)'::regprocedure);
  if v_caller is null then
    raise exception 'NATIVE_REFUSED: the calling module could not be proved from the call stack' using errcode = '42501';
  end if;
  select * into m from pipeline.native_intake_modules x
   where x.layer = 'l4' and x.enabled and 'l4_decision' = any (x.domains) and x.caller_proc = v_caller
   limit 1;
  if not found then
    raise exception 'NATIVE_REFUSED: % is not an enabled native Layer 4 module', coalesce(nullif(v_caller, ''), 'a direct call') using errcode = '42501';
  end if;
  v_p := to_regprocedure(m.caller_proc);
  if v_p is null or (select n.nspname from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid = p.pronamespace where p.oid = v_p) <> 'security'
     or not (select p.prosecdef from pg_catalog.pg_proc p where p.oid = v_p)
     or exists (select 1 from unnest(array['anon', 'authenticated', 'service_role']) rl(n)
                 where exists (select 1 from pg_catalog.pg_roles x where x.rolname = rl.n) and pg_catalog.has_function_privilege(rl.n, v_p, 'execute')) then
    raise exception 'NATIVE_REFUSED: % must be a SECURITY DEFINER function in schema security that no client role may execute', m.caller_proc using errcode = '42501';
  end if;

  select * into v_item from pipeline.layer4_review_items where id = p_review_item_id for update;
  if not found then raise exception 'review item not found'; end if;
  if v_item.status <> 'pending' then
    raise exception 'HELD:DECIDED_FINAL: review item % is already %; a decided item is never decided again', v_item.id, v_item.status;
  end if;
  if p_action in ('approve', 'edit_and_approve') then
    v_lock_field := case v_item.field_code
                      when 'official_course_url' then 'official_url'
                      when 'course_english' then 'english'
                      when 'course_intake' then 'intakes'
                      when 'provider_current_tuition' then 'tuition'
                      when 'provider_current_tuition_validation' then 'tuition' end;
    if v_lock_field is not null and exists (select 1 from pipeline.manual_locks l
                                             where l.entity = v_item.entity_type and l.entity_id = v_item.entity_id and l.field = v_lock_field) then
      raise exception 'HELD:MANUAL_LOCK: % % is locked by a person (%); the lock is kept and the item is not admitted', v_item.entity_type, v_item.entity_id, v_lock_field;
    end if;
    select n.id into v_newer from pipeline.layer4_review_items n
     where n.entity_type = v_item.entity_type and n.entity_id = v_item.entity_id and n.field_code = v_item.field_code
       and n.status = 'pending' and n.id <> v_item.id and n.created_at > v_item.created_at
     order by n.created_at desc limit 1;
    if v_newer is not null then
      raise exception 'HELD:NEWER_ITEM: review item % is replaced by the newer pending item %', v_item.id, v_newer;
    end if;
  end if;
  r := security.layer4_review_decide_impl(p_review_item_id, p_action, p_reason, p_final_value);
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('gdam', 'l4_decision', 'pipeline.layer4_decisions',
          jsonb_build_object('decision_id', r->>'decision_id', 'review_item_id', v_item.id, 'entity_type', v_item.entity_type, 'entity_id', v_item.entity_id,
                             'field_code', v_item.field_code, 'action', p_action, 'status', r->>'status', 'evidence_id', v_item.evidence_id,
                             'route', 'native', 'module', m.module_key, 'caller', m.caller_proc, 'provenance', coalesce(p_provenance, '{}'::jsonb), 'result', r),
          auth.uid());
  return r || jsonb_build_object('provenance_recorded', true, 'module', m.module_key, 'caller', m.caller_proc);
end
$function$;

comment on function security.gdam_l4_decision_admit_v1(uuid,text,text,jsonb,jsonb) is
  'CF-247 s1426 (GDAM DW-03.N1): native Layer 4 decision adapter. Accepts only an enabled native l4 module (pipeline.native_intake_modules, server call stack, never the API), refuses approval over a manual lock or a newer pending item, never re-decides a decided item, calls security.layer4_review_decide_impl unchanged and records the module, caller and provenance in pipeline.admin_control_events (area gdam).';
revoke all on function security.gdam_l4_decision_admit_v1(uuid,text,text,jsonb,jsonb) from public, anon, authenticated, service_role;

do $post$
declare v jsonb := security.consumer_api_check_v1(); g record;
begin
  select * into g from s1426_guard;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
  if (select count(*) from cron.job where active) <> g.cron_before then raise exception 'post-check: active jobs changed'; end if;
  if (select count(*) from pipeline.manual_locks) <> g.locks_before then raise exception 'post-check: manual locks changed'; end if;
  if md5(pg_get_functiondef('security.layer4_review_decide_impl(uuid,text,text,jsonb)'::regprocedure)) <> g.writer_md5 then raise exception 'post-check: the Layer 4 writer changed'; end if;
  if has_function_privilege('service_role', 'security.gdam_l4_decision_admit_v1(uuid,text,text,jsonb,jsonb)', 'execute')
     or has_function_privilege('authenticated', 'security.gdam_l4_decision_admit_v1(uuid,text,text,jsonb,jsonb)', 'execute')
     or has_function_privilege('anon', 'security.gdam_l4_decision_admit_v1(uuid,text,text,jsonb,jsonb)', 'execute') then
    raise exception 'post-check: the GDAM Layer 4 adapter must not be callable by an API role';
  end if;
end $post$;
