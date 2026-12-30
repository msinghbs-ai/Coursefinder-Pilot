-- CF-247 s2344 FeeList-ChangedCopyHeld (approved by name: COORD-S1 release 582 section 3, 31 Dec 2026 06:15, under the Platform Admin's delegation of 26 December for general engine
-- fixes). Database and one edge function (fee-schedule-etl v0.9.45). Generic engine: no university, list, address, amount or value is written here.
--   The fault (S1-Build-3, LANES 31 Dec 2026 05:41): a list switched to the reader container is switched for one stored copy. When the university changes the list, the new copy has other
--   bytes, the read pointer answers PROOF_CHANGED, and today's parser reads the list that was switched away from it: in the preview, the registration and the apply.
--   The change:
--   (1) public.svc_untether_read_route_v1 says so by name: copy_changed true, why COPY_CHANGED and the copy the switch stands on (switched_copy), whatever else changed and also when no
--       reader build is confirmed. Every other answer is as before; a question without a copy is never answered "changed".
--   (2) fee-schedule-etl v0.9.45 asks this before it reads any row, in every mode that reads rows (dry_run, preview_overlay, register_source, apply), and answers
--       FEE_SCHEDULE_COPY_CHANGED with both copies: nothing is read, compared, registered or written. The mode capture still stores the changed copy.
--   (3) the two callers in the database keep that reason: security.brain_fee_schedule_step_v1 and security.monitor_fee_stage_v1 hold the work as FEE_SCHEDULE_COPY_CHANGED, not as a
--       failed reader.
--   The fees that are live stay as they are. How a changed copy is taken is the next change (FeeList-ChangedCopyQualify); the way back to today's parser is the switch's own rollback.
--   Nothing is switched on. No check, proof or writer is loosened.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting, rule row or schedule. No temporary objects. Nothing is admitted by this file. Spend: none.
-- Replaces: public.svc_untether_read_route_v1(text,text,text,text,text,text) (live md5 25e2cafb352903003a22d48bbe260255), the unnamed PROOF_CHANGED of a changed copy, by COPY_CHANGED; in place: security.brain_fee_schedule_step_v1(bigint,text) and security.monitor_fee_stage_v1(pipeline.monitor_refresh_runs,uuid,text), one reason each
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2344-fee-list-changed-copy-held-contract.spec.mjs; rolled-back database test supabase/tests/s2344_fee_list_changed_copy_held.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if md5(pg_get_functiondef('public.svc_untether_read_route_v1(text,text,text,text,text,text)'::regprocedure)) is distinct from '25e2cafb352903003a22d48bbe260255' then
    raise exception 's2344 pre-flight: public.svc_untether_read_route_v1 is not the live definition this change reads'; end if;
  perform set_config('s2344.cron', (select count(*)::text from cron.job where active), true);
end $pre$;

create or replace function public.svc_untether_read_route_v1(p_operation text, p_subject_kind text, p_subject_key text, p_copy_digest text, p_registration text, p_rule_set_version text)
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to ''
as $function$
declare v_build text := security.reader_build_intended_v1() ->> 'build'; v_candidate boolean; v_route text; v_copy text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'; end if;
  select true, p.copy_digest into v_candidate, v_copy from pipeline.untether_read_pointers p where p.operation = p_operation and p.subject_kind = p_subject_kind
     and p.subject_key = p_subject_key and p.route = 'core';
  if v_candidate is not true then return jsonb_build_object('candidate', false, 'route', 'old', 'why', 'NO_CORE_POINTER'); end if;
  -- CF-247 s2344: the subject is switched, for another copy than the one asked about. Said first: whatever else changed, the old reader never reads a changed copy of a switched list
  if p_copy_digest is not null and v_copy is distinct from lower(p_copy_digest) then
    return jsonb_build_object('candidate', true, 'route', 'old', 'reader_build', null, 'image_code', null, 'why', 'COPY_CHANGED', 'copy_changed', true, 'switched_copy', v_copy); end if;
  if v_build is null then return jsonb_build_object('candidate', true, 'route', 'old', 'why', 'NO_CONFIRMED_READER_BUILD'); end if;
  v_route := security.untether_read_route_v1(p_operation, p_subject_kind, p_subject_key, p_copy_digest, p_registration, p_rule_set_version, v_build);
  return jsonb_build_object('candidate', true, 'route', v_route, 'reader_build', case when v_route = 'core' then v_build end,
                            'image_code', case when v_route = 'core' then security.reader_build_image_code_v1() end,  -- CF-247 s2313: the name the container signs for this build
                            'why', case when v_route = 'core' then null else 'PROOF_CHANGED' end);
