CREATE OR REPLACE FUNCTION security.gap_controller_tick_v2(p_pairs integer DEFAULT NULL::integer, p_seconds numeric DEFAULT NULL::numeric, p_provider_cap integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_year integer := security.d74_reporting_year_v1();
  v_t0 timestamptz := clock_timestamp();
  v_cutoff timestamptz := clock_timestamp() + make_interval(secs => coalesce(p_seconds, security.pipeline_num_v1('gap.run_seconds', 45)));
  v_limit integer := coalesce(p_pairs, security.pipeline_num_v1('gap.pairs_per_run', 1500)::integer);
  v_cap integer := coalesce(p_provider_cap, security.pipeline_num_v1('gap.provider_cap_per_pass', 300)::integer);
  v_w_unseen numeric := greatest(security.pipeline_num_v1('gap.share_unseen_pct', 50), 1);
  v_w_retry numeric := greatest(security.pipeline_num_v1('gap.share_retry_pct', 20), 1);
  v_w_recheck numeric;
  v_recheck interval := make_interval(hours => security.pipeline_num_v1('gap.recheck_hours', 24)::integer);  -- read once, not per row
  v_backoff numeric := security.pipeline_num_v1('gap.read_backoff_minutes', 60);
  v_max integer := security.pipeline_num_v1('gap.read_max_attempts', 3)::integer;
  v_slot text; v_reason text; v_target text;
  v_reads_left integer := security.pipeline_num_v1('gap.reads_per_run', 200)::integer;
  v_l4_left integer := security.pipeline_num_v1('gap.layer4_per_run', 40)::integer;
  v_words jsonb := coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'gap.priority_title_words'), '[]'::jsonb);
  v_countries jsonb := coalesce((select s.value from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'gap.priority_entry_countries'), '[]'::jsonb);
  v_tiers text[] := array(select jsonb_array_elements_text(coalesce((select s.value from pipeline.platform_toolset_settings s
                       where s.toolset_key = 'pipeline' and s.key = 'gap.priority_tiers'), '[]'::jsonb)));
  v_build text := security.gap_read_intended_build_v1('fields_v1');
  v_lists jsonb := '{}'::jsonb; v_done_providers uuid[] := '{}'; v_cal_providers uuid[] := '{}';
  v_reads jsonb := '{}'::jsonb; v_keys jsonb := '{}'::jsonb; v_mapsha jsonb := '{}'::jsonb; v_subs jsonb := '[]'::jsonb; v_counts jsonb := '{}'::jsonb;
  v_classes jsonb := jsonb_build_object('unseen', 0, 'retry', 0, 'recheck', 0);
  v_receipts jsonb := '{}'::jsonb; v_settle jsonb; v_pairs_by_key jsonb := '{}'::jsonb; v_prov jsonb := '{}'::jsonb;
  v_contracts integer := 0; v_targets integer := 0; v_shared integer := 0; v_waiting integer := 0; v_already integer := 0; v_held_back integer := 0;
  v_considered integer := 0; v_skipped integer := 0; v_closed integer := 0; v_resolved integer := 0;
  v_cur_p uuid; v_cur_c uuid; v_cur_a text; v_rot uuid; v_last_p uuid; v_last_c uuid; v_last_a text; v_last_rot uuid;
  p record; d jsonb; s record; v_pl jsonb; v_flag record; v_exec jsonb; r record; v_res jsonb; v_ids uuid[];
  v_ev uuid; v_sha text; v_key text; v_rc record; v_job uuid; v_state text; v_rn jsonb; e uuid; v_sel_ms integer;
  v_part text; v_rk text; v_seed jsonb; v_seeds jsonb := '{}'::jsonb; v_cfg jsonb; v_st0 text;  -- s2015
