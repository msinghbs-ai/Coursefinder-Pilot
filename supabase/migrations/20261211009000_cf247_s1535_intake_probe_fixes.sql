-- CF-247 s1535 (S1-Build; consolidated prompt 2 Dec 2026 14:00 AEDT §3, first live probe run 15:00 AEDT): fixes from the first live run of s1534.
--   1. A refused Firecrawl spend (svc_fc_spend: credits_refused) is resource_blocked: the provider stays queued and is tried again from the next
--      Melbourne day. The worker reported it as HELD:BUDGET_GATE, which blocked 8 tier 0 pilot providers for good (brief: blocked is only for a
--      tier 2 or 3 provider that would need a paid call). Those 8 are queued again here.
--   2. Worker v1.0.85 (same release): months are read as periods only beside an intake word (intake-offering-v1.1; "may" and "1 January 2027"
--      were read as periods), and the reply counts "claimed" so the worker ledger counts done once.
-- G3 75/48 checked; locks and cron checked; nothing dropped or deleted.
-- Replaces: public.svc_intake_evidence_record_v1 (md5 b07518ab8c49a7146eb29cbec6dc8650): resource_blocked stays queued until the next day.
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the function edit

create temp table s1535_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job where active) cron_active;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 then raise exception 'pre-check: consumer API baseline is not 75/48: %', v; end if;
  if md5(pg_get_functiondef('public.svc_intake_evidence_record_v1(jsonb)'::regprocedure)) <> 'b07518ab8c49a7146eb29cbec6dc8650' then
    raise exception 'pre-check: svc_intake_evidence_record_v1 is not the s1534 definition';
  end if;
end $pre$;

