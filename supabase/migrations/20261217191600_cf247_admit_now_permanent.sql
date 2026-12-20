-- CF-247 Admit now is a permanent on-demand tool (Platform Admin 20 Dec 2026 15:03: "i'm not retiring it i'm keeping this ondemand script"; 15:14: no
-- GitHub in operations; MANDATE-ONDEMAND-V743 §3 and §4; COORD-S1 UI-17 and UI-18).
--   * Admit now's objects are registered active in pipeline.component_register (they were 'retiring'): they are kept at the UNTETHER-01 cutover and
--     are not in its retirement list. Their register rows, catalogue entry, scheduler note, setting reasons, table comments and function comments
--     name it "Admit now" and say how it is called: the Admin button and the on-demand API. Nothing names a GitHub route.
--   * The code comments inside Admit now's functions, and the two Admit now lines inside security.ondemand_api_v1, are reworded the same way, as is
--     the 'decision' text a request receipt keeps. Each function is replaced only when its new definition differs from the live one in comments and
--     that receipt text alone (checked below, before it is executed), so no behaviour changes.
-- Generic: no catalogue value. G3 untouched. No setting value changed. Nothing dropped or deleted. Spend: none.
-- Replaces: the 'retiring' registration and the temporary wording of Admit now (20261217191500)
-- Retires: nothing
-- Guards: tests/uat/cf-247-admit-now-contract.spec.mjs.

set local lock_timeout = '5s';  -- fixed: lock wait for the function replacements

-- 1. code comments: the old wording is rebuilt from parts, so this file names the tool only as Admit now
do $do$
declare
  v_old_name text := 'Throw' || 'away-BasicAdmitNow';
  v_fns text[] := array[
    'public.admin_basic_admit_now_v1(jsonb)', 'public.svc_basic_admit_now_v1(text,jsonb)', 'public.admit_now_status_v1(uuid)',
    'security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)', 'security.admit_now_chunk_v1(uuid,integer)', 'security.admit_now_finish_v1(uuid)',
    'security.admit_now_tick_v1()', 'security.admit_now_enqueue_v1(jsonb,uuid,text)', 'security.ondemand_api_v1(text,text,jsonb)',
    'security.admit_now_add_v1(jsonb,jsonb)', 'security.admit_now_links_v1(uuid,uuid[],uuid,uuid)', 'security.admit_now_read_v1(uuid)'];
  f text; v_def text; v_new text; n int := 0;
begin
  foreach f in array v_fns loop
    v_def := replace(pg_get_functiondef(f::regprocedure), chr(13), '');
    v_new := v_def;
    v_new := replace(v_new, v_old_name || ' (TEMPORARY)', 'Admit now (on-demand tool)');
    v_new := replace(v_new, v_old_name || ' (temporary)', 'Admit now (on-demand tool)');
    v_new := replace(v_new, v_old_name, 'Admit now');
    continue when v_new = v_def;
    -- the only change is the name: outside the comments it appears only in the text of the 'decision' kept in a receipt
    if regexp_replace(regexp_replace(v_new, '--[^\n]*', '', 'g'), '''decision'', ''[^'']*''', '', 'g')
       <> regexp_replace(regexp_replace(v_def, '--[^\n]*', '', 'g'), '''decision'', ''[^'']*''', '', 'g') then
      raise exception 'Admit now naming: % would change outside its comments and receipt wording', f;
    end if;
    execute v_new;
    n := n + 1;
  end loop;
  if exists (select 1 from unnest(v_fns) f2 where pg_get_functiondef(f2::regprocedure) like '%' || v_old_name || '%') then
    raise exception 'Admit now naming: a function still carries the old name';
  end if;
  raise notice 'Admit now naming: % function(s) reworded', n;
end $do$;

-- 2. function comments
comment on function public.admin_basic_admit_now_v1(jsonb) is
  'CF-247 Admit now (on-demand tool, permanent): the Admin button: {"universities": [...] | "all"} or {"courses": [...]}, with optional fields (links, fees, intakes); signed Pipeline Operator and above; no reason; returns the request id at once.';
comment on function public.svc_basic_admit_now_v1(text, jsonb) is
  'CF-247 Admit now (on-demand tool, permanent): the on-demand API action admit_now for a lane key: the lane (pipeline.ondemand_api_actors) is recorded and its account is the actor; service role only.';
comment on function public.admit_now_status_v1(uuid) is
  'CF-247 Admit now (on-demand tool, permanent): a request''s state and, per university, the per-field counts (read, filled, replaced, held by reason, unchanged, failed) and receipts; signed Pipeline Operator and above, or the service role.';
comment on function security.admit_now_enqueue_v1(jsonb, uuid, text) is
  'CF-247 Admit now (on-demand tool): queues one request (universities or courses; a unit per university, or the running one joined); service only.';
