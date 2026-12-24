CREATE OR REPLACE FUNCTION security.gap_read_settle_v1(p_limit integer DEFAULT NULL::integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_limit integer := coalesce(p_limit, security.pipeline_num_v1('gap.settle_per_run', 500)::integer);
  v_max integer := security.pipeline_num_v1('gap.read_max_attempts', 3)::integer;
  v_backoff numeric := security.pipeline_num_v1('gap.read_backoff_minutes', 60);
  v_wait numeric := security.pipeline_num_v1('gap.read_wait_hours', 6);
  v_build text := security.gap_read_intended_build_v1('fields_v1');
  v_maps jsonb := '{}'::jsonb;
  v_n jsonb := jsonb_build_object('checked', 0, 'done', 0, 'waiting', 0, 'backoff', 0, 'parked', 0, 'superseded', 0, 'due', 0, 'errors', 0);
  v_errors jsonb := '[]'::jsonb;
  rc record; i record; j record; q record; v_fail text; v_sha text; v_map text; v_moved text;
begin
  for rc in
    select r.* from pipeline.gap_read_receipts r
     where r.state in ('attached', 'already_queued')
        or (r.state in ('failed_backoff', 'not_attached') and r.next_eligible_at <= now())
     order by r.last_checked_at, r.contract_key
     limit v_limit
     for update skip locked
  loop
    v_n := jsonb_set(v_n, '{checked}', to_jsonb((v_n->>'checked')::int + 1));
    -- Advance outside the exception block, including for waiting and malformed receipts.
    update pipeline.gap_read_receipts set last_checked_at = clock_timestamp() where contract_key = rc.contract_key;
    begin
      -- a failed read whose wait is over: its pairs are decided again (a new attempt of the same contract, or a new contract)
      if rc.state in ('failed_backoff', 'not_attached') then
        update pipeline.gap_read_receipts set state = 'due', updated_at = now() where contract_key = rc.contract_key;
        update pipeline.gap_controller_state g set fingerprint = 'retry'
          from pipeline.gap_read_targets t
         where t.contract_key = rc.contract_key and t.outcome = 'pending' and g.executed->>'receipt' = rc.contract_key
           and (g.course_id, g.attribute, g.reporting_year) = (t.course_id, t.attribute, t.reporting_year) and g.fingerprint = 'backoff';
        v_n := jsonb_set(v_n, '{due}', to_jsonb((v_n->>'due')::int + 1));
        continue;
      end if;
      -- the contract's inputs moved while it was in flight: superseded; a late result for it is not counted
      if not v_maps ? rc.provider_id::text then
        v_maps := v_maps || jsonb_build_object(rc.provider_id::text, coalesce(security.gap_read_mapping_sha_v1(rc.provider_id), ''));
      end if;
      v_map := nullif(v_maps->>(rc.provider_id::text), '');
      if rc.detail->'effective'->>'schema' = 'field-v2' then  -- s2015: the receipt's own field configuration
        if not v_maps ? (rc.provider_id::text || '/' || (rc.detail->'effective'->>'field') || '/' || rc.reporting_year) then
          v_maps := v_maps || jsonb_build_object(rc.provider_id::text || '/' || (rc.detail->'effective'->>'field') || '/' || rc.reporting_year,
                      coalesce(security.field_effective_config_v1(rc.provider_id, rc.detail->'effective'->>'field', rc.reporting_year)->>'digest', ''));
        end if;
        v_map := nullif(v_maps->>(rc.provider_id::text || '/' || (rc.detail->'effective'->>'field') || '/' || rc.reporting_year), '');
      end if;
      select e.content_hash into v_sha from pipeline.evidence_artifacts e where e.id = rc.evidence_id;
      v_moved := case when v_sha is distinct from rc.evidence_sha256 then 'bytes'
                      when v_map is distinct from rc.mapping_sha256 then 'mapping'
                      when v_build is distinct from rc.reader_build then 'build' end;
      if v_moved is not null then
        update pipeline.gap_read_receipts set state = 'superseded', reason = 'INPUT_CHANGED_IN_FLIGHT:' || v_moved, updated_at = now(), settled_at = now(),
               detail = detail || jsonb_build_object('superseded_job', rc.job_id, 'token', rc.token)
         where contract_key = rc.contract_key;
        update pipeline.gap_read_targets set outcome = 'superseded', updated_at = now() where contract_key = rc.contract_key and outcome = 'pending';
        update pipeline.gap_controller_state g set fingerprint = 'retry'
          from pipeline.gap_read_targets t
         where t.contract_key = rc.contract_key and g.executed->>'receipt' = rc.contract_key and (g.course_id, g.attribute, g.reporting_year) = (t.course_id, t.attribute, t.reporting_year);
        v_n := jsonb_set(v_n, '{superseded}', to_jsonb((v_n->>'superseded')::int + 1));
        continue;
      end if;
      -- the receipt's OWN job only (a result from any other job is a stale callback and is never counted here)
      v_fail := null;
      select it.* into i from pipeline.reader_job_items it where it.job_id = rc.job_id and it.evidence_id = rc.evidence_id;
      if i.job_id is not null then
        if i.status = 'ok' and i.receipt = 'result' and exists (
             select 1 from pipeline.reader_job_results r
              where r.evidence_id = i.evidence_id and r.route = i.route and r.reader_version = i.result_reader_version
                and r.status = 'ok' and r.evidence_sha256 is not distinct from rc.evidence_sha256) then
          update pipeline.gap_read_receipts set state = 'done', reason = null, updated_at = now(), settled_at = now(),
                 detail = detail || jsonb_build_object('result_reader_version', i.result_reader_version, 'item_outcome', i.outcome)
           where contract_key = rc.contract_key;
          update pipeline.gap_read_targets set outcome = 'read', updated_at = now() where contract_key = rc.contract_key and outcome = 'pending';
          update pipeline.gap_controller_state g set fingerprint = 'retry'
            from pipeline.gap_read_targets t
           where t.contract_key = rc.contract_key and t.outcome = 'read' and g.executed->>'receipt' = rc.contract_key
             and (g.course_id, g.attribute, g.reporting_year) = (t.course_id, t.attribute, t.reporting_year);
          v_n := jsonb_set(v_n, '{done}', to_jsonb((v_n->>'done')::int + 1));
          continue;
        elsif i.status = 'ok' then
          select jb.state into j from pipeline.reader_jobs jb where jb.id = rc.job_id;
          if j.state in ('done', 'failed', 'refused') then v_fail := 'RESULT_NOT_PROVEN'; end if;  -- the job ended without a result on these bytes
        else
          v_fail := 'READ_FAILED:' || coalesce(nullif(i.refused, ''), i.receipt, i.status);
        end if;
      else
        select jb.state, jb.created_at into j from pipeline.reader_jobs jb where jb.id = rc.job_id;
        select dq.state into q from pipeline.reader_dispatch_queue dq where dq.job_id = rc.job_id;
        v_fail := case
          when j.state in ('failed', 'refused') then 'JOB_' || upper(j.state)
          when j.state = 'done' then 'ITEM_MISSING'
          when j.state is null and q.state is null then 'DISPATCH_LOST'
          when j.state is null and q.state in ('failed', 'refused') then 'DISPATCH_' || upper(q.state)

        end;
      end if;
      if v_fail is null and rc.updated_at < now() - make_interval(secs => (v_wait * 3600)::integer) then
        v_fail := 'JOB_STALE';
      end if;
      if v_fail is null then
        v_n := jsonb_set(v_n, '{waiting}', to_jsonb((v_n->>'waiting')::int + 1));
        continue;
      end if;
      if security.gap_read_failure_v1(rc.contract_key, 'failed_backoff', v_fail, v_max, v_backoff) = 'parked' then
        v_n := jsonb_set(v_n, '{parked}', to_jsonb((v_n->>'parked')::int + 1));
      else
        v_n := jsonb_set(v_n, '{backoff}', to_jsonb((v_n->>'backoff')::int + 1));
      end if;
    exception when others then
      v_n := jsonb_set(v_n, '{errors}', to_jsonb((v_n->>'errors')::int + 1));
      if jsonb_array_length(v_errors) < 10 then
        v_errors := v_errors || jsonb_build_array(jsonb_build_object('contract_key', rc.contract_key, 'error', left(sqlerrm, 200)));
      end if;
    end;
  end loop;
  return v_n || jsonb_build_object('error_samples', v_errors, 'intended_build', v_build);
end $function$
