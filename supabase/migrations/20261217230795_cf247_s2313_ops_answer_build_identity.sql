-- CF-247 s2313 OpsAnswer-BuildIdentity (approved by COORD-S1, release 502 §1, under the Platform Admin's delegation of 26 December; author lane S1-Build-3).
-- Generic engine: no country, university, address, course, build or code.
--   The reader container signs every /ops-v1 answer with its own image code (a hash of its reader files, 16 hex characters); the platform confirms a reader build (the first 12 characters of the
--   deployed commit). The three callers compared one with the other, so every signed answer was refused (BUILD_NOT_CONFIRMED, FEE_OPERATION_BUILD_MISMATCH). Now a confirmation also holds the image
--   code of the build it confirms, and an answer is that build's when it names the build itself or that recorded code. Any other value, or no recorded code: refused, as today.
--   * pipeline.reader_build_confirmations.image_code (new column, empty): the code the deploy run reports as "Expected image code". The gateway already serves a container only when it reports it;
--   * security.reader_build_image_code_set_v1: records it on the open confirmation of the named build, with the deploy run as evidence, and logs it. Run once after each confirm;
--   * security.reader_build_image_code_v1: the code of the confirmed intended build, or null;
--   * public.svc_untether_op_requests_v1 and svc_untether_read_route_v1 hand it to the two edge callers; public.svc_untether_op_answer_store_v1 checks it again, and stores under the confirmed build.
--   A new confirmation starts with no code, so answers of a new build are refused until its own code is recorded. No value is set here.
-- Consumer API: untouched (G3). No new table, job, schedule or setting. Nothing dropped or deleted. No temporary objects. Spend: none. No live row is changed by this migration.
-- Replaces: public.svc_untether_op_requests_v1, public.svc_untether_read_route_v1, public.svc_untether_op_answer_store_v1, each edited in place (one place each); every other line is the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2313-ops-answer-build-identity-contract.spec.mjs; rolled-back database test supabase/tests/s2313_ops_answer_build_identity.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the definitions and the new column

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_untether_op_requests_v1(text,uuid,integer)'::regprocedure) is distinct from '47935be7561192b140bb3437d9545f59' then
    raise exception 's2313 pre-flight: public.svc_untether_op_requests_v1 is not the live definition this change edits'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_untether_read_route_v1(text,text,text,text,text,text)'::regprocedure) is distinct from 'ffcb9326a9e18114bcbaf57a26341144' then
    raise exception 's2313 pre-flight: public.svc_untether_read_route_v1 is not the live definition this change edits'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_untether_op_answer_store_v1(text,uuid,jsonb,jsonb,text)'::regprocedure) is distinct from 'eb6be34adcb7eccd0c778ea69dd4c811' then
    raise exception 's2313 pre-flight: public.svc_untether_op_answer_store_v1 is not the live definition this change edits'; end if;
  if exists (select 1 from information_schema.columns where table_schema = 'pipeline' and table_name = 'reader_build_confirmations' and column_name = 'image_code') then raise exception 's2313 pre-flight: the column is there already'; end if;
end $pre$;

alter table pipeline.reader_build_confirmations add column image_code text
  constraint reader_build_confirmations_image_code_check check (image_code is null or image_code ~ '^[0-9a-f]{16}$');
comment on column pipeline.reader_build_confirmations.image_code is
  'CF-247 s2313: the image code the deploy run of this build reports (the container signs its answers with it). Set by security.reader_build_image_code_set_v1; empty: no signed answer of this build is taken by code.';

create or replace function security.reader_build_image_code_v1()
 returns text language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2313: the image code recorded on the open confirmation of the confirmed intended build; null when there is none
  select c.image_code from pipeline.reader_build_confirmations c
   where c.superseded_at is null and c.build is not null and c.build = security.reader_build_intended_v1() ->> 'build' order by c.id desc limit 1
$function$;
comment on function security.reader_build_image_code_v1() is 'CF-247 s2313 OpsAnswer-BuildIdentity: the image code of the confirmed reader build, or null. Reads only.';

create or replace function security.reader_build_image_code_set_v1(p_build text, p_code text, p_evidence text, p_reason text)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2313: records the image code of the build that is confirmed now, on its own open confirmation. p_evidence names the deploy run that reported it. Null p_code clears it
declare v_id bigint; v_was text; v_by text := coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user);
begin
  if current_user <> 'postgres' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin required: the confirmed build is a person''s decision' using errcode = '42501'; end if;
  if coalesce(btrim(p_reason), '') = '' or coalesce(btrim(p_evidence), '') = '' then raise exception 'INVALID_INPUT: a reason and the deploy run are required' using errcode = '22023'; end if;
  if p_code is not null and p_code !~ '^[0-9a-f]{16}$' then raise exception 'INVALID_INPUT: an image code is 16 hex characters' using errcode = '22023'; end if;
  if p_build is null or p_build is distinct from security.reader_build_intended_v1() ->> 'build' then
    raise exception 'INVALID_INPUT: % is not the confirmed reader build', coalesce(p_build, 'null') using errcode = '22023'; end if;
  select c.id, c.image_code into v_id, v_was from pipeline.reader_build_confirmations c where c.superseded_at is null and c.build = p_build order by c.id desc limit 1 for update;
  update pipeline.reader_build_confirmations c set image_code = p_code where c.id = v_id;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('reader', 'build_image_code', v_id::text, jsonb_build_object('build', p_build, 'before', v_was, 'after', p_code, 'evidence', btrim(p_evidence), 'reason', btrim(p_reason), 'by', v_by), auth.uid());
  return jsonb_build_object('confirmation', v_id, 'build', p_build, 'before', v_was, 'image_code', p_code, 'recorded_by', v_by);