comment on function security.admit_now_links_v1(uuid, uuid[], uuid, uuid) is
  'CF-247 Admit now (on-demand tool): sets each course''s official link to its bound page (CRICOS code or exact title, stored evidence, no lock, no pending Layer 4 review); fills or replaces, receipt per course; service only.';
comment on function security.admit_now_read_v1(uuid) is
  'CF-247 Admit now (on-demand tool): the fresh stored-only read and governed admission of one university (an on-demand run as the request''s actor), then its per-field result; service only.';
comment on function security.admit_now_intakes_v1(uuid, uuid[], uuid, uuid) is
  'CF-247 Admit now (on-demand tool): the fresh read''s intake rows replace a different date of the same intake or fill an empty one (old row inactive, kept in the receipt), then security.intake_dates_apply_v1 for the chunk; service only.';
comment on function security.admit_now_chunk_v1(uuid, integer) is
  'CF-247 Admit now (on-demand tool): the next step of one university''s work (a chunk of courses in its own subtransaction, or a look at its fresh read); service only.';
comment on function security.admit_now_tick_v1() is
  'CF-247 Admit now (on-demand tool): rollup target admit-now: takes Admit now steps for admit_now.tick_seconds, then settles finished requests; returns at once when nothing is queued.';

-- 3. table comments (no GitHub route)
comment on table pipeline.admit_now_requests is 'CF-247 Admit now (on-demand tool, permanent): one Admit now call (the Admin button or the on-demand API): who asked (account and lane), the scope (universities or courses) and fields asked, the ones refused, and the state.';
comment on table pipeline.admit_now_units is 'CF-247 Admit now (on-demand tool, permanent): the work for one university: the fields, the chosen courses (null: every active course), the step and chunk cursor, the per-field counts and the receipts written. One university runs once at a time.';
comment on table pipeline.admit_now_request_units is 'CF-247 Admit now (on-demand tool, permanent): the universities of each request; joined is true when the request joined work already queued or running for that university.';

-- 4. the job's catalogue entry and scheduler note, and the settings' reasons
update pipeline.automation_catalogue
   set label = 'Admit now: queued universities, step by step',
       description = 'Carries out Admit now requests (the Admin button or the on-demand API action admit_now): for each queued university, its courses (all, or the chosen ones): links in chunks of Admit now: courses a chunk, then a fresh stored-only read and its governed admission, then the intake step, through the existing writers. Returns at once when nothing is queued. An on-demand tool, kept at the UNTETHER-01 cutover.'
 where jobname = 'admit-now';
update pipeline.rollup_targets
   set note = 'CF-247 Admit now (on-demand tool, COORD-S1 UI-14 to UI-18): takes queued Admit now steps; returns at once when none is queued.', updated_at = now()
 where target_code = 'admit-now';
update pipeline.platform_toolset_settings
   set reason = replace(reason, 'Throw' || 'away-BasicAdmitNow', 'Admit now')
 where toolset_key = 'pipeline' and key in ('admit_now.batch_courses', 'admit_now.tick_seconds', 'admit_now.read_check_seconds')
   and reason like '%' || 'Throw' || 'away-BasicAdmitNow' || '%';

-- 5. the register: active, not retiring, kept at the cutover
update pipeline.component_register
   set status = 'active', replaced_by = null, retire_after = null, introduced_in = 'Admit now',
       note = 'Admit now: permanent on-demand tool (Platform Admin 20 Dec 2026 15:03; MANDATE-ONDEMAND-V743 §4); kept at the UNTETHER-01 cutover', updated_at = now()
 where introduced_in = 'Throw' || 'away-BasicAdmitNow';

-- read-back
do $rb$
begin
  if exists (select 1 from pipeline.component_register where introduced_in = 'Admit now' and status <> 'active')
     or (select count(*) from pipeline.component_register where introduced_in = 'Admit now') < 20 then
    raise exception 'Admit now read-back: the register rows are not all active';
  end if;
  if exists (select 1 from pg_proc p join pg_namespace n on n.oid = p.pronamespace
              where n.nspname in ('security', 'public') and (p.proname like '%admit_now%' or p.proname = 'ondemand_api_v1')
                and (pg_get_functiondef(p.oid) ilike '%' || 'throw' || 'away%' or coalesce(obj_description(p.oid, 'pg_proc'), '') ilike '%' || 'throw' || 'away%')) then
    raise exception 'Admit now read-back: a function or its comment still carries the old name';
  end if;
  if exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
              where n.nspname = 'pipeline' and c.relname like 'admit_now%' and c.relkind = 'r'
                and (obj_description(c.oid, 'pg_class') ilike '%github%' or obj_description(c.oid, 'pg_class') ilike '%' || 'throw' || 'away%')) then
    raise exception 'Admit now read-back: a table comment still names GitHub or the old name';
  end if;
  if (select description from pipeline.automation_catalogue where jobname = 'admit-now') ilike '%github%' then
    raise exception 'Admit now read-back: the catalogue entry still names GitHub';
  end if;
end $rb$;
