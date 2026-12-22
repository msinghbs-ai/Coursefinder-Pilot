-- CF-247 s2155 Engine-D74Checks: a READY key no writer took to an outcome is not the source baseline; one receipted pass re-routes the keys already
-- stranded that way (COORD-S1 release 136, P0, 22 Dec 2026 13:33).
--   * Fault (live, 22 Dec 2026 13:20 to 14:40 AEDT). security.mdg_source_outcome_v1 takes as baseline "the last actual check that read the
--     provider's own content", whatever happened to it. A fee key routed READY in a cycle whose on-demand write scope left the course out was
--     recorded out_of_scope (nothing written), yet that READY check became the baseline, so every later check of the same content routes
--     UNCHANGED_EVIDENCE (same_hash_as_baseline): no job reads the key, no writer sees it, and Admit now settles with nothing filled. Capturing the
--     page again gives the same hash, and no request option forces a re-route.
--   * Fix:
--       - security.mdg_ready_taken_v1(outcome): a READY check was taken by a writer when a cycle whose window holds the check has the key in its
--         burst cohort for the domain and either is still running, or was admitted with a write scope that allows the domain and includes the
--         course (no write scope: every course), the same scope security.mdg_cycle_admit_v1 writes, and its writer did not fail for the course
--         (a cycle report outcome failed:..., such as a write a guard raised on, is not an outcome; the key is tried again);
--       - security.mdg_source_outcome_v1 (course keys of fees and intakes, the domains the cycle writers own): when the content matches the
--         baseline and the key's latest READY was not taken, the baseline is the last comparable check before that READY, and the same content
--         routes READY with the reason baseline_not_written, until a cycle whose write scope includes the key takes it. Every other route,
--         domain and entity is unchanged;
--       - security.mdg_stranded_reroute_v1(providers, apply, reason, lane): the keys already stranded (latest outcome UNCHANGED_EVIDENCE, the
--         latest READY within mdg.stranded_lookback_days not taken, no active value for the key's audience, fee type and year, or for intakes no
--         active intake in the reporting year) are counted (apply false) or re-routed through mdg_source_outcome_v1 with their latest stored
--         evidence (apply true), at most mdg.stranded_reroute_max_keys per call, in one receipt (mdg_stranded_reroute) listing every key. It
--         writes no catalogue row and withdraws nothing;
--       - an index on university_runs (stage_state cycle) for the write-scope lookup.
--   * Live definition replaced: security.mdg_source_outcome_v1, prosrc md5 9e93cfaa4273013bef8f79be114e0155 (read 22 Dec 2026 14:40 AEDT);
--     the migration stops if the live body differs.
-- No catalogue value: no university, address, course code, amount or date in this file. G3 untouched. Nothing dropped or deleted. Two settings.
-- No job, no schedule.
-- Replaces: the source baseline that counted a READY check no writer took (security.mdg_source_outcome_v1)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2155-stranded-ready-baseline-contract.spec.mjs; supabase/tests/s2155_stranded_ready_baseline.sql (rolled back)

do $g$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.mdg_source_outcome_v1(text,uuid,text,text,text,jsonb,timestamp with time zone)'::regprocedure)
     is distinct from '9e93cfaa4273013bef8f79be114e0155' then
    raise exception 's2155: the live security.mdg_source_outcome_v1 is not the definition this migration replaces';
  end if;
end $g$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, unit, sort, section, used_by)
select v.* from (values
  ('pipeline', 'mdg.stranded_lookback_days', 'Stranded READY keys: look-back', 'How far back the stranded-key pass looks for a READY check no writer took (release 136 (b)).',
   'number', '3'::jsonb, 'days', 3662, 'D74', 'security.mdg_stranded_reroute_v1'),
  ('pipeline', 'mdg.stranded_reroute_max_keys', 'Stranded READY keys: keys in one pass', 'The most stranded keys one pass re-routes; the rest wait for the next call (release 136 (b)).',
   'number', '3000'::jsonb, 'keys', 3663, 'D74', 'security.mdg_stranded_reroute_v1')) v(toolset_key, key, label, help, kind, value, unit, sort, section, used_by)
