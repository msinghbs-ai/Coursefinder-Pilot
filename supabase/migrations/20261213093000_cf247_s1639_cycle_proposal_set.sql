-- CF-247 s1639 (S2-Dev-C, 5 Dec 2026; ruling C64, COORD-20261205-122): set a controller cycle's proposed mapping version, with every change logged.
--   Why (DEVC-20261205-019): security.uni_adapter_mapping_qualify_v1 saves a qualified version only from a draft, so binding a Cycle A mapping to the
--   intended reader build means a new version (draft copy, fields_v1 job on the build, qualify, the Platform Admin activates). The cycle-a rows of
--   pipeline.mdg_cycle_proposals (s1623) were fixed to the versions proposed on 4 Dec and had no way to name the new one.
--   security.mdg_cycle_proposal_set_v1(label, provider, version, included, reason): the Platform Admin only, with a reason; the version must exist for the
--   university and be qualified or active (never a draft or a retired one); the proposal row is updated or added; each call writes one row of
--   pipeline.mdg_cycle_proposal_changes (before and after version and included, who, why, when). The proposal stays an explicit, reviewed list:
--   readiness never follows the active version by itself (C64). Nothing is activated, qualified or started.
-- Replaces: nothing.
-- Retires: nothing.
-- No cron or job. Nothing dropped or deleted. Consumer APIs untouched.

do $pre$
begin
  if to_regclass('pipeline.mdg_cycle_proposals') is null or to_regprocedure('security.mdg_mapping_readiness_v1(text)') is null then
    raise exception 's1639 pre-check: s1623 (mdg_cycle_proposals, mdg_mapping_readiness_v1) is not applied'; end if;
end $pre$;

create table if not exists pipeline.mdg_cycle_proposal_changes (
  id bigint generated always as identity primary key,
  label text not null,
  provider_id uuid not null,
  version_before integer,
  version_after integer not null,
  included_before boolean,
  included_after boolean not null,
  changed_by text not null,
  reason text not null,
  changed_at timestamptz not null default now()
);
comment on table pipeline.mdg_cycle_proposal_changes is 'CF-247 s1639 (C64): every change to a controller cycle proposal (pipeline.mdg_cycle_proposals): the version and included flag before and after, who made it, why and when. Written only by security.mdg_cycle_proposal_set_v1; append only.';
alter table pipeline.mdg_cycle_proposal_changes enable row level security;
revoke all on pipeline.mdg_cycle_proposal_changes from public, anon, authenticated;
grant select on pipeline.mdg_cycle_proposal_changes to service_role;

create or replace function security.mdg_cycle_proposal_set_v1(p_label text, p_provider uuid, p_version integer, p_included boolean, p_reason text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare v_state text; b pipeline.mdg_cycle_proposals%rowtype; v_by text; v_id bigint;
begin
  if current_user <> 'postgres' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin required: a cycle proposal is a person''s decision' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  if coalesce(btrim(p_label), '') = '' or p_provider is null or p_version is null or p_included is null then
    raise exception 'INVALID_INPUT: label, university, version and included are required' using errcode = '22023'; end if;
  select v.state into v_state from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider and v.version = p_version;
  if v_state is null then raise exception 'INVALID_INPUT: university % has no mapping version %', p_provider, p_version using errcode = '22023'; end if;
  if v_state not in ('qualified', 'active') then
    raise exception 'INVALID_INPUT: mapping version % is %; a proposal names a qualified or active version', p_version, v_state using errcode = '22023'; end if;
  v_by := coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user);
  select * into b from pipeline.mdg_cycle_proposals x where x.label = p_label and x.provider_id = p_provider for update;
  insert into pipeline.mdg_cycle_proposals as x (label, provider_id, version, included, note, proposed_by, reason, created_at)
  values (p_label, p_provider, p_version, p_included, b.note, v_by, btrim(p_reason), now())
  on conflict (label, provider_id) do update
     set version = excluded.version, included = excluded.included, proposed_by = excluded.proposed_by, reason = excluded.reason, created_at = excluded.created_at;
  insert into pipeline.mdg_cycle_proposal_changes (label, provider_id, version_before, version_after, included_before, included_after, changed_by, reason)
  values (p_label, p_provider, b.version, p_version, b.included, p_included, v_by, btrim(p_reason))
  returning id into v_id;
  return jsonb_build_object('change', v_id, 'label', p_label, 'provider', p_provider, 'state', v_state,
    'before', case when b.provider_id is null then null else jsonb_build_object('version', b.version, 'included', b.included) end,
    'after', jsonb_build_object('version', p_version, 'included', p_included), 'changed_by', v_by);
end $function$;
comment on function security.mdg_cycle_proposal_set_v1(text, uuid, integer, boolean, text) is 'CF-247 s1639 (C64): the Platform Admin sets a cycle proposal''s mapping version and included flag, with a reason; the version must be qualified or active; each change is logged in pipeline.mdg_cycle_proposal_changes';
revoke all on function security.mdg_cycle_proposal_set_v1(text, uuid, integer, boolean, text) from public, anon, authenticated;
grant execute on function security.mdg_cycle_proposal_set_v1(text, uuid, integer, boolean, text) to service_role;
