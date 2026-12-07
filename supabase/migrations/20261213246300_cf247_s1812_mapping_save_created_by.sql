-- CF-247 s1812 (S2-Dev-B, 8 Dec 2026; COORD-20261208-427 item 15; Platform Admin "Yes to all", 8 Dec 2026 09:24): mapping saves record the
--   real lane or session in created_by. security.uni_adapter_mapping_save_v1 never set created_by, so every save took the column default
--   'S1-Build' (TESTSET-CQU). The save now writes security.session_actor_v1():
--   1. the session setting cf.actor when a caller names itself in the same transaction (a lane or COORD direct session:
--      select set_config('cf.actor', 'S2-Build', true), security.uni_adapter_mapping_save_v1(...));
--   2. else the signed-in user's email;
--   3. else 'service_role' for the service role;
--   4. else the database role and its client (for example "postgres (mgmt-api)"), never a lane name it cannot know.
--   Callers that already set created_by after saving (admin_mapping_config_save_v1, mapping_build_save_v1) keep doing so. One guarded in-place
--   edit (live body md5 checked first). The column default is left as it is: every save now names its writer.
-- Replaces: security.uni_adapter_mapping_save_v1 as live on 8 Dec 2026 (body md5 c2cbdddadc2481ac135b910425b43e49).
-- Retires: nothing.
-- G1: no job. G2: no value. G3: no consumer object. Nothing dropped or deleted. No spend.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

create or replace function security.session_actor_v1()
returns text
language sql
stable
security definer
set search_path to ''
as $function$
  select coalesce(
    nullif(left(btrim(current_setting('cf.actor', true)), 80), ''),  -- fixed: a lane or session name is short
    (select u.email::text from auth.users u where u.id = auth.uid()),
    case when coalesce(auth.role(), '') = 'service_role' then 'service_role' end,
    session_user::text || coalesce(' (' || nullif(current_setting('application_name', true), '') || ')', ''))
$function$;
comment on function security.session_actor_v1() is
  'CF-247 s1812 (COORD-20261208-427 item 15): who is writing: cf.actor set in the transaction (a lane or COORD session), else the signed-in email, else service_role, else the database role and client.';
revoke all on function security.session_actor_v1() from public, anon;
grant execute on function security.session_actor_v1() to authenticated, service_role;

do $m$
declare
  d text;
  a_old constant text := $o$  insert into pipeline.uni_adapter_mapping_versions (provider_id, version, mapping, state, qualification, reason, source_ref, qualified_at)
  values (p_provider, v, p_mapping, p_state, coalesce(p_qualification, '{}'::jsonb) || jsonb_build_object('check', c), btrim(p_reason), p_source_ref,
          case when p_state = 'qualified' then now() end);$o$;
  a_new constant text := $o$  insert into pipeline.uni_adapter_mapping_versions (provider_id, version, mapping, state, qualification, reason, source_ref, qualified_at, created_by)
  values (p_provider, v, p_mapping, p_state, coalesce(p_qualification, '{}'::jsonb) || jsonb_build_object('check', c), btrim(p_reason), p_source_ref,
          case when p_state = 'qualified' then now() end, security.session_actor_v1());  -- s1812 (item 15): the real writer, never the column default$o$;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.uni_adapter_mapping_save_v1(uuid,jsonb,text,jsonb,text,text)'::regprocedure) <> 'c2cbdddadc2481ac135b910425b43e49' then
    raise exception 'pre-check: uni_adapter_mapping_save_v1 changed';
  end if;
  d := pg_get_functiondef('security.uni_adapter_mapping_save_v1(uuid,jsonb,text,jsonb,text,text)'::regprocedure);
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 'edit: the insert is not found exactly once'; end if;
  execute replace(d, a_old, a_new);
  if position('security.session_actor_v1()' in (select prosrc from pg_proc where oid = 'security.uni_adapter_mapping_save_v1(uuid,jsonb,text,jsonb,text,text)'::regprocedure)) = 0 then
    raise exception 'post-check: the s1812 edit is not in the live body';
  end if;
end $m$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('function', 'security.session_actor_v1', 'Platform', 'Enrichment', 'Who is writing: cf.actor in the transaction, else the signed-in email, else service_role, else the database role and client', 'active', 's1812', 'COORD-20261208-427 item 15')
on conflict do nothing;
