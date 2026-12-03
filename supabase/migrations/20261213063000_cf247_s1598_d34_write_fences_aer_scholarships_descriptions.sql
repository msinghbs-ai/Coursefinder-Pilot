-- CF-247 s1598 (S1-Build, 4 Dec 2026; Platform Admin D34, 07:15 item 7): write fences for the AER, scholarship and description writers, the
-- same contract the Stage 2 fence gives fees and intakes (s1538, s1564): one owner writes a record's domain at a time.
--   Keys: course:<id>:<domain> (as for fees and intakes) and provider:<id>:<domain>. Domains: aer, scholarships, descriptions.
--   Tables: catalogue.course_entry_requirements (course, aer); catalogue.provider_entry_matrix and catalogue.provider_qualification_requirements
--           (provider, aer); scholarship.scholarships (provider, scholarships); catalogue.courses description (course, descriptions) and
--           catalogue.providers description (provider, descriptions), only when the description changes.
--   Rule (security.mdg_write_fence_trg_v2): a write that presents its key's claim must hold the current generation and lease (STALE_CLAIM
--   otherwise); a governed transaction that writes a key it did not claim raises UNFENCED_GOVERNED_WRITE; any other write while another owner
--   holds the key is not applied (a row write is skipped; on courses and providers only the description is kept as it was) and is logged in
--   pipeline.mdg_fence_events. With no claim held, writes go through as today.
--   Claims: security.mdg_fence_claim_entities_v1 and security.mdg_governed_begin_v2 (any of the five domains, course or provider entities);
--   release with the existing security.mdg_governed_end_v1. The Stage 2 functions and the fees and intakes trigger are unchanged.
-- Replaces: nothing (new functions and triggers).
-- Retires: nothing.
-- No cron, job or switch. Nothing dropped or deleted. Consumer APIs untouched (triggers only; no column, view or function they read changes).

create or replace function security.mdg_fence_key_v2(p_entity text, p_id uuid, p_domain text) returns text
language sql immutable set search_path to '' as $f$ select p_entity || ':' || p_id::text || ':' || p_domain $f$;
revoke all on function security.mdg_fence_key_v2(text, uuid, text) from public, anon, authenticated;

create or replace function security.mdg_write_fence_trg_v2() returns trigger language plpgsql security definer set search_path to '' as $f$
-- TG_ARGV: [0] domain, [1] entity (course | provider), [2] the row's id column for that entity
declare v_domain text := tg_argv[0]; v_entity text := tg_argv[1]; v_col text := tg_argv[2];
        v_id uuid; v_key text; v_claims jsonb := nullif(current_setting('mdg.claims', true), '')::jsonb; v_mine jsonb; r pipeline.work_resource_claims%rowtype;
        v_governed boolean := coalesce(current_setting('mdg.governed', true), '') = 'on'; v_row jsonb;
begin
  v_row := to_jsonb(case when tg_op = 'DELETE' then old else new end);
  v_id := nullif(v_row->>v_col, '')::uuid;
  if v_id is null then if tg_op = 'DELETE' then return old; end if; return new; end if;
  v_key := security.mdg_fence_key_v2(v_entity, v_id, v_domain);
  v_mine := v_claims -> v_key;
  select * into r from pipeline.work_resource_claims x where x.resource_key = v_key;
  if v_mine is not null then
    if r.resource_key is null or r.state <> 'active' or r.claim_id::text is distinct from v_mine->>'claim_id'
       or r.generation <> (v_mine->>'generation')::bigint or r.lease_until <= clock_timestamp() then
      insert into pipeline.mdg_fence_events (resource_key, event, holder_owner, holder_generation, presented, table_name, op)
      values (v_key, 'stale_claim', r.owner, r.generation, v_mine, tg_table_name, tg_op);
      raise exception 'STALE_CLAIM: % (generation %, held now at %)', v_key, v_mine->>'generation', r.generation using errcode = 'P0001';
    end if;
  elsif v_governed then
    raise exception 'UNFENCED_GOVERNED_WRITE: % (governed work writes only records it claimed)', v_key using errcode = 'P0001';
  elsif r.resource_key is not null and r.state = 'active' and r.lease_until > clock_timestamp() then
    insert into pipeline.mdg_fence_events (resource_key, event, holder_owner, holder_generation, presented, table_name, op)
    values (v_key, 'fenced', r.owner, r.generation, null, tg_table_name, tg_op);
    if tg_table_name in ('courses', 'providers') and tg_op = 'UPDATE' then
      new.description := old.description;  -- only the description is fenced on these tables; the rest of the write goes through
      return new;
    end if;
    return null;  -- not written while another owner holds it, as for a manual lock
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $f$;
revoke all on function security.mdg_write_fence_trg_v2() from public, anon, authenticated;

create or replace trigger mdg_write_fence_aer before insert or update or delete on catalogue.course_entry_requirements
  for each row execute function security.mdg_write_fence_trg_v2('aer', 'course', 'course_id');
create or replace trigger mdg_write_fence_aer before insert or update or delete on catalogue.provider_entry_matrix
  for each row execute function security.mdg_write_fence_trg_v2('aer', 'provider', 'provider_id');