end
$function$;

do $edit$
declare v_fn regprocedure; v_def text; v_old text; v_new text; x record;
begin
  for x in select * from (values
    ('security.brain_fee_schedule_step_v1(bigint,text)',
     $a$    reason:=case when answer->>'reason'='FEE_SCHEDULE_YEAR_OR_AUDIENCE_UNPROVED' then answer->>'reason'$a$,
     $b$    reason:=case when answer->>'reason' in ('FEE_SCHEDULE_YEAR_OR_AUDIENCE_UNPROVED','FEE_SCHEDULE_COPY_CHANGED') then answer->>'reason'  -- CF-247 s2344: a changed copy of a switched list$b$),
    ('security.monitor_fee_stage_v1(pipeline.monitor_refresh_runs,uuid,text)',
     $a$ if response.status_code is distinct from 200 or response.timed_out or response.error_msg is not null then
   return jsonb_build_object('status','held','reason','Registered schedule reader failed'$a$,
     $b$ -- CF-247 s2344: a changed copy of a switched list is held by its own name, with both copies
 if response.error_msg is null and pg_input_is_valid(response.content,'jsonb') and response.content::jsonb->>'reason'='FEE_SCHEDULE_COPY_CHANGED' then
   return jsonb_build_object('status','held','reason','FEE_SCHEDULE_COPY_CHANGED','detail',jsonb_build_object('request',t.fee_request,'schedule',reg.schedule_key,
     'copy',response.content::jsonb->>'sha256','switched_copy',response.content::jsonb->>'switched_copy')); end if;
 if response.status_code is distinct from 200 or response.timed_out or response.error_msg is not null then
   return jsonb_build_object('status','held','reason','Registered schedule reader failed'$b$)) k(fn, old, new) loop
    v_fn := x.fn::regprocedure; v_def := pg_get_functiondef(v_fn); v_old := x.old; v_new := x.new;
    if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's2344 pre-flight: the line to change is not found exactly once in %', x.fn; end if;
    execute replace(v_def, v_old, v_new);
  end loop;
end $edit$;

do $post$
declare r jsonb; x record;
begin
  -- every pointer that is live answers as it did for its own copy, and by the new name for another copy
  for x in select p.* from pipeline.untether_read_pointers p where p.route = 'core' loop
    r := public.svc_untether_read_route_v1(x.operation, x.subject_kind, x.subject_key, x.copy_digest, x.registration, x.rule_set_version);
    if r ? 'copy_changed' or r->>'route' is distinct from (case when security.reader_build_intended_v1()->>'build' = x.reader_build then 'core' else 'old' end) then
      raise exception 's2344 read-back: % % answers % for its own copy', x.operation, x.subject_key, r; end if;
    r := public.svc_untether_read_route_v1(x.operation, x.subject_kind, x.subject_key, md5(x.copy_digest) || md5(x.subject_key), x.registration, x.rule_set_version);
    if r->>'route' <> 'old' or r->>'why' <> 'COPY_CHANGED' or r->>'switched_copy' is distinct from x.copy_digest then raise exception 's2344 read-back: % % answers % for another copy', x.operation, x.subject_key, r; end if;
  end loop;
  if pg_get_functiondef('security.brain_fee_schedule_step_v1(bigint,text)'::regprocedure) not like '%FEE_SCHEDULE_COPY_CHANGED%'
     or pg_get_functiondef('security.monitor_fee_stage_v1(pipeline.monitor_refresh_runs,uuid,text)'::regprocedure) not like '%FEE_SCHEDULE_COPY_CHANGED%' then raise exception 's2344 read-back: a caller does not keep the reason'; end if;
  if has_function_privilege('anon', 'public.svc_untether_read_route_v1(text,text,text,text,text,text)', 'execute') or has_function_privilege('authenticated', 'public.svc_untether_read_route_v1(text,text,text,text,text,text)', 'execute') then
    raise exception 's2344 read-back: the route answer is open'; end if;
  if (select count(*)::text from cron.job where active) is distinct from current_setting('s2344.cron') then raise exception 's2344 read-back: the active jobs changed'; end if;
end $post$;
