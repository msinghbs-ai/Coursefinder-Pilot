-- CF-247 PR-C item C7 (9 Dec 2026, S2-Build; COORD-20261209-026, expansion finding B1 in COORD-EXPAND-20261209-010; PR-C approved by name by
-- the Platform Admin 9 Dec 17:45 AEDT). Requalify parks ignored the reader build.
-- A requalification refused twice for the same reason is parked (pipeline.workflow_refusal_parks) under an input key
-- (security.workflow_requalify_input_sha_v1: the module, its base version and the mapping block). The key held no reader build, so a cell
-- parked before the confirmed reader build moved to a new build stayed parked, and its brain gap sat in "exception" with no governed release.
--   1. The input key now holds the confirmed reader build (security.reader_build_intended_v1()->>'build'), beside the base mapping version it
--      already held. A build change gives a new key, so security.workflow_requalify_start_v1 re-opens the parked cell on its next tick.
--   2. Parks recorded under the current confirmed build keep their place: their stored key is recomputed with the new formula (an update, not a
--      delete). Parks recorded before the current build was confirmed are released (step 3), with the reason logged.
--   3. A logged release of a park: security.workflow_park_release_v1 (the Platform Admin signed in, or a direct database session) and
--      public.svc_workflow_park_release_v1 (the service) mark the park's brain gap solved and write an admin_control_events receipt.
-- Guards: each live body is md5-checked first. G1: no job. G2: no operational value. G3: no consumer object. No spend. No catalogue value.
-- Nothing is dropped or deleted.
-- Replaces: security.workflow_requalify_input_sha_v1 (prosrc md5 d5a2154147a71531602029819ec20c62): the confirmed reader build joins the input key
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace and the park updates

do $do$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.workflow_requalify_input_sha_v1(jsonb,text,integer)'::regprocedure) <> 'd5a2154147a71531602029819ec20c62' then
    raise exception 'C7: security.workflow_requalify_input_sha_v1 is not the expected live body';
  end if;
end
$do$;

create or replace function security.workflow_requalify_input_sha_v1(p_mapping jsonb, p_module text, p_base integer) returns text
language sql stable security definer set search_path to ''
as $function$
  -- PR-C C7: the confirmed reader build is part of the input, so a build change re-opens a parked requalification
  select encode(sha256(convert_to(jsonb_build_array(
    p_module,p_base,
    p_mapping-array['author','fi_delivery_fixtures','fee','fee_schedule','intakes','calendar','windows',
      'intake_block_re','intake_windows','schedule_intakes','entry','entry_requirements','english','scholarships'],
    security.workflow_requalify_block_v1(p_mapping,p_module),
    case p_module when 'fees' then p_mapping->'fee_schedule' when 'intakes' then p_mapping->'schedule_intakes' end,
    security.reader_build_intended_v1()->>'build'
  )::text,'UTF8')),'hex')
$function$;
revoke all on function security.workflow_requalify_input_sha_v1(jsonb,text,integer) from public,anon,authenticated,service_role;

-- release one park: its brain gap is marked solved, with a receipt; the cell is free for the next requalification
create or replace function security.workflow_park_release_v1(p_gap bigint, p_reason text, p_by text default 'platform_admin') returns jsonb
language plpgsql security definer set search_path to ''
as $function$
declare park pipeline.workflow_refusal_parks; n int; ev bigint;
begin
  if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then
    if coalesce(auth.role(), '') <> 'service_role' and (auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6) then
      raise exception 'Platform Admin or the service required' using errcode = '42501';
    end if;
  end if;
  if nullif(btrim(p_reason), '') is null then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  select * into park from pipeline.workflow_refusal_parks p where p.gap_id = p_gap;
  if park.gap_id is null then raise exception 'INVALID_INPUT: no workflow park has gap %', p_gap using errcode = '22023'; end if;
  update pipeline.brain_gap_progress g set state = 'solved', finished_at = now() where g.gap_id = p_gap and g.state <> 'solved';
  get diagnostics n = row_count;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('workflow', 'park_release_v1', p_gap::text, jsonb_build_object('gap_id', p_gap, 'roadblock_key', park.roadblock_key, 'provider_id', park.provider_id,
            'module', park.workflow_module, 'template', park.template_key, 'refusal_reason', park.refusal_reason, 'parked_at', park.parked_at,
            'released', n > 0, 'by', coalesce(nullif(btrim(p_by), ''), 'platform_admin'), 'reason', btrim(p_reason)), auth.uid())
  returning id into ev;
  return jsonb_build_object('gap_id', p_gap, 'released', n > 0, 'receipt', ev);
end $function$;
revoke all on function security.workflow_park_release_v1(bigint,text,text) from public,anon,authenticated,service_role;

create or replace function public.svc_workflow_park_release_v1(p_gap bigint, p_reason text) returns jsonb
language plpgsql security definer set search_path to ''
as $function$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  return security.workflow_park_release_v1(p_gap, p_reason, 'service');
end $function$;
revoke all on function public.svc_workflow_park_release_v1(bigint,text) from public, anon, authenticated;
grant execute on function public.svc_workflow_park_release_v1(bigint,text) to service_role;

-- 2 and 3: parks under the current confirmed build keep their place under the new key; earlier requalify parks are released (logged)
do $do$
declare b jsonb := security.reader_build_intended_v1(); since timestamptz; x record; kept int := 0; released int := 0;
begin
  select c.confirmed_at into since from pipeline.reader_build_confirmations c where c.superseded_at is null order by c.id desc limit 1;
  if b->>'state' is distinct from 'confirmed' or since is null then
    raise notice 'C7: no confirmed reader build; parks left as they are';
    return;
  end if;
  for x in select p.gap_id, p.parked_at, security.workflow_requalify_input_sha_v1(v.mapping, q.module, q.base_version) new_sha
             from pipeline.workflow_refusal_parks p
             join pipeline.workflow_requalifications q on q.run_id = p.run_id
             join pipeline.uni_adapter_mapping_versions v on (v.provider_id, v.version) = (q.provider_id, q.draft_version)
             join pipeline.brain_gap_progress g on g.gap_id = p.gap_id and g.state <> 'solved'
            where p.template_key = 'university.requalify' loop
    if x.parked_at >= since then
      update pipeline.workflow_refusal_parks set input_sha256 = x.new_sha where gap_id = x.gap_id and input_sha256 is distinct from x.new_sha;
      kept := kept + 1;
    else
      perform security.workflow_park_release_v1(x.gap_id, 'PR-C C7: parked before reader build ' || (b->>'build') || ' was confirmed; the new build re-opens the requalification', 'migration');
      released := released + 1;
    end if;
  end loop;
  raise notice 'C7: % requalify parks kept under build %, % released', kept, b->>'build', released;
end
$do$;