end $function$;
comment on function security.reader_build_image_code_set_v1(text, text, text, text) is 'CF-247 s2313 OpsAnswer-BuildIdentity: records the image code of the confirmed reader build on its confirmation, with the deploy run as evidence; logged.';

revoke all on function security.reader_build_image_code_v1(), security.reader_build_image_code_set_v1(text, text, text, text) from public, anon, authenticated;
grant execute on function security.reader_build_image_code_v1() to service_role;

do $edit$
declare d text; a text; b text;
begin
  d := pg_get_functiondef('public.svc_untether_op_requests_v1(text,uuid,integer)'::regprocedure);
  a := $a$  return jsonb_build_object('operation', p_operation, 'build', v_build, 'due', v_left, 'requests', v_rows);
$a$;
  b := $b$  return jsonb_build_object('operation', p_operation, 'build', v_build, 'image_code', security.reader_build_image_code_v1(), 'due', v_left, 'requests', v_rows);  -- CF-247 s2313
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2313: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
  d := pg_get_functiondef('public.svc_untether_read_route_v1(text,text,text,text,text,text)'::regprocedure);
  a := $a$'reader_build', case when v_route = 'core' then v_build end,
$a$;
  b := $b$'reader_build', case when v_route = 'core' then v_build end,
                            'image_code', case when v_route = 'core' then security.reader_build_image_code_v1() end,  -- CF-247 s2313: the name the container signs for this build
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2313: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
  d := pg_get_functiondef('public.svc_untether_op_answer_store_v1(text,uuid,jsonb,jsonb,text)'::regprocedure);
  a := $a$  if v_build is null or p_answer ->> 'build' is distinct from v_build then return$a$;
  b := $b$  -- CF-247 s2313 OpsAnswer-BuildIdentity: the container signs its image code; it is the confirmed build's only when that code is recorded on the build's own confirmation. Stored under the build
  if v_build is null or (p_answer ->> 'build' is distinct from v_build and p_answer ->> 'build' is distinct from coalesce(security.reader_build_image_code_v1(), v_build)) then return$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2313: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_untether_op_requests_v1(text,uuid,integer)'::regprocedure) is distinct from 'f730ef9ce172421553bcc035f398f241' then
    raise exception 's2313 read-back: public.svc_untether_op_requests_v1 is not the definition of this change'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_untether_read_route_v1(text,text,text,text,text,text)'::regprocedure) is distinct from '95fadd1a053439fd5953403d3e2583fd' then
    raise exception 's2313 read-back: public.svc_untether_read_route_v1 is not the definition of this change'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_untether_op_answer_store_v1(text,uuid,jsonb,jsonb,text)'::regprocedure) is distinct from '8d74106596dd27fbe259a26144edb302' then
    raise exception 's2313 read-back: public.svc_untether_op_answer_store_v1 is not the definition of this change'; end if;
  if exists (select 1 from pipeline.reader_build_confirmations x where x.image_code is not null) then raise exception 's2313 read-back: a code is set by the migration'; end if;
  if security.reader_build_image_code_v1() is not null then raise exception 's2313 read-back: a code is answered with none recorded'; end if;
end $post$;
