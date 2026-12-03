-- CF-247 s1564 (S1-Build, 3 Dec 2026). v7.1 item 3, wire the affected callers together (Platform Admin direction 13:15 AEDT, Stage 2, part A).
-- Replaces: security.mdg_entity_mutex_v1() (live md5 7ff25967887b96e379fb2f48f2a7b9e9); security.mdg_write_fence_trg_v1() (ec303d3d21b04bf30e0107dee8a0706d);
--           security.manual_fact_guard() (21f5e50a3300327dc49e5deb688a0a52); security.work_item_report_v1(text, text, text, text, jsonb) (6a15318c0ecd6644b32f1883463c542e);
--           security.job_run_now_v1(text, text, jsonb, uuid) (65e7ae31ba8bb182a67dbcb63d41bcf7). Each is replaced only on its expected live definition.
-- Retires: the unfenced write path for governed work (a governed transaction that writes a course's fees or intakes without presenting that course's claim);
--          a catalogue write that checks a manual lock without serialising with lock changes (C17); a manual lock on 'all' that writers ignored (C18).
--
-- One contract for claim, heartbeat, fence, report and manual locks (design §3 "Existing dispatchers / claim handler" and "GDAM / existing domain writer"):
--   1. Entity mutex in 256 stripes (a bulk writer holds a bounded number of advisory locks). Lock changes take it exclusive (unchanged callers); catalogue
--      writers now take it shared in security.manual_fact_guard, then read the locks with a fresh snapshot, so a lock set during a vendor call is either
--      before the write (the write is held) or after it (C17). A lock on 'all' holds every field, and 'fees' holds tuition (C18).
--   2. Governed work: security.mdg_governed_begin_v1 checks the capability certificate when one is named (C12/C25), claims the fence of each course and
--      domain, and marks the transaction governed; security.mdg_present_v1 presents a fence in a later transaction (a remote worker's write);
--      security.mdg_fence_heartbeat_v1 renews it (a stale claim is withdrawn, so a later write raises STALE_CLAIM, C14); security.mdg_governed_end_v1
--      settles it. In a governed transaction a write that presents no claim for its course raises UNFENCED_GOVERNED_WRITE: no silent legacy bypass.
--      Writes outside governed work (the AU5 OnDemand pilot, existing jobs, a person's edit) behave as before: the fence holds them only while another
--      owner holds the course, as for a manual lock, and every such hold is counted in pipeline.mdg_fence_events.
--   3. Reports: a work item under governor contract mdg-v1 reports only through security.mdg_work_report_v1 with its current claim and generation;
--      an old worker's report is STALE_CLAIM and changes nothing (C14). Legacy work items report as before.
--   4. Run now (the existing governed dispatcher entry) claims through security.mdg_governed_begin_v1 and settles through security.mdg_governed_end_v1.
-- No cron, job, dispatcher route, capability certificate or setting is switched on. Nothing dropped or deleted.

do $pre$
declare d text;
begin
  foreach d in array array[
    'security.mdg_entity_mutex_v1(text,uuid)|7ff25967887b96e379fb2f48f2a7b9e9',
    'security.mdg_write_fence_trg_v1()|ec303d3d21b04bf30e0107dee8a0706d',
    'security.manual_fact_guard()|21f5e50a3300327dc49e5deb688a0a52',
    'security.work_item_report_v1(text,text,text,text,jsonb)|6a15318c0ecd6644b32f1883463c542e',
    'security.job_run_now_v1(text,text,jsonb,uuid)|65e7ae31ba8bb182a67dbcb63d41bcf7'] loop
    if position('s1564' in pg_get_functiondef(split_part(d, '|', 1)::regprocedure)) = 0
       and md5(pg_get_functiondef(split_part(d, '|', 1)::regprocedure)) <> split_part(d, '|', 2) then
      raise exception 's1564 pre-check: % is not the expected definition (md5 %)', split_part(d, '|', 1), md5(pg_get_functiondef(split_part(d, '|', 1)::regprocedure));
    end if;
  end loop;
end $pre$;

-- 1. entity mutex in stripes; shared form for writers
create or replace function security.mdg_entity_mutex_v1(p_entity text, p_entity_id uuid) returns void
language plpgsql security definer set search_path = '' as $fn$
-- s1564: 256 stripes per entity type, so a writer of many courses holds a bounded number of advisory locks; lock changes take it exclusive
begin
  perform pg_advisory_xact_lock(hashtextextended('mdg:entity:' || coalesce(p_entity, '') || ':' || (hashtext(coalesce(p_entity_id::text, '')) & 255)::text, 0));  -- fixed: 256 stripes
end $fn$;

create or replace function security.mdg_entity_mutex_shared_v1(p_entity text, p_entity_id uuid) returns void
language plpgsql security definer set search_path = '' as $fn$
-- s1564: catalogue writers take the entity stripe shared: writers do not wait for each other, and a lock change waits for writers in flight
begin
  perform pg_advisory_xact_lock_shared(hashtextextended('mdg:entity:' || coalesce(p_entity, '') || ':' || (hashtext(coalesce(p_entity_id::text, '')) & 255)::text, 0));  -- fixed: 256 stripes
end $fn$;
revoke all on function security.mdg_entity_mutex_shared_v1(text, uuid) from public, anon, authenticated;
comment on function security.mdg_entity_mutex_shared_v1(text, uuid) is 'CF-247 s1564: the entity mutex stripe taken shared by catalogue writers (security.manual_fact_guard); lock changes take it exclusive (C17).';

-- 2. writers: serialise with lock changes and honour 'all' (and 'fees' for tuition)
do $mfg$
declare d text := pg_get_functiondef('security.manual_fact_guard()'::regprocedure); v text;
  o text := $o$  if v_field is not null and exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = (r->>'course_id')::uuid and l.field = v_field) then$o$;
  n text := $n$  if v_field is not null then perform security.mdg_entity_mutex_shared_v1('course', (r->>'course_id')::uuid); end if;  -- s1564: serialise with lock changes (C17)
  if v_field is not null and exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = (r->>'course_id')::uuid
                                        and (l.field = v_field or l.field = 'all' or (v_field = 'tuition' and l.field = 'fees'))) then  -- s1564: 'all' and the fees alias hold (C18)$n$;