begin
  if not pg_try_advisory_xact_lock(hashtext('gap-controller-tick')) then return jsonb_build_object('busy', true); end if;
  v_w_recheck := greatest(100 - v_w_unseen - v_w_retry, 1);
  -- stale-work recovery first: each open read receipt against its own reader job
  v_settle := security.gap_read_settle_v1(null);
  select c.provider_id, c.course_id, c.attribute into v_cur_p, v_cur_c, v_cur_a from pipeline.gap_controller_cursor c where c.name = 'recheck';
  select c.provider_id into v_rot from pipeline.gap_controller_cursor c where c.name = 'rotation';
  for p in
    with pairs as (
      select cc.course_id, cc.provider_id, cc.tier, a.attribute
        from pipeline.course_completeness cc
        join catalogue.courses co on co.id = cc.course_id and co.lifecycle_status = 'active' and co.open_to_international
        cross join lateral unnest(cc.missing) a(attribute)
        join pipeline.closure_fields f on f.attribute = a.attribute and f.active
      union
      select cc.course_id, cc.provider_id, cc.tier, f.attribute
        from pipeline.course_completeness cc
        join catalogue.courses co on co.id = cc.course_id and co.lifecycle_status = 'active' and co.open_to_international
        join pipeline.closure_fields f on f.active and f.year_list and not (f.attribute = any (cc.missing))
       where not security.field_closure_admitted_v1(cc.course_id, f.field, v_year)
    ), cand as materialized (
      select x.course_id, x.provider_id, x.attribute, st.fingerprint, st.action prior_action,
             case when st.course_id is null then 1 when st.fingerprint = 'retry' then 2 else 3 end cls,
             exists (select from jsonb_array_elements_text(v_words) w
                      where co.canonical_title ~* ('\m' || regexp_replace(w, '([^[:alnum:] ])', '\\\1', 'g') || '\M')) w,
             (x.attribute = 'academic_entry' and exists (select from jsonb_array_elements_text(v_countries) cn
                where not exists (select from catalogue.course_entry_requirements ce join ref.countries rc on rc.id = ce.country_id
                                   where ce.course_id = x.course_id and ce.status = 'active' and rc.iso_alpha2 = upper(cn)))) cn,
             coalesce(array_position(v_tiers, x.tier), cardinality(v_tiers) + 1) tp
        from pairs x
        join catalogue.courses co on co.id = x.course_id
        left join pipeline.gap_controller_state st on (st.course_id, st.attribute, st.reporting_year) = (x.course_id, x.attribute, v_year)
       where st.course_id is null or st.fingerprint = 'retry' or st.checked_at < now() - v_recheck
    ), ranked as materialized (
      -- Cap applies separately to unseen and retry. The recheck cursor must never jump over a capped tuple.
      select c.*, row_number() over (partition by c.cls, c.provider_id order by c.w desc, c.cn desc, c.tp, c.course_id, c.attribute) prov_rank
        from cand c
    ), ordered as (
      select o.*, row_number() over (partition by o.cls order by
               case when o.cls = 3 then 0 when o.w then 0 else 1 end,
               case when o.cls = 3 then 0 when o.cn then 0 else 1 end,
               case when o.cls = 3 then 0 else o.tp end,
               case when o.cls = 3 then 0 else o.prov_rank end,
               case when o.cls = 3 then coalesce((o.provider_id, o.course_id, o.attribute) <= (v_cur_p, v_cur_c, v_cur_a), false)
                    else coalesce(o.provider_id <= v_rot, false) end,
               o.provider_id, o.course_id, o.attribute) class_rank
        from ranked o
       where o.cls = 3 or o.prov_rank <= v_cap
    )
    select o.course_id, o.provider_id, o.attribute, o.fingerprint, o.prior_action, o.cls
      from ordered o
     order by o.class_rank::numeric / case o.cls when 1 then v_w_unseen when 2 then v_w_retry else v_w_recheck end, o.cls
     limit v_limit
  loop
    v_sel_ms := coalesce(v_sel_ms, (extract(epoch from clock_timestamp() - v_t0) * 1000)::integer);  -- settle + selection time
    exit when clock_timestamp() >= v_cutoff;
    v_considered := v_considered + 1;
    v_classes := jsonb_set(v_classes, array[case p.cls when 1 then 'unseen' when 2 then 'retry' else 'recheck' end],
                           to_jsonb((v_classes->>(case p.cls when 1 then 'unseen' when 2 then 'retry' else 'recheck' end))::int + 1));
    if p.cls = 3 then v_last_p := p.provider_id; v_last_c := p.course_id; v_last_a := p.attribute;
    else
      v_last_rot := p.provider_id;
      v_prov := jsonb_set(v_prov, array[p.provider_id::text], to_jsonb(coalesce((v_prov->>(p.provider_id::text))::int, 0) + 1));
    end if;
    if not v_lists ? p.provider_id::text then
      v_lists := v_lists || jsonb_build_object(p.provider_id::text, security.gap_provider_lists_v1(p.provider_id, v_year));
    end if;
    v_pl := v_lists->(p.provider_id::text);
    d := security.gap_decide_v1(p.course_id, p.attribute, v_year, v_pl);
    continue when d is null;
    -- A previously full page can become eligible again without a content or mapping change.
    -- Check only the affected pair on its scheduled revisit.
    if p.fingerprint is not distinct from d->>'fingerprint' and not exists (
      select 1 from pipeline.gap_controller_state prev
       where (prev.course_id, prev.attribute, prev.reporting_year) = (p.course_id, p.attribute, v_year)
         and prev.executed->>'receipt_state' = 'skipped_filled'
         and d->>'action' = 'queue_read' and nullif(d->>'page_evidence_id','') is not null
    ) and not exists (  -- CF-247 s2030: a queue_read marker from before read contracts names no receipt; it is not a completed read
      select 1 from pipeline.gap_controller_state prev
       where (prev.course_id, prev.attribute, prev.reporting_year) = (p.course_id, p.attribute, v_year)
         and prev.action = 'queue_read' and prev.executed ? 'queued' and not (prev.executed ? 'receipt')
         and d->>'action' = 'queue_read' and nullif(d->>'page_evidence_id','') is not null
    ) then
      update pipeline.gap_controller_state set checked_at = now() where (course_id, attribute, reporting_year) = (p.course_id, p.attribute, v_year);
      v_skipped := v_skipped + 1;
      continue;
    end if;
    v_exec := null;
    -- the one action
    if d->>'action' = 'resolve' then
      update pipeline.course_field_absence a set resolved_at = now() where a.course_id = p.course_id and a.field = d->>'field' and a.resolved_at is null;
      v_resolved := v_resolved + 1;
    elsif d->>'action' = 'queue_read' then
      v_ev := nullif(d->>'page_evidence_id', '')::uuid;
      if v_ev is null then
        d := jsonb_set(d, '{fingerprint}', '"retry"');
      else
        -- s1939: the read contract (stored page, its bytes, route, year, effective mapping, intended build); one read and one charge per contract
        if not v_mapsha ? p.provider_id::text then
          v_mapsha := v_mapsha || jsonb_build_object(p.provider_id::text, security.d74_current_shas_v1(p.provider_id, v_year));
        end if;
        v_part := p.provider_id::text || '/' || p.attribute;  -- s2015: the field's effective configuration (security.field_effective_config_v1)
        if not v_mapsha ? v_part then
          v_mapsha := v_mapsha || jsonb_build_object(v_part, coalesce(security.field_effective_config_v1(p.provider_id, p.attribute, v_year, v_mapsha->(p.provider_id::text)), 'null'::jsonb));
        end if;
        v_cfg := v_mapsha->v_part;
        select ea.content_hash into v_sha from pipeline.evidence_artifacts ea where ea.id = v_ev;
        v_key := security.gap_read_contract_v1(p.provider_id, v_ev, v_sha, 'fields_v1', v_year, nullif(v_cfg->>'digest', ''), v_build);
        select rr.state, rr.job_id, rr.next_eligible_at, rr.reason into v_rc from pipeline.gap_read_receipts rr where rr.contract_key = v_key;
        if v_rc.state is null and jsonb_typeof(v_cfg) = 'object' then  -- s2015: selective recovery from a verified equivalent receipt; no blanket replay
          v_seed := security.gap_read_seed_v1(v_key, p.provider_id, v_ev, v_sha, v_year, v_build, v_cfg);
          v_seeds := jsonb_set(v_seeds, array[v_seed->>'outcome'], to_jsonb(coalesce((v_seeds->>(v_seed->>'outcome'))::int, 0) + 1));
          if v_seed->>'outcome' = 'baseline_only' then
            select rr.state, rr.job_id, rr.next_eligible_at, rr.reason into v_rc from pipeline.gap_read_receipts rr where rr.contract_key = v_key;
          elsif v_seed->>'outcome' = 'await_comparable_evidence' then
            v_rc.state := 'parked'; v_rc.reason := 'AWAIT_COMPARABLE_EVIDENCE';  -- isolated for reconciliation, not read
          end if;
        end if;
        v_slot := p.provider_id::text || '/' || v_ev::text || '/' || coalesce(v_cfg->>'content_sha', '');
        -- A skip is not a completed read. Reopen it if the page needs work again.
        if v_rc.state = 'skipped_filled' and (security.read_needed_v1(v_ev, 'fields_v1')->>'decision') is distinct from 'already_filled_skip' then
          v_rc.state := 'due';
        end if;
        if v_rc.state in ('attached', 'already_queued') then
          v_exec := jsonb_build_object('queued', v_ev, 'receipt', v_key, 'job', v_rc.job_id, 'waiting_on_job', true);
          v_waiting := v_waiting + 1;
        elsif v_rc.state in ('done', 'reused', 'skipped_filled') then
          v_exec := jsonb_build_object('receipt', v_key, 'receipt_state', v_rc.state)
                    || case when v_rc.state = 'skipped_filled' then jsonb_build_object('page_skipped', v_ev, 'target_outcome', 'skipped_unresolved', 'reason', 'PAGE_SKIP_DOES_NOT_PROVE_TARGET')
                            else jsonb_build_object('already_read', v_key) end;
          v_already := v_already + 1;
        elsif v_rc.state = 'parked' then
          v_exec := jsonb_build_object('receipt', v_key, 'parked', v_key, 'reason', v_rc.reason);
          v_already := v_already + 1;
        elsif v_rc.state in ('failed_backoff', 'not_attached') then
          d := jsonb_set(d, '{fingerprint}', '"backoff"');
          v_exec := jsonb_build_object('receipt', v_key, 'backoff', v_key, 'until', v_rc.next_eligible_at, 'reason', v_rc.reason);
          v_held_back := v_held_back + 1;
        elsif v_keys ? v_slot then
          if v_key is distinct from v_keys->v_slot->>'key' then  -- s2015: another field contract served by the same read
            v_keys := jsonb_set(v_keys, array[v_slot, 'more'], coalesce(v_keys->v_slot->'more', '{}'::jsonb) || jsonb_build_object(v_key, v_cfg));
          end if;
          v_exec := jsonb_build_object('planned', v_ev, 'receipt', v_key, 'shared', true);  -- another pair of this run already planned the page
          v_shared := v_shared + 1;
        elsif v_reads_left > 0 then
          v_rk := p.provider_id::text || '|' || coalesce(v_cfg->>'content_sha', '');  -- s2015: one read per university and active mapping content
          v_reads := jsonb_set(v_reads, array[v_rk], coalesce(v_reads->v_rk, '[]'::jsonb) || jsonb_build_array(v_ev));
          v_keys := v_keys || jsonb_build_object(v_slot, jsonb_build_object('key', v_key, 'sha', v_sha, 'cfg', v_cfg));
          v_reads_left := v_reads_left - 1;
          v_contracts := v_contracts + 1;
          v_exec := jsonb_build_object('planned', v_ev, 'receipt', v_key);  -- "queued" only once the submit attached it
        else
          v_key := null;
          d := jsonb_set(d, '{fingerprint}', '"retry"');  -- no read left this run: decided again next run
        end if;
        if v_key is not null then
          v_target := case when v_rc.state in ('done', 'reused') then 'read'
                           when v_rc.state = 'skipped_filled' then 'skipped_unresolved'
                           when v_rc.state = 'parked' then 'parked' else 'pending' end;
          insert into pipeline.gap_read_targets(contract_key, course_id, attribute, reporting_year, outcome, updated_at)
          values (v_key, p.course_id, p.attribute, v_year, v_target, now())
          on conflict (contract_key, course_id, attribute, reporting_year) do update set outcome = excluded.outcome, updated_at = now()
           where pipeline.gap_read_targets.outcome is distinct from excluded.outcome;
          v_targets := v_targets + 1;
          if v_keys ? v_slot then  -- this run's own pairs of the contract (their record is completed after the submit)
            v_pairs_by_key := jsonb_set(v_pairs_by_key, array[v_key],
                                        coalesce(v_pairs_by_key->v_key, '[]'::jsonb) || jsonb_build_array(jsonb_build_array(p.course_id, p.attribute)));
          end if;
        end if;
      end if;
    elsif d->>'action' = 'recapture_declared_view' then
      -- v7.2 close item 2: re-capture through the declared international view; page text and fields reads follow the stored copy
      v_exec := security.declared_view_capture_v1(p.provider_id, p.course_id, d->>'link_url', v_year, 'gap-controller');
      if v_exec->>'skipped' = 'daily_cap' then d := jsonb_set(d, '{fingerprint}', '"capped"'); end if;  -- decided again at its next check
    elsif d->>'action' = 'calendar_decision' and not (p.provider_id = any (v_cal_providers)) and v_l4_left > 0 then
      v_cal_providers := v_cal_providers || p.provider_id;
      select x.state into v_flag from pipeline.enrichment_flags x
       where x.entity = 'provider' and x.entity_key = p.provider_id::text and x.field = 'intakes' and x.reason_code = 'calendar_decision_needed';
      if v_flag.state is distinct from 'raised' then
        v_exec := security.flag_raise_v1('provider', p.provider_id::text, p.provider_id, 'intakes', 'calendar_decision_needed',
          'Intakes for ' || v_year || ' are refused for their calendar (' || coalesce(d->'inputs'->>'d74', '') || '): an approved calendar decision for the year is needed.',
          'hard', 'gap-controller', 'auto', jsonb_build_object('by', 'gap-controller (PR-A A10)', 'reporting_year', v_year, 'reason', d->'inputs'->>'d74', 'course_id', p.course_id),
          md5(p.provider_id::text || '|' || v_year || '|' || coalesce(d->'inputs'->>'d74', '')), null);
        v_l4_left := v_l4_left - 1;
      end if;
    elsif d->>'action' = 'layer4' and v_l4_left > 0 then
      v_exec := security.flag_raise_v1('course', p.course_id::text, p.provider_id, d->>'field', 'd74_refused',
        coalesce(d->>'reason', 'D74 refusal') || ': a person decides.', 'hard', 'gap-controller', 'auto',
        jsonb_build_object('by', 'gap-controller (PR-A A10)', 'reporting_year', v_year, 'inputs', d->'inputs'), d->>'fingerprint', null);
      v_l4_left := v_l4_left - 1;
    end if;
    -- not offered: missing from both the checked year lists and the checked course finder; Layer 4 decides
    if (d->>'in_list')::boolean is false and (d->>'in_finder')::boolean is false and d->>'link_url' is not null and v_l4_left > 0 then
      select x.state, x.input_mark into v_flag from pipeline.enrichment_flags x
       where x.entity = 'course' and x.entity_key = p.course_id::text and x.field = 'official_url' and x.reason_code = 'not_offered';
      if not coalesce(v_flag.state = 'raised' or (v_flag.state is not null and v_flag.input_mark is not distinct from v_pl->>'fingerprint'), false) then
        perform security.flag_raise_v1('course', p.course_id::text, p.provider_id, 'official_url', 'not_offered',
          'Not in the university''s own ' || v_year || ' list (' || coalesce(v_pl->>'list_keys', '') || ') and not in its course finder (read '
            || to_char((v_pl->>'finder_read_at')::timestamptz at time zone 'Australia/Melbourne', 'DD Mon YYYY') || '). Raised for Layer 4: approval retires the course.',
          'hard', 'gap-controller', 'auto',
          jsonb_build_object('by', 'gap-controller (PR-A A10)', 'reporting_year', v_year, 'lists', v_pl->'lists', 'course_finder_read_at', v_pl->'finder_read_at',
                             'checked', d->>'link_url', 'finding', 'not in the year lists and not in the course finder'),
          v_pl->>'fingerprint', null);
        v_l4_left := v_l4_left - 1;
        v_exec := coalesce(v_exec, '{}'::jsonb) || jsonb_build_object('not_offered_raised', true);
      end if;
    end if;
    -- the recorded outcome: one absence row (a reader's verified verdict is never overwritten)
    if d->>'action' not in ('resolve', 'held', 'layer4') and d->>'class' is not null then
      insert into pipeline.course_field_absence as a (course_id, field, absence_class, evidence_id, content_hash, reader_version, confidence, reason,
                                                      next_eligible_at, reeval_trigger, item_id, classified_at, resolved_at, reporting_year)
      select p.course_id, d->>'field', d->>'class', nullif(d->>'evidence_id', '')::uuid,
             (select e2.content_hash from pipeline.evidence_artifacts e2 where e2.id = nullif(d->>'evidence_id', '')::uuid),
             'gap-controller-v1', null, left(coalesce(d->>'reason', ''), 300), null, k.reeval_trigger, null, now(), null, v_year
        from pipeline.field_absence_classes k where k.code = d->>'class'
      on conflict (course_id, field) do update
         set absence_class = excluded.absence_class, evidence_id = excluded.evidence_id, content_hash = excluded.content_hash,
             reader_version = excluded.reader_version, reason = excluded.reason, reeval_trigger = excluded.reeval_trigger, item_id = null,
             classified_at = now(), resolved_at = null, reporting_year = excluded.reporting_year
       where a.resolved_at is not null or a.reader_version = 'gap-controller-v1'
          or not coalesce((select k2.verified_negative from pipeline.field_absence_classes k2 where k2.code = a.absence_class), false);
      v_closed := v_closed + case when d->>'action' = 'closed' then 1 else 0 end;
    end if;
    insert into pipeline.gap_controller_state(course_id, attribute, reporting_year, provider_id, action, outcome_class, reason, fingerprint, inputs, executed,
                                              decided_at, checked_at, resolved_at)
    values (p.course_id, p.attribute, v_year, p.provider_id, d->>'action', d->>'class', d->>'reason', d->>'fingerprint', d->'inputs', v_exec, now(), now(),
            case when d->>'action' = 'resolve' then now() end)
    on conflict (course_id, attribute, reporting_year) do update
       set provider_id = excluded.provider_id, action = excluded.action, outcome_class = excluded.outcome_class, reason = excluded.reason,
           fingerprint = excluded.fingerprint, inputs = excluded.inputs, executed = excluded.executed, decided_at = now(), checked_at = now(),
           resolved_at = excluded.resolved_at;
    v_counts := jsonb_set(v_counts, array[d->>'action'], to_jsonb(coalesce((v_counts->>(d->>'action'))::integer, 0) + 1));

    -- online only on its own page (once per university a run): a Layer 4 proposal naming the governed correction, never set here
    if not (p.provider_id = any (v_done_providers)) then
      v_done_providers := v_done_providers || p.provider_id;
      for r in
        select c.id course_id, rr.evidence_id, rr.sha, rr.url, rr.delivery
          from catalogue.courses c
          join lateral (
            select r2.evidence_id, ea.content_hash sha, ea.source_url url, r2.output->'delivery' delivery
              from catalogue.course_links l
              join pipeline.evidence_artifacts ea on ea.id = l.evidence_id and ea.storage_path is not null
              join pipeline.reader_job_results r2 on r2.evidence_id = ea.id and r2.route = 'fields_v1' and r2.status = 'ok'
               and r2.evidence_sha256 is not distinct from ea.content_hash
             where l.course_id = c.id and l.link_type = 'official_course' and l.status = 'active'
             order by r2.recorded_at desc limit 1) rr on true
         where c.provider_id = p.provider_id and c.lifecycle_status = 'active' and c.open_to_international
           and jsonb_typeof(rr.delivery) = 'array' and jsonb_array_length(rr.delivery) = 1 and rr.delivery->>0 = 'online'
           and not exists (select from pipeline.enrichment_flags x where x.entity = 'course' and x.entity_key = c.id::text and x.field = 'international'
                             and x.reason_code = 'online_only_own_page' and (x.state = 'raised' or x.input_mark is not distinct from rr.sha))
         order by c.id
      loop
        exit when v_l4_left <= 0;
        perform security.flag_raise_v1('course', r.course_id::text, p.provider_id, 'international', 'online_only_own_page',
          'The course''s own page offers it online only. Proposed for the Platform Admin: record it not for international students through the governed correction.',
          'hard', 'gap-controller', 'auto',
          jsonb_build_object('by', 'gap-controller (PR-A A10)', 'evidence_id', r.evidence_id, 'sha256', r.sha, 'checked', r.url, 'delivery', r.delivery,
                             'proposed', jsonb_build_object('route', 'security.course_fact_correct_v1', 'kind', 'open_to_international', 'value', false,
                                                            'evidence_id', r.evidence_id, 'approved_ref', 'the Layer 4 decision on this item')),
          r.sha, null);
        v_l4_left := v_l4_left - 1;
        v_counts := jsonb_set(v_counts, '{online_only_proposed}', to_jsonb(coalesce((v_counts->>'online_only_proposed')::integer, 0) + 1));
      end loop;
    end if;
  end loop;

  -- one stored-copy read submission per university ($0: the stored copies, the university's qualified or active mapping); s1939: every page's
  -- answer is resolved into its receipt, and its pairs are "queued" only when a job holds it
  for s in select split_part(key, '|', 1) provider_id, split_part(key, '|', 2) part, value ids from jsonb_each(v_reads) loop
    v_ids := array(select distinct x::uuid from jsonb_array_elements_text(s.ids) x);
    v_res := null;
    begin
      v_res := public.svc_ondemand_submit_v1(s.provider_id::uuid, 'fields_v1', v_ids, null, security.field_partition_mapping_v1(s.provider_id::uuid, s.part), v_year,
                 format('PR-A A10 gap controller: %s stored own page(s) not read on the intended build and mapping for %s', cardinality(v_ids), v_year));
      v_subs := v_subs || jsonb_build_array(jsonb_build_object('provider_id', s.provider_id, 'content_sha', nullif(s.part, ''), 'items', cardinality(v_ids), 'jobs', v_res->'jobs',
                                                               'read', v_res->'read', 'reused', v_res->'reused', 'already_queued', v_res->'already_queued',
                                                               'already_filled_skip', v_res->'already_filled_skip'));
    exception when others then
      v_subs := v_subs || jsonb_build_array(jsonb_build_object('provider_id', s.provider_id, 'items', cardinality(v_ids), 'refused', left(sqlerrm, 300)));
    end;
    foreach e in array v_ids loop
      v_slot := s.provider_id || '/' || e::text || '/' || s.part;
      v_key := v_keys->v_slot->>'key';
      v_job := null; v_state := null; v_rn := null;
      if v_res is null then
        v_state := 'failed_backoff';
      else
        select m.job_id into v_job from pipeline.reader_job_manifests m
         where m.job_id in (select (x #>> '{}')::uuid from jsonb_array_elements(coalesce(v_res->'jobs', '[]'::jsonb)) x)
           and m.items @> jsonb_build_array(jsonb_build_object('evidence_id', e)) limit 1;
        if v_job is not null then
          v_state := case when coalesce(v_res->'reuse_jobs', '[]'::jsonb) @> jsonb_build_array(v_job) then 'reused' else 'attached' end;
        else
          select m.job_id into v_job from pipeline.reader_job_manifests m
           where m.job_id in (select (x #>> '{}')::uuid from jsonb_array_elements(coalesce(v_res->'already_queued_jobs', '[]'::jsonb)) x)
             and m.items @> jsonb_build_array(jsonb_build_object('evidence_id', e)) limit 1;
          if v_job is not null then v_state := 'already_queued';
          else
            v_rn := security.read_needed_v1(e, 'fields_v1');
            v_state := case when v_rn->>'decision' = 'already_filled_skip' then 'skipped_filled' else 'not_attached' end;
          end if;
        end if;
      end if;
      v_st0 := v_state;
      for v_key, v_cfg in select z.k, z.c from (select v_keys->v_slot->>'key' k, v_keys->v_slot->'cfg' c, 0 o
                                               union all select m.key, m.value, 1 from jsonb_each(coalesce(v_keys->v_slot->'more', '{}'::jsonb)) m) z
                          order by z.o loop  -- s2015: every field contract this read serves
      v_state := v_st0;
      insert into pipeline.gap_read_receipts as g (contract_key, provider_id, evidence_id, evidence_sha256, route, reporting_year, mapping_sha256, reader_build,
                                                   state, token, job_id, attempts, next_eligible_at, reason, detail, settled_at)
      values (v_key, s.provider_id::uuid, e, v_keys->v_slot->>'sha', 'fields_v1', v_year, nullif(v_cfg->>'digest', ''), v_build,
              v_state, 1, v_job, 0, null,
              case when v_state = 'failed_backoff' then 'SUBMIT_REFUSED' when v_state = 'not_attached' then 'NOT_ATTACHED:' || coalesce(v_rn->>'decision', '') end,
              jsonb_build_object('submitted_at', now(), 'effective', v_cfg) || case when v_rn is not null then jsonb_build_object('read_needed', v_rn) else '{}'::jsonb end,
              case when v_state in ('reused', 'skipped_filled') then now() end)
      on conflict (contract_key) do update
         set state = excluded.state, token = g.token + 1, job_id = excluded.job_id,
              last_checked_at = clock_timestamp(), next_eligible_at = null,
             reason = excluded.reason, detail = g.detail || excluded.detail || jsonb_build_object('previous_job', g.job_id, 'previous_state', g.state),
             updated_at = now(), settled_at = excluded.settled_at
       returning g.reason into v_reason;
      if v_state in ('failed_backoff', 'not_attached') then
        v_state := security.gap_read_failure_v1(v_key, v_state, v_reason, v_max, v_backoff);
        v_receipts := jsonb_set(v_receipts, array[v_state], to_jsonb(coalesce((v_receipts->>v_state)::int, 0) + 1));
        continue;
      end if;
      v_receipts := jsonb_set(v_receipts, array[v_state], to_jsonb(coalesce((v_receipts->>v_state)::integer, 0) + 1));
      -- the pairs of this contract: queued only when a job holds the page; reused reads are decided again at once and skipped targets remain open until their next check; failures wait
      update pipeline.gap_read_targets t set outcome = case v_state when 'reused' then 'read' when 'skipped_filled' then 'skipped_unresolved' else t.outcome end,
             updated_at = now()
       where t.contract_key = v_key and t.outcome = 'pending';
      update pipeline.gap_controller_state g
         set executed = coalesce(g.executed, '{}'::jsonb) - 'planned' - 'shared'
                        || case when v_state in ('attached', 'already_queued') then jsonb_build_object('queued', e, 'job', v_job) else '{}'::jsonb end
                        || jsonb_build_object('receipt', v_key, 'receipt_state', v_state)
                        || case when v_state = 'skipped_filled'
                                then jsonb_build_object('page_skipped', e, 'target_outcome', 'skipped_unresolved', 'reason', 'PAGE_SKIP_DOES_NOT_PROVE_TARGET')
                                else '{}'::jsonb end,
              fingerprint = case when v_state = 'reused' then 'retry' else g.fingerprint end
        from jsonb_array_elements(coalesce(v_pairs_by_key->v_key, '[]'::jsonb)) x
       where g.executed->>'receipt' = v_key and g.course_id = (x->>0)::uuid and g.attribute = x->>1 and g.reporting_year = v_year;
      end loop;  -- s2015: field contracts
    end loop;
  end loop;

  -- the cursor commits with the outcomes: a lost run is replayed from the last committed tuple
  if v_last_p is not null then
    insert into pipeline.gap_controller_cursor(name, provider_id, course_id, attribute, passes, updated_at) values ('recheck', v_last_p, v_last_c, v_last_a, 1, now())
    on conflict (name) do update set provider_id = excluded.provider_id, course_id = excluded.course_id, attribute = excluded.attribute,
       passes = pipeline.gap_controller_cursor.passes
                + case when (excluded.provider_id, excluded.course_id, excluded.attribute)
                            < (pipeline.gap_controller_cursor.provider_id, pipeline.gap_controller_cursor.course_id, pipeline.gap_controller_cursor.attribute) then 1 else 0 end,
       updated_at = now();
  end if;
  if v_last_rot is not null then
    insert into pipeline.gap_controller_cursor(name, provider_id, updated_at) values ('rotation', v_last_rot, now())
    on conflict (name) do update set provider_id = excluded.provider_id, updated_at = now();
  end if;

  insert into pipeline.gap_controller_runs(reporting_year, considered, skipped_unchanged, closed, resolved, actions, submissions, ms, progress)
  values (v_year, v_considered, v_skipped, v_closed, v_resolved, v_counts, v_subs, (extract(epoch from clock_timestamp() - v_t0) * 1000)::integer,
          jsonb_build_object('classes', v_classes, 'contracts_charged', v_contracts, 'targets', v_targets, 'shared_in_run', v_shared,
                             'providers_served', (select count(*) from jsonb_object_keys(v_prov)),
                             'max_pairs_one_provider', (select max(v::int) from jsonb_each_text(v_prov) z(k, v)), 'selection_ms', v_sel_ms,
                             'waiting_on_job', v_waiting, 'already_read_or_parked', v_already, 'backing_off', v_held_back,
                             'receipts', v_receipts, 'settle', v_settle, 'seeds', v_seeds, 'reads_left', v_reads_left, 'intended_build', v_build,
                             'cursor', jsonb_build_object('recheck', jsonb_build_array(v_last_p, v_last_c, v_last_a), 'rotation', v_last_rot)));
  return jsonb_build_object('reporting_year', v_year, 'considered', v_considered, 'skipped_unchanged', v_skipped, 'closed', v_closed,
                            'resolved', v_resolved, 'actions', v_counts, 'submissions', v_subs,
                            'progress', jsonb_build_object('classes', v_classes, 'contracts_charged', v_contracts, 'targets', v_targets,
                                                           'shared_in_run', v_shared, 'waiting_on_job', v_waiting, 'already_read_or_parked', v_already,
                                                           'backing_off', v_held_back, 'reads_left', v_reads_left,
                                                           'providers_served', (select count(*) from jsonb_object_keys(v_prov)),
                                                           'max_pairs_one_provider', (select max(v::int) from jsonb_each_text(v_prov) z(k, v)),
                                                           'selection_ms', v_sel_ms,
                                                           'receipts', v_receipts, 'settle', v_settle, 'seeds', v_seeds));
end $function$