create or replace trigger mdg_write_fence_aer before insert or update or delete on catalogue.provider_qualification_requirements
  for each row execute function security.mdg_write_fence_trg_v2('aer', 'provider', 'provider_id');
create or replace trigger mdg_write_fence_scholarships before insert or update or delete on scholarship.scholarships
  for each row execute function security.mdg_write_fence_trg_v2('scholarships', 'provider', 'provider_id');
create or replace trigger mdg_write_fence_descriptions before update of description on catalogue.courses
  for each row when (old.description is distinct from new.description) execute function security.mdg_write_fence_trg_v2('descriptions', 'course', 'id');
create or replace trigger mdg_write_fence_descriptions before update of description on catalogue.providers
  for each row when (old.description is distinct from new.description) execute function security.mdg_write_fence_trg_v2('descriptions', 'provider', 'id');

create or replace function security.mdg_fence_claim_entities_v1(p_entity text, p_ids uuid[], p_domain text, p_owner text)
returns jsonb language plpgsql security definer set search_path to '' as $f$
declare c uuid; v_key text; v_r jsonb; v_claimed jsonb := '[]'::jsonb; v_held jsonb := '[]'::jsonb;
        v_claims jsonb := coalesce(nullif(current_setting('mdg.claims', true), '')::jsonb, '{}'::jsonb);
begin
  if p_entity not in ('course', 'provider') then raise exception 'INVALID_INPUT: entity is course or provider' using errcode = '22023'; end if;
  if p_domain not in ('intakes', 'fees', 'aer', 'scholarships', 'descriptions') then raise exception 'INVALID_INPUT: domain' using errcode = '22023'; end if;
  if p_domain in ('intakes', 'fees') and p_entity <> 'course' then raise exception 'INVALID_INPUT: fees and intakes are fenced per course' using errcode = '22023'; end if;
  if coalesce(btrim(p_owner), '') = '' then raise exception 'INVALID_INPUT: an owner is required' using errcode = '22023'; end if;
  foreach c in array coalesce(p_ids, '{}'::uuid[]) loop
    v_key := security.mdg_fence_key_v2(p_entity, c, p_domain);
    v_r := security.mdg_resource_claim_v1(v_key, 'canonical_field', p_owner, null, null, 'on_demand', null);
    if coalesce((v_r->>'claimed')::boolean, false) then
      v_claims := v_claims || jsonb_build_object(v_key, jsonb_build_object('claim_id', v_r->>'claim_id', 'generation', (v_r->>'generation')::bigint));
      v_claimed := v_claimed || to_jsonb(c);
    else
      v_held := v_held || jsonb_build_object('id', c, 'reason', v_r->>'reason');
    end if;
  end loop;
  perform set_config('mdg.claims', v_claims::text, true);
  return jsonb_build_object('entity', p_entity, 'domain', p_domain, 'owner', p_owner, 'claimed', v_claimed, 'held', v_held, 'claims', v_claims);
end $f$;
revoke all on function security.mdg_fence_claim_entities_v1(text, uuid[], text, text) from public, anon, authenticated;

create or replace function security.mdg_governed_begin_v2(p_owner text, p_entity text, p_ids uuid[], p_domains text[])
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- s1598: one claim envelope for governed work on any fenced domain; an id is governed only when every domain is claimed
declare d text; v_r jsonb; v_ok uuid[] := coalesce(p_ids, '{}'::uuid[]); v_claimed uuid[]; v_held jsonb := '[]'::jsonb; v_claims jsonb := '{}'::jsonb; k text;
begin
  if coalesce(cardinality(p_domains), 0) = 0 then raise exception 'INVALID_INPUT: domains are required' using errcode = '22023'; end if;
  foreach d in array p_domains loop
    v_r := security.mdg_fence_claim_entities_v1(p_entity, v_ok, d, p_owner);
    v_claims := v_claims || coalesce(v_r->'claims', '{}'::jsonb);
    v_held := v_held || coalesce(v_r->'held', '[]'::jsonb);
    v_claimed := array(select x::uuid from jsonb_array_elements_text(v_r->'claimed') x);
    v_ok := array(select c from unnest(v_ok) c where c = any (v_claimed));
  end loop;
  for k in select jsonb_object_keys(v_claims) loop
    if not (split_part(k, ':', 2)::uuid = any (v_ok)) then
      perform security.mdg_resource_settle_v1(k, (v_claims->k->>'claim_id')::uuid, (v_claims->k->>'generation')::bigint, 'governed_begin: other domain held', true);
      v_claims := v_claims - k;
    end if;
  end loop;
  perform set_config('mdg.claims', v_claims::text, true);
  perform set_config('mdg.governed', 'on', true);
  return jsonb_build_object('governed', true, 'owner', p_owner, 'entity', p_entity, 'domains', to_jsonb(p_domains), 'claimed', to_jsonb(v_ok), 'held', v_held, 'claims', v_claims);
end $f$;
revoke all on function security.mdg_governed_begin_v2(text, text, uuid[], text[]) from public, anon, authenticated;

do $post$
begin
  if (select count(*) from pg_trigger where tgfoid = 'security.mdg_write_fence_trg_v2()'::regprocedure) <> 6 then raise exception 's1598 post-check: six fence triggers expected'; end if;
end $post$;