begin
  if position('s1564' in d) > 0 then return; end if;
  if position(o in d) = 0 then raise exception 's1564: manual_fact_guard lock check not found'; end if;
  v := replace(d, o, n);
  execute v;
end $mfg$;

-- 3. governed fence
create or replace function security.mdg_governed_begin_v1(p_owner text, p_courses uuid[], p_domains text[], p_capability jsonb default null)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
-- s1564: one current claim envelope before governed work writes (design §3, §4 step 2)
declare v_cap jsonb; d text; v_r jsonb; v_claimed uuid[]; v_ok uuid[] := coalesce(p_courses, '{}'::uuid[]); v_held jsonb := '[]'::jsonb; v_claims jsonb := '{}'::jsonb;
begin
  if coalesce(btrim(p_owner), '') = '' then raise exception 'INVALID_INPUT: an owner is required' using errcode = '22023'; end if;
  if coalesce(cardinality(p_domains), 0) = 0 or exists (select 1 from unnest(p_domains) x where x not in ('intakes', 'fees')) then
    raise exception 'INVALID_INPUT: domains are intakes or fees' using errcode = '22023';
  end if;
  if p_capability is not null then  -- C12/C25: new governed work runs only under a current qualified certificate for its country, lane and adapter
    v_cap := security.mdg_capability_check_v1((p_capability->>'country_id')::uuid, p_capability->>'lane', p_capability->>'adapter', p_capability->>'scope_key');
    if v_cap->>'mode' = 'OFF' or (p_capability ? 'action' and not coalesce(v_cap->'allowed_actions', '[]'::jsonb) ? (p_capability->>'action')) then
      return jsonb_build_object('governed', false, 'refused', 'capability', 'capability', v_cap, 'claimed', '[]'::jsonb, 'held', '[]'::jsonb, 'claims', '{}'::jsonb);
    end if;
  end if;
  foreach d in array p_domains loop
    v_r := security.mdg_fence_claim_many_v1(v_ok, d, p_owner);
    v_claims := v_claims || coalesce(v_r->'claims', '{}'::jsonb);
    v_held := v_held || coalesce(v_r->'held', '[]'::jsonb);
    v_claimed := array(select x::uuid from jsonb_array_elements_text(v_r->'claimed') x);
    v_ok := array(select c from unnest(v_ok) c where c = any (v_claimed));  -- a course is governed only when every domain is claimed
  end loop;
  -- a course left out of a later domain keeps no claim from an earlier one
  for d in select k from jsonb_object_keys(v_claims) k loop
    if not (split_part(d, ':', 2)::uuid = any (v_ok)) then
      perform security.mdg_resource_settle_v1(d, (v_claims->d->>'claim_id')::uuid, (v_claims->d->>'generation')::bigint, 'governed_begin: other domain held', true);
      v_claims := v_claims - d;
    end if;
  end loop;
  perform set_config('mdg.claims', v_claims::text, true);
  perform set_config('mdg.governed', 'on', true);
  return jsonb_build_object('governed', true, 'owner', p_owner, 'domains', to_jsonb(p_domains), 'claimed', to_jsonb(v_ok), 'held', v_held, 'claims', v_claims,
                            'capability', v_cap);