create or replace function public.svc_intake_evidence_record_v1(p_payload jsonb)
returns jsonb language plpgsql volatile security definer set search_path = '' as $function$
declare v_prov uuid := (p_payload->>'provider_id')::uuid; v_fence int := (p_payload->>'fencing')::int; v_n int;
        v_outcome text := coalesce(p_payload->>'outcome', 'location_not_found'); v_reason text := coalesce(p_payload->>'reason_code', v_outcome);
        v_loc text := coalesce(p_payload->>'evidence_location', 'unknown'); v_cc text; s jsonb; pg jsonb; v_ev uuid; v_prop uuid; v_props int := 0;
        v_art text; v_revisit int := security.pipeline_num_v1('intake_evidence.revisit_days', 30)::int; v_hash text; v_ev_map jsonb := '{}'::jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required'; end if;
  if v_loc not in ('unknown','provider_calendar','apply_tab','admissions_page','handbook','admission_centre','provider_direct','true_terminal') then v_loc := 'unknown'; end if;
  update pipeline.provider_intake_evidence_queue q set updated_at = now()
   where q.provider_id = v_prov and q.fencing_generation = v_fence and q.state = 'leased';
  get diagnostics v_n = row_count;
  if v_n = 0 then  -- the lease was lost: the result is discarded, only the refusal is recorded
    insert into pipeline.intake_evidence_runs (provider_id, fencing, worker, outcome, reason_code, fc_credits, ms, detail)
    values (v_prov, coalesce(v_fence, -1), left(p_payload->>'worker', 80), 'discarded', 'fencing_rejected', coalesce((p_payload->>'fc_credits')::numeric, 0),
            (p_payload->>'ms')::int, jsonb_build_object('wanted_outcome', v_outcome));
    return jsonb_build_object('ok', false, 'code', 'STALE_CLAIM');
  end if;
  select k.iso_alpha2 into v_cc from catalogue.providers p join ref.countries k on k.id = p.country_id where p.id = v_prov;
  -- pages fetched by the probe become evidence
  for pg in select x from jsonb_array_elements(coalesce(p_payload->'pages', '[]'::jsonb)) x loop
    if nullif(pg->>'storage_path', '') is not null and pg->>'via' = 'firecrawl' then
      insert into pipeline.evidence_artifacts (entity_id, source_id, evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata)
      values (v_prov, security.coverage_sweep_source(v_prov), 'intake_evidence_page', pg->>'url', pg->>'storage_path', pg->>'sha256', 'text/markdown', now(),
              jsonb_build_object('s1534', true, 'via', pg->>'via', 'title', left(pg->>'title', 200)))
      returning id into v_ev;
      v_ev_map := v_ev_map || jsonb_build_object(pg->>'url', v_ev);
    elsif nullif(pg->>'evidence_id', '') is not null then
      v_ev_map := v_ev_map || jsonb_build_object(pg->>'url', pg->>'evidence_id');
    end if;
  end loop;
  -- statements with an explicit scope become proposals (brief §7.3)
  for s in select x from jsonb_array_elements(coalesce(p_payload->'statements', '[]'::jsonb)) x loop
    continue when coalesce(jsonb_array_length(s->'periods'), 0) = 0 or coalesce(jsonb_array_length(s->'levels'), 0) = 0
              or coalesce(btrim(s->>'quote'), '') = '' or coalesce(btrim(s->>'url'), '') = '' or (s->>'audience') not in ('international', 'all');
    v_ev := nullif(v_ev_map->>(s->>'url'), '')::uuid;
    continue when v_ev is null;
    v_hash := encode(extensions.digest(convert_to(coalesce(s->>'quote', '') || '|' || coalesce((s->'periods')::text, '') || '|' || coalesce((s->'levels')::text, ''), 'UTF8'), 'sha256'), 'hex');
    insert into pipeline.intake_offering_proposals (provider_id, url, evidence_id, content_hash, proposal)
    values (v_prov, s->>'url', v_ev, v_hash,
            jsonb_build_object('quote', s->>'quote', 'periods', s->'periods', 'levels', s->'levels', 'audience', s->>'audience', 'campus', s->'campus',
                               'evidence_id', v_ev, 'url', s->>'url', 'location', v_loc, 'title', left(s->>'title', 200)))
    on conflict (provider_id, content_hash) do nothing
    returning id into v_prop;
    if v_prop is not null then
      v_props := v_props + 1;
      insert into pipeline.intake_evidence_events (provider_id, evidence_kind, artefact_ref, proposal_id) values (v_prov, 'blanket_rule', s->>'url', v_prop);
      v_art := coalesce(v_art, v_ev::text);
    end if;
  end loop;
  if v_outcome = 'location_found' and v_props = 0 and v_loc in ('apply_tab', 'admission_centre') then
    insert into pipeline.intake_evidence_events (provider_id, evidence_kind, artefact_ref)
    values (v_prov, case when v_loc = 'apply_tab' then 'apply_tab_parse' else 'admission_centre_record' end, p_payload->>'artefact_url');
  end if;
  update pipeline.provider_intake_evidence_queue q
     set state = case when v_outcome = 'HELD:BUDGET_GATE' then 'blocked'
                      when v_outcome = 'resource_blocked' or v_reason in ('http_429_or_timeout', 'build_or_ci_error') then 'queued' else 'done' end,
         outcome = case when v_props > 0 then 'proposed' else v_outcome end,
         evidence_location = case when v_loc <> 'unknown' then v_loc else q.evidence_location end,
         artefact_ref = coalesce(v_art, nullif(p_payload->>'artefact_url', ''), q.artefact_ref),
         next_eligible_at = case when v_outcome = 'resource_blocked'  -- s1535: a refused spend is tried again from the next Melbourne day
                                   then (date_trunc('day', now() at time zone 'Australia/Melbourne') + interval '1 day') at time zone 'Australia/Melbourne'
                                 when v_reason in ('http_429_or_timeout', 'build_or_ci_error') then now() + interval '30 minutes'  -- fixed: transient retry wait
                                 when v_outcome = 'location_not_found' then now() + make_interval(days => v_revisit) else null end,
         leased_until = null, updated_at = now()
   where q.provider_id = v_prov and q.fencing_generation = v_fence;
  insert into pipeline.intake_evidence_runs (provider_id, fencing, worker, outcome, reason_code, evidence_location, docs_read, statements, proposals, fc_credits, ai_usd, ms, detail)
  values (v_prov, v_fence, left(p_payload->>'worker', 80), case when v_props > 0 then 'proposed' else v_outcome end, v_reason, v_loc,
          coalesce((p_payload->>'docs_read')::int, 0), coalesce(jsonb_array_length(p_payload->'statements'), 0), v_props,
          coalesce((p_payload->>'fc_credits')::numeric, 0), 0, (p_payload->>'ms')::int,
          jsonb_strip_nulls(jsonb_build_object('error', left(p_payload->>'error', 500), 'pages', (select jsonb_agg(jsonb_build_object('url', x->>'url', 'via', x->>'via', 'http', x->'http'))
                                                                                         from jsonb_array_elements(coalesce(p_payload->'pages', '[]'::jsonb)) x),
                                               'unscoped', p_payload->'unscoped')));
  return jsonb_build_object('ok', true, 'proposals', v_props);
end $function$;

-- the providers blocked only because a spend was refused go back to the queue
update pipeline.provider_intake_evidence_queue q
   set state = 'queued', outcome = 'resource_blocked', next_eligible_at = null, updated_at = now()
 where q.state = 'blocked' and q.outcome = 'HELD:BUDGET_GATE' and security.fc_provider_tier_v1(q.provider_id) in (0, 1)
   and exists (select 1 from pipeline.intake_evidence_runs r where r.provider_id = q.provider_id and r.detail->>'error' = 'credits_refused');

do $post$
declare b record; v jsonb := security.consumer_api_check_v1();
begin
  select * into b from s1535_before;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 then raise exception 'post-check: consumer API changed'; end if;
  if (select count(*) from pipeline.manual_locks) <> b.locks or (select count(*) from cron.job where active) <> b.cron_active then raise exception 'post-check: locks or cron changed'; end if;
  if exists (select 1 from pipeline.provider_intake_evidence_queue q where q.state = 'blocked' and q.outcome = 'HELD:BUDGET_GATE' and security.fc_provider_tier_v1(q.provider_id) in (0, 1)) then
    raise exception 'post-check: a tier 0 or 1 provider is still budget-blocked';
  end if;
end $post$;