where not exists (select 1 from pipeline.platform_toolset_settings s where s.toolset_key = v.toolset_key and s.key = v.key);
update pipeline.platform_toolset_settings set min_value = 1, max_value = 30 where toolset_key = 'pipeline' and key = 'mdg.stranded_lookback_days' and min_value is null;
update pipeline.platform_toolset_settings set min_value = 1, max_value = 20000 where toolset_key = 'pipeline' and key = 'mdg.stranded_reroute_max_keys' and min_value is null;

create index if not exists university_runs_cycle_idx on pipeline.university_runs ((stage_state ->> 'cycle')) where stage_state ? 'cycle';

create or replace function security.mdg_ready_taken_v1(p_outcome bigint)
returns boolean language sql stable security definer set search_path to '' as $f$
  -- CF-247 s2155: the READY check was taken by a writer: a cycle whose window holds it has the key in its burst cohort for the domain, and is still
  -- running or was admitted with a write scope that allows the domain and includes the course (no scope: every course)
  select exists (
    select 1 from pipeline.source_check_outcomes o
      join pipeline.mdg_cycles y on y.started_at <= o.recorded_at and o.recorded_at <= coalesce(y.ended_at, 'infinity'::timestamptz)
                                and pg_input_is_valid(y.bursts -> o.domain ->> 'burst_id', 'uuid')
      join pipeline.mdg_burst_cohort k on k.burst_id = (y.bursts -> o.domain ->> 'burst_id')::uuid and k.entity_type = o.entity_type
                                      and k.entity_id = o.entity_id and k.domain = o.domain and k.scope_key = o.scope_key
      left join lateral (select case when jsonb_typeof(u.stage_state -> 'ondemand' -> 'write_scope') = 'object' then u.stage_state -> 'ondemand' -> 'write_scope' end ws
                           from pipeline.university_runs u
                          where u.stage_state ? 'cycle' and u.stage_state ->> 'cycle' = y.id::text and jsonb_typeof(u.stage_state -> 'ondemand') = 'object'
                          order by u.started_at desc limit 1) w on true
     where o.id = p_outcome and o.routed = 'READY'
       and (y.ended_at is null
            or (y.admitted_at is not null and security.ondemand_write_scope_allows_v1(w.ws, o.domain)
                and coalesce(o.entity_id = any (security.ondemand_write_scope_courses_v1(w.ws, o.domain)), true)
                -- a write that failed (the writer raised for the course) is not an outcome: the key is tried again
                and not exists (select 1 from jsonb_array_elements(case when jsonb_typeof(y.report -> o.domain) = 'array' then y.report -> o.domain else '[]'::jsonb end) j
                                 cross join lateral jsonb_array_elements(case when jsonb_typeof(j -> 'outcomes') = 'array' then j -> 'outcomes' else '[]'::jsonb end) oc
                                 where oc ->> 'course_id' = o.entity_id::text and oc ->> 'key' like 'failed:%'))))
$f$;
comment on function security.mdg_ready_taken_v1(bigint) is 'CF-247 s2155: whether a READY source check was taken by a cycle writer (release 136 (a)).';
revoke all on function security.mdg_ready_taken_v1(bigint) from public, anon, authenticated;