end $fn$;
revoke all on function security.mdg_governed_begin_v1(text, uuid[], text[], jsonb) from public, anon, authenticated;
comment on function security.mdg_governed_begin_v1(text, uuid[], text[], jsonb) is
  'CF-247 s1564: governed work begins here: capability certificate (when named), the fence of each course and domain, and the transaction marked governed (an unfenced write then raises).';

create or replace function security.mdg_present_v1(p_fence jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
-- s1564: a remote worker's write transaction presents the fence it was given; the trigger checks each claim's generation and lease
begin
  if p_fence is null or jsonb_typeof(p_fence->'claims') <> 'object' then raise exception 'INVALID_INPUT: a fence with claims is required' using errcode = '22023'; end if;
  perform set_config('mdg.claims', (p_fence->'claims')::text, true);
  perform set_config('mdg.governed', 'on', true);
  return jsonb_build_object('presented', (select count(*) from jsonb_object_keys(p_fence->'claims')));
end $fn$;
revoke all on function security.mdg_present_v1(jsonb) from public, anon, authenticated;
comment on function security.mdg_present_v1(jsonb) is 'CF-247 s1564: present a governed fence in a later transaction (a worker''s write); the write fence checks each claim.';

create or replace function security.mdg_fence_heartbeat_v1(p_fence jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
-- s1564: renew every claim of a fence within its maximum lifetime; a stale claim is withdrawn from the fence (C14)
declare k text; v_r jsonb; v_claims jsonb := coalesce(p_fence->'claims', '{}'::jsonb); v_stale jsonb := '[]'::jsonb; v_n int := 0;
begin
  for k in select jsonb_object_keys(coalesce(p_fence->'claims', '{}'::jsonb)) loop
    v_r := security.mdg_resource_heartbeat_v1(k, (p_fence->'claims'->k->>'claim_id')::uuid, (p_fence->'claims'->k->>'generation')::bigint);
    if coalesce((v_r->>'ok')::boolean, false) then v_n := v_n + 1; else v_stale := v_stale || to_jsonb(k); v_claims := v_claims - k; end if;
  end loop;
  return jsonb_build_object('renewed', v_n, 'stale', v_stale, 'fence', jsonb_set(coalesce(p_fence, '{}'::jsonb), '{claims}', v_claims));
end $fn$;
revoke all on function security.mdg_fence_heartbeat_v1(jsonb) from public, anon, authenticated;
comment on function security.mdg_fence_heartbeat_v1(jsonb) is 'CF-247 s1564: heartbeat every claim of a governed fence; stale claims are withdrawn and listed (STALE_CLAIM).';

create or replace function security.mdg_governed_end_v1(p_fence jsonb, p_outcome text) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare v_r jsonb;
begin
  v_r := security.mdg_fence_release_v1(p_fence, p_outcome);
  perform set_config('mdg.governed', '', true);
  return v_r;
end $fn$;
revoke all on function security.mdg_governed_end_v1(jsonb, text) from public, anon, authenticated;
comment on function security.mdg_governed_end_v1(jsonb, text) is 'CF-247 s1564: settle a governed fence once (a stale claim is counted, never settled) and end the governed transaction.';

-- service entry points for workers (the API gateway serves only the public schema)
create or replace function public.svc_mdg_fence_heartbeat_v1(p_fence jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  return security.mdg_fence_heartbeat_v1(p_fence);
end $fn$;
revoke all on function public.svc_mdg_fence_heartbeat_v1(jsonb) from public, anon, authenticated;
grant execute on function public.svc_mdg_fence_heartbeat_v1(jsonb) to service_role;
comment on function public.svc_mdg_fence_heartbeat_v1(jsonb) is 'CF-247 s1564: worker heartbeat of a governed fence (service role only).';

-- 4. the write fence: no unfenced write in governed work
create or replace function security.mdg_write_fence_trg_v1() returns trigger
language plpgsql security definer set search_path = '' as $fn$
-- s1538: one owner writes a course's intakes or fees at a time (s1533 generation fence)
-- s1564: in a governed transaction every write presents its course's claim (UNFENCED_GOVERNED_WRITE otherwise); other writes as before
declare v_course uuid := coalesce(new.course_id, old.course_id);
        v_key text := security.mdg_fence_key_v1(v_course, case tg_table_name when 'course_intakes' then 'intakes' else 'fees' end);
        v_claims jsonb := nullif(current_setting('mdg.claims', true), '')::jsonb; v_mine jsonb; r pipeline.work_resource_claims%rowtype;
        v_governed boolean := coalesce(current_setting('mdg.governed', true), '') = 'on';
begin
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
    raise exception 'UNFENCED_GOVERNED_WRITE: % (governed work writes only courses it claimed)', v_key using errcode = 'P0001';
  elsif r.resource_key is not null and r.state = 'active' and r.lease_until > clock_timestamp() then
    insert into pipeline.mdg_fence_events (resource_key, event, holder_owner, holder_generation, presented, table_name, op)
    values (v_key, 'fenced', r.owner, r.generation, null, tg_table_name, tg_op);
    return null;  -- not written while another owner holds it, as for a manual lock
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end $fn$;

-- 5. reports: governed work items report only with their current claim
create or replace function security.mdg_work_report_v1(p_item bigint, p_claim_id uuid, p_generation bigint, p_event text, p_detail jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
-- s1564: the fenced acknowledgement for a work item under governor contract mdg-v1 (C14: an old worker changes nothing)
declare w pipeline.work_items%rowtype; v_r jsonb;
begin
  select * into w from pipeline.work_items x where x.id = p_item for update;
  if w.id is null or w.governor_contract is distinct from 'mdg-v1' then raise exception 'INVALID_INPUT: not a governed work item' using errcode = '22023'; end if;
  if w.claim_id is distinct from p_claim_id or w.lease_generation is distinct from p_generation
     or (p_event <> 'claimed' and (w.lease_until is null or w.lease_until <= clock_timestamp())) then
    return jsonb_build_object('recorded', false, 'code', 'STALE_CLAIM', 'generation', w.lease_generation);
  end if;
  perform set_config('mdg.report_fenced', 'on', true);
  v_r := security.work_item_report_v1(w.lane, w.entity, w.work_kind, p_event, coalesce(p_detail, '{}'::jsonb));
  perform set_config('mdg.report_fenced', '', true);
  return v_r;
end $fn$;
revoke all on function security.mdg_work_report_v1(bigint, uuid, bigint, text, jsonb) from public, anon, authenticated;
comment on function security.mdg_work_report_v1(bigint, uuid, bigint, text, jsonb) is 'CF-247 s1564: the only report path for a governed (mdg-v1) work item; refuses STALE_CLAIM for a claim or generation that is not current.';

do $wir$
declare d text := pg_get_functiondef('security.work_item_report_v1(text,text,text,text,jsonb)'::regprocedure); v text;
begin
  if position('s1564' in d) > 0 then return; end if;
  if (select count(*) from regexp_matches(d, E'\nbegin\n', 'g')) <> 1 then raise exception 's1564: work_item_report_v1 body start not unique'; end if;
  v := regexp_replace(d, E'\nbegin\n', E'\nbegin\n'
    || E'  -- s1564: a governed (mdg-v1) work item reports only through security.mdg_work_report_v1 with its current claim (no unfenced bypass, C14)\n'
    || E'  if coalesce(current_setting(''mdg.report_fenced'', true), '''') <> ''on'' and exists (select 1 from pipeline.work_items gw where gw.lane = p_lane\n'
    || E'       and gw.entity = p_entity and gw.work_kind = p_kind and gw.governor_contract = ''mdg-v1'') then\n'
    || E'    return jsonb_build_object(''recorded'', false, ''code'', ''STALE_CLAIM'', ''reason'', ''governed work reports through security.mdg_work_report_v1'');\n'
    || E'  end if;\n');
  execute v;
end $wir$;

-- 6. Run now claims and settles through the governed fence
do $jrn$
declare d text := pg_get_functiondef('security.job_run_now_v1(text,text,jsonb,uuid)'::regprocedure); v text;
  o1 text := $o$  v_fence := security.mdg_fence_claim_many_v1(v_ids, 'intakes', 'run_now:' || v_id::text);$o$;
  n1 text := $n$  v_fence := security.mdg_governed_begin_v1('run_now:' || v_id::text, v_ids, array['intakes'], null);  -- s1564: governed fence (no unfenced write)$n$;
  o2 text := $o$  v_rel := security.mdg_fence_release_v1(v_fence, case when v_err is null then 'run_now done' else 'run_now failed' end);$o$;
  n2 text := $n$  v_rel := security.mdg_governed_end_v1(v_fence, case when v_err is null then 'run_now done' else 'run_now failed' end);  -- s1564$n$;
begin
  if position('s1564' in d) > 0 then return; end if;
  if position(o1 in d) = 0 or position(o2 in d) = 0 then raise exception 's1564: job_run_now_v1 fence lines not found'; end if;
  v := replace(replace(d, o1, n1), o2, n2);
  execute v;
end $jrn$;

do $post$
declare f text;
begin
  foreach f in array array['security.mdg_entity_mutex_v1(text,uuid)', 'security.mdg_write_fence_trg_v1()', 'security.manual_fact_guard()',
                           'security.work_item_report_v1(text,text,text,text,jsonb)', 'security.job_run_now_v1(text,text,jsonb,uuid)'] loop
    if position('s1564' in pg_get_functiondef(f::regprocedure)) = 0 then raise exception 's1564 post-check: % not replaced', f; end if;
    raise notice 's1564 post-check: % md5 %', f, md5(pg_get_functiondef(f::regprocedure));
  end loop;
end $post$;
