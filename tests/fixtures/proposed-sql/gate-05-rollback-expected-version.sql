-- PROPOSED, not a migration (S2-Build-Tests to S1-Build, release 176; Untether-Equivalence, GATE-05). S1-Build numbers and writes the migration.
-- Why: security.mapping_module_rollback_v1 rolls back from whatever is active when it runs. If its answer is lost and the same request is sent again,
-- the second call rolls back once more: past the prior qualified version, or to no version at all, which stops that field's writes.
-- What: the caller names the version it is rolling back from. A repeat finds that version no longer active, changes nothing and says so. The
-- roll-back itself, its Platform Admin check and its record stay in v1.
-- For S1-Build to settle: the action route (s1595, action "rollback") and its screen would send the version shown to the person.
create or replace function security.mapping_module_rollback_v2(p_provider uuid, p_module text, p_expected_version integer, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare v_cur integer;
begin
  if coalesce(security.current_role_rank(), 0) < 6 then raise exception 'Platform Admin role required' using errcode = '42501'; end if;  -- fixed: roll-back is the Platform Admin's (D19)
  if p_expected_version is null then raise exception 'INVALID_INPUT: the version to roll back from is required' using errcode = '22023'; end if;
  perform 1 from catalogue.providers where id = p_provider for update;  -- one pointer change of a university at a time, as v1
  select active_version into v_cur from pipeline.mapping_module_state where provider_id = p_provider and module = p_module for update;
  if v_cur is distinct from p_expected_version then
    return jsonb_build_object('rolled_back', false, 'refused', 'ACTIVE_VERSION_CHANGED', 'active_version', v_cur);
  end if;
  return security.mapping_module_rollback_v1(p_provider, p_module, p_reason);
end $function$;
revoke all on function security.mapping_module_rollback_v2(uuid, text, integer, text) from public;