create or replace function security.mdg_source_outcome_v1(p_entity_type text, p_entity_id uuid, p_domain text, p_scope_key text, p_outcome text, p_detail jsonb DEFAULT '{}'::jsonb, p_now timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e record; v_now timestamptz := coalesce(p_now, clock_timestamp()); v_mask bigint; v_base text; v_sha text := nullif(p_detail->>'content_sha256', '');
        v_routed text; v_reason text; v_next timestamptz; v_id bigint; v_days numeric := security.pipeline_num_v1('mdg.source_reprobe_days', 30);
        v_ready bigint; v_ready_sha text; v_stranded boolean := false;
begin
  if p_outcome is null or p_outcome not in ('changed', 'unchanged', 'recovered', 'soft_404', 'challenge', 'blocked', 'redirect', 'no_url') then
    raise exception 'INVALID_INPUT: outcome' using errcode = '22023'; end if;
  select * into e from pipeline.entity_completeness c
   where c.entity_type = p_entity_type and c.entity_id = p_entity_id and c.domain = p_domain and c.scope_key = p_scope_key for update;
  if not found then raise exception 'INVALID_INPUT: no completeness key' using errcode = '22023'; end if;
  v_mask := coalesce((p_detail->>'field_mask')::bigint, e.target_mask) & e.target_mask;
  if v_mask = 0 then raise exception 'INVALID_INPUT: field mask outside the key''s target' using errcode = '22023'; end if;
  -- the comparable baseline: the last actual check that read the provider's own content
  select o.content_sha256 into v_base from pipeline.source_check_outcomes o
   where o.entity_type = p_entity_type and o.entity_id = p_entity_id and o.domain = p_domain and o.scope_key = p_scope_key
     and o.outcome in ('changed', 'unchanged', 'recovered') and o.content_sha256 is not null order by o.id desc limit 1;
  -- CF-247 s2155 (COORD-S1 release 136 (a)): for a key the cycle writers own, a READY check no writer took to an outcome (its cycle's write scope
  -- left the course out, the cycle was not admitted, or no cycle reached it) is not a baseline: the baseline is the last comparable check before
  -- it, and the same content routes READY again (baseline_not_written) until a cycle whose write scope includes the key takes it
  -- (looked up only when the content matches the baseline, the one case the stranded READY changes)
  if p_entity_type = 'course' and p_domain in ('fees', 'intakes') and v_sha is not null and v_sha = v_base then  -- fixed: the domains the cycle writers own
    select o.id, o.content_sha256 into v_ready, v_ready_sha from pipeline.source_check_outcomes o
     where o.entity_type = p_entity_type and o.entity_id = p_entity_id and o.domain = p_domain and o.scope_key = p_scope_key
       and o.routed = 'READY' order by o.id desc limit 1;
    if v_ready is not null and not security.mdg_ready_taken_v1(v_ready) then
      v_stranded := true;
      select o.content_sha256 into v_base from pipeline.source_check_outcomes o
       where o.entity_type = p_entity_type and o.entity_id = p_entity_id and o.domain = p_domain and o.scope_key = p_scope_key
         and o.id < v_ready and o.outcome in ('changed', 'unchanged', 'recovered') and o.content_sha256 is not null order by o.id desc limit 1;
    end if;
  end if;
  if p_outcome in ('changed', 'recovered') then
    if v_sha is null or nullif(p_detail->>'evidence_id', '') is null then raise exception 'INVALID_INPUT: a changed or recovered source needs its stored evidence and hash' using errcode = '22023'; end if;
    if v_sha = v_base then v_routed := 'UNCHANGED_EVIDENCE'; v_reason := 'same_hash_as_baseline';
    else v_routed := 'READY'; v_reason := p_outcome; end if;
  elsif p_outcome = 'unchanged' then
    if v_base is null then v_routed := 'CHANGES_UNAVAILABLE'; v_reason := 'no_comparable_baseline';
    elsif v_sha is distinct from v_base then v_routed := 'CHANGES_UNAVAILABLE'; v_reason := 'basis_mismatch';
    else v_routed := 'UNCHANGED_EVIDENCE'; v_reason := 'same_hash_as_baseline'; end if;
  elsif p_outcome in ('challenge', 'blocked') then v_routed := 'SOURCE_BLOCKED'; v_reason := p_outcome; v_sha := null;  -- never fingerprinted
  elsif p_outcome = 'soft_404' then v_routed := 'CHANGES_UNAVAILABLE'; v_reason := 'soft_404'; v_sha := null;
  elsif p_outcome = 'redirect' then v_routed := 'CHANGES_UNAVAILABLE'; v_reason := 'redirect_unverified'; v_sha := null;
  else v_routed := 'NO_URL_CRAWL_REQ'; v_reason := 'discovery_needed'; v_sha := null; end if;
  if v_stranded and p_outcome in ('changed', 'unchanged', 'recovered') and v_sha is not null and v_sha = v_ready_sha then
    v_routed := 'READY'; v_reason := 'baseline_not_written';
  end if;
  if v_routed in ('SOURCE_BLOCKED', 'CHANGES_UNAVAILABLE') then v_next := v_now + make_interval(days => v_days::int); end if;

  insert into pipeline.source_check_outcomes (entity_type, entity_id, domain, scope_key, outcome, routed, reason, field_mask, source_url, url_sha256, http_status,
                                              evidence_id, content_sha256, baseline_sha256, target_url, vendor_ref, next_probe_at, checked_at)
  values (p_entity_type, p_entity_id, p_domain, p_scope_key, p_outcome, v_routed, v_reason, v_mask, p_detail->>'source_url',
          case when p_detail ? 'source_url' then encode(sha256(convert_to(p_detail->>'source_url', 'UTF8')), 'hex') end,
          nullif(p_detail->>'http_status', '')::int, nullif(p_detail->>'evidence_id', '')::uuid, v_sha, v_base, p_detail->>'target_url',
          p_detail->>'vendor_ref', v_next, v_now)
  returning id into v_id;

  -- this actual outcome closes the key's open re-probe obligations (a late or duplicate completion changes nothing)
  update pipeline.source_probe_obligations o set completed_outcome_id = v_id, completed_at = v_now
   where o.entity_type = p_entity_type and o.entity_id = p_entity_id and o.domain = p_domain and o.scope_key = p_scope_key and o.completed_outcome_id is null;
  if v_next is not null then
    insert into pipeline.source_probe_obligations (outcome_id, entity_type, entity_id, domain, scope_key, routed, due_at)
    values (v_id, p_entity_type, p_entity_id, p_domain, p_scope_key, v_routed, v_next);
  end if;

  -- route the key's fields: held routes leave the ready set; READY clears the holds and marks the fields dirty for the existing evaluation
  if v_routed = 'SOURCE_BLOCKED' then
    update pipeline.entity_completeness c set source_blocked_mask = c.source_blocked_mask | v_mask, ready_mask = c.ready_mask & ~v_mask, updated_at = now()
     where c.entity_type = p_entity_type and c.entity_id = p_entity_id and c.domain = p_domain and c.scope_key = p_scope_key;
  elsif v_routed in ('CHANGES_UNAVAILABLE', 'NO_URL_CRAWL_REQ') then
    update pipeline.entity_completeness c set changes_unavailable_mask = c.changes_unavailable_mask | v_mask, ready_mask = c.ready_mask & ~v_mask, updated_at = now()
     where c.entity_type = p_entity_type and c.entity_id = p_entity_id and c.domain = p_domain and c.scope_key = p_scope_key;
  elsif v_routed = 'READY' then
    update pipeline.entity_completeness c set source_blocked_mask = c.source_blocked_mask & ~v_mask, changes_unavailable_mask = c.changes_unavailable_mask & ~v_mask, updated_at = now()
     where c.entity_type = p_entity_type and c.entity_id = p_entity_id and c.domain = p_domain and c.scope_key = p_scope_key;
    perform security.mdg_completeness_mark_v1(p_entity_type, p_entity_id, p_domain, e.scope_payload, e.country_id, e.target_mask, v_mask, 'source:' || p_outcome || ':' || v_id);
  else  -- UNCHANGED_EVIDENCE: an actual successful comparable check; the hold on these fields lifts, nothing is extracted
    update pipeline.entity_completeness c set source_blocked_mask = c.source_blocked_mask & ~v_mask, changes_unavailable_mask = c.changes_unavailable_mask & ~v_mask, updated_at = now()
     where c.entity_type = p_entity_type and c.entity_id = p_entity_id and c.domain = p_domain and c.scope_key = p_scope_key;
  end if;
  return jsonb_build_object('outcome_id', v_id, 'routed', v_routed, 'reason', v_reason, 'field_mask', v_mask, 'next_probe_at', v_next,
                            'discovery', v_routed = 'NO_URL_CRAWL_REQ', 'extract', v_routed = 'READY');
end $function$
;
comment on function security.mdg_source_outcome_v1(text, uuid, text, text, text, jsonb, timestamp with time zone) is
  'CF-247 s2155: routes a source check; a READY key no writer took is not the baseline (release 136 (a)).';

create or replace function security.mdg_stranded_reroute_v1(p_providers uuid[], p_apply boolean, p_reason text, p_lane text)
returns jsonb language plpgsql security definer set search_path to '' as $f$
-- CF-247 s2155 (COORD-S1 release 136 (b)): count, or re-route through security.mdg_source_outcome_v1, the fee and intake keys stranded by a READY
-- check no writer took. Writes no catalogue row; one receipt lists every key re-routed.
declare
  v_days int := greatest(1, security.pipeline_num_v1('mdg.stranded_lookback_days', 3)::int);
  v_max int := greatest(1, security.pipeline_num_v1('mdg.stranded_reroute_max_keys', 3000)::int);
  v_year int := extract(year from (now() at time zone 'Australia/Melbourne'))::int
                + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int;
  r record; v_keys jsonb := '[]'::jsonb; v_res jsonb; v_n int := 0; v_ready int := 0; v_other jsonb := '{}'::jsonb; v_event bigint;
  v_count jsonb; v_no_ev int := 0; v_rows jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(p_apply, false) and (nullif(btrim(p_reason), '') is null or nullif(btrim(p_lane), '') is null) then
    raise exception 'INVALID_INPUT: a reason and the lane are required to apply' using errcode = '22023';
  end if;
  -- no temporary table (a scheduled run may call this): the keys are held in one jsonb array
  select coalesce(jsonb_agg(jsonb_build_object('entity_type', l.entity_type, 'entity_id', l.entity_id, 'domain', l.domain, 'scope_key', l.scope_key,
                                               'provider_id', c.provider_id, 'last_sha', l.content_sha256, 'last_ev', l.evidence_id,
                                               'source_url', l.source_url, 'field_mask', l.field_mask, 'ready_id', rd.id)
                            order by c.provider_id, l.entity_id, l.domain, l.scope_key), '[]'::jsonb)
    into v_rows
    from (select distinct o.entity_type, o.entity_id, o.domain, o.scope_key from pipeline.source_check_outcomes o
           where o.routed = 'READY' and o.entity_type = 'course' and o.domain in ('fees', 'intakes')  -- fixed: the domains the cycle writers own
             and o.recorded_at > now() - make_interval(days => v_days)) kk
    join catalogue.courses c on c.id = kk.entity_id and c.lifecycle_status = 'active'
    cross join lateral (select o.* from pipeline.source_check_outcomes o
                         where o.entity_type = kk.entity_type and o.entity_id = kk.entity_id and o.domain = kk.domain and o.scope_key = kk.scope_key
                         order by o.id desc limit 1) l
    cross join lateral (select o.id from pipeline.source_check_outcomes o
                         where o.entity_type = kk.entity_type and o.entity_id = kk.entity_id and o.domain = kk.domain and o.scope_key = kk.scope_key
                           and o.routed = 'READY' order by o.id desc limit 1) rd
    join pipeline.entity_completeness e on e.entity_type = kk.entity_type and e.entity_id = kk.entity_id and e.domain = kk.domain and e.scope_key = kk.scope_key
   where (p_providers is null or c.provider_id = any (p_providers))
     and l.routed = 'UNCHANGED_EVIDENCE'
     and not security.mdg_ready_taken_v1(rd.id)
     and case kk.domain
           when 'fees' then not exists (select 1 from catalogue.course_fees f where f.course_id = kk.entity_id and f.status = 'active'
                                          and f.audience is not distinct from (e.scope_payload ->> 'audience')
                                          and f.fee_type is not distinct from (e.scope_payload ->> 'fee_type')
                                          and (e.scope_payload ->> 'fee_year' is null or f.fee_year = (e.scope_payload ->> 'fee_year')::int))
           else not exists (select 1 from catalogue.course_intakes i where i.course_id = kk.entity_id and i.status = 'active' and i.intake_year = v_year)
         end;
  select jsonb_build_object('keys', count(*), 'fees', count(*) filter (where x ->> 'domain' = 'fees'), 'intakes', count(*) filter (where x ->> 'domain' = 'intakes'),
                            'universities', count(distinct x ->> 'provider_id'), 'no_stored_evidence', count(*) filter (where x ->> 'last_ev' is null))
    into v_count from jsonb_array_elements(v_rows) x;
  if not coalesce(p_apply, false) then
    return jsonb_build_object('apply', false, 'stranded', v_count, 'lookback_days', v_days, 'max_keys', v_max);
  end if;
  for r in select x ->> 'entity_type' entity_type, (x ->> 'entity_id')::uuid entity_id, x ->> 'domain' domain, x ->> 'scope_key' scope_key,
                  x ->> 'last_sha' last_sha, x ->> 'last_ev' last_ev, x ->> 'source_url' source_url, x ->> 'field_mask' field_mask,
                  (x ->> 'ready_id')::bigint ready_id
             from jsonb_array_elements(v_rows) x loop
    if r.last_ev is null or r.last_sha is null then v_no_ev := v_no_ev + 1; continue; end if;
    exit when v_n >= v_max;
    v_res := security.mdg_source_outcome_v1(r.entity_type, r.entity_id, r.domain, r.scope_key, 'changed',
               jsonb_build_object('content_sha256', r.last_sha, 'evidence_id', r.last_ev, 'source_url', r.source_url, 'field_mask', r.field_mask::bigint));
    v_n := v_n + 1;
    if v_res ->> 'routed' = 'READY' then v_ready := v_ready + 1;
    else v_other := jsonb_set(v_other, array[coalesce(v_res ->> 'routed', 'none')], to_jsonb(coalesce((v_other ->> coalesce(v_res ->> 'routed', 'none'))::int, 0) + 1)); end if;
    v_keys := v_keys || jsonb_build_array(jsonb_build_object('course_id', r.entity_id, 'domain', r.domain, 'scope_key', r.scope_key,
                                                             'stranded_ready', r.ready_id, 'outcome_id', v_res -> 'outcome_id', 'routed', v_res ->> 'routed'));
  end loop;
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('pipeline', 'mdg_stranded_reroute', coalesce(array_to_string(p_providers, ','), 'all'),
          jsonb_build_object('by', p_lane, 'reason', p_reason, 'providers', to_jsonb(p_providers), 'stranded', v_count, 're_routed', v_n,
                             'ready', v_ready, 'other_routes', v_other, 'no_stored_evidence', v_no_ev, 'keys', v_keys,
                             'decision', 'COORD-S1 release 136 (b): keys stranded by a READY check no writer took are re-routed once, receipted'))
  returning id into v_event;
  return jsonb_build_object('apply', true, 'stranded', v_count, 're_routed', v_n, 'ready', v_ready, 'other_routes', v_other,
                            'no_stored_evidence', v_no_ev, 'left', greatest(0, (v_count ->> 'keys')::int - v_n - v_no_ev), 'receipt', v_event);
end $f$;
comment on function security.mdg_stranded_reroute_v1(uuid[], boolean, text, text) is
  'CF-247 s2155: count or re-route the fee and intake keys stranded by a READY check no writer took (release 136 (b)).';
revoke all on function security.mdg_stranded_reroute_v1(uuid[], boolean, text, text) from public, anon, authenticated;
