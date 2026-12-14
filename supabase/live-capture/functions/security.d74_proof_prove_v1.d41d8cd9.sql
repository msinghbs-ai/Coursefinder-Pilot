CREATE OR REPLACE FUNCTION security.d74_proof_prove_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_t0 timestamptz := clock_timestamp();
  v_budget_ms numeric := 1000 * security.pipeline_num_v1('d74.proof_call_seconds', 30);
  v_fresh timestamptz := now() - make_interval(mins => security.pipeline_num_v1('d74.proof_checkpoint_max_age_minutes', 120)::int);
  v_iso boolean; c record; v_kind text; v_c0 timestamptz; v_ms int; v_last int := 0; v_done int := 0; v_pages int := 0; v_rows int; v_claim_rows int;
  v_resumed int := 0; v_before int; v_detail jsonb := '[]'::jsonb; v_seen uuid[] := '{}'; v_total_ms int; v_kpages uuid[]; v_kkey text;
begin
  if not pg_try_advisory_xact_lock(hashtext('d74-proof-prove')) then return jsonb_build_object('state', 'busy'); end if;
  v_iso := exists (select from pipeline.d74_proof_claims where state = 'claimed' and attempts > 0);
  for c in select * from pipeline.d74_proof_claims k where k.state = 'claimed'
            order by k.attempts desc, k.id loop  -- CF-247 s1915: isolation no longer limits the run to one claim
    -- fixed: 1.5 x the last chunk's time is the safety margin before the run's time setting
    exit when v_done > 0 and extract(epoch from clock_timestamp() - v_t0) * 1000 + 1.5 * v_last > v_budget_ms;
    continue when v_done > 0 and c.attempts > 0;  -- CF-247 s1915: at most one cut-off claim a run, and it goes first
    if security.d74_proof_field_key_v1(c.provider_id, c.field, c.reporting_year) is distinct from c.inputs_key then  -- CF-247 s1897: the field's proof key
      update pipeline.d74_proof_claims set state = 'superseded', finished_at = now() where id = c.id;
      continue;
    end if;
    if not (c.job_id = any (v_seen)) then
      select count(distinct p.evidence_id) into v_before from pipeline.d74_proof_checkpoints p
       where (p.job_id, p.kind, p.reporting_year, p.inputs_key) = (c.job_id, (security.d74_proof_kinds_v1(c.field))[1], c.reporting_year, security.d74_proof_key_v1(c.provider_id, (security.d74_proof_kinds_v1(c.field))[1], c.reporting_year)) and p.proved_at >= v_fresh;
      v_resumed := v_resumed + v_before; v_seen := v_seen || c.job_id;
    end if;
    v_c0 := clock_timestamp(); v_claim_rows := 0;
    foreach v_kind in array security.d74_proof_kinds_v1(c.field) loop
      -- CF-247 PR N: only the claim's pages the database proves for this kind
      v_kpages := array(select kp.evidence_id from security.d74_proof_kind_pages_v1(c.provider_id, c.job_id, v_kind, c.reporting_year) kp where kp.evidence_id = any (c.evidence_ids));
      continue when cardinality(v_kpages) = 0;
      v_kkey := security.d74_proof_key_v1(c.provider_id, v_kind, c.reporting_year);  -- CF-247 s1897: this kind's proof key
      insert into pipeline.d74_proof_checkpoints(job_id, field, kind, reporting_year, evidence_id, evidence_sha256, inputs_key, proof_rows, proved_at)
      select c.job_id, c.field, v_kind, c.reporting_year, pg.evidence_id, pg.sha, v_kkey, coalesce(s.proof_rows, '[]'::jsonb), now()
        from security.d74_proof_pages_v1(c.job_id) pg
        left join security.d74_proof_scoped_rows_v1(c.provider_id, c.job_id, c.reporting_year, v_kind, v_kpages) s on s.evidence_id = pg.evidence_id
       where pg.evidence_id = any (v_kpages)
      on conflict (job_id, kind, reporting_year, evidence_id, evidence_sha256, inputs_key) do update set proof_rows = excluded.proof_rows, proved_at = excluded.proved_at;
      select coalesce(sum(jsonb_array_length(p.proof_rows)), 0) into v_rows from pipeline.d74_proof_checkpoints p
       where (p.job_id, p.kind, p.reporting_year, p.inputs_key) = (c.job_id, v_kind, c.reporting_year, v_kkey) and p.evidence_id = any (v_kpages);
      v_claim_rows := v_claim_rows + v_rows;
    end loop;
    v_ms := round(extract(epoch from clock_timestamp() - v_c0) * 1000)::int;
    update pipeline.d74_proof_claims set state = 'done', finished_at = now(), ms = v_ms, rows_proved = v_claim_rows where id = c.id;
    v_done := v_done + 1; v_pages := v_pages + cardinality(c.evidence_ids); v_last := v_ms;
    v_detail := v_detail || jsonb_build_array(jsonb_build_object('claim', c.id, 'job_id', c.job_id, 'field', c.field, 'pages', cardinality(c.evidence_ids),
                                                                 'rows', v_claim_rows, 'ms', v_ms, 'attempts', c.attempts));
  end loop;
  -- a run that ends normally marks every claim it left open as seen, so the claim step does not count it as cut off
  update pipeline.d74_proof_claims set seen_at = now() where state = 'claimed';
  v_total_ms := round(extract(epoch from clock_timestamp() - v_t0) * 1000)::int;
  if v_done > 0 then
    insert into pipeline.d74_proof_runs(kind, claims, pages_proved, resumed_from, ms, ms_per_100_pages, detail)
    values ('prove', v_done, v_pages, v_resumed, v_total_ms, round(v_total_ms * 100.0 / greatest(v_pages, 1), 1), jsonb_build_object('claims', v_detail, 'isolated', v_iso));
  end if;
  return jsonb_build_object('claims', v_done, 'pages_proved', v_pages, 'resumed_from', v_resumed, 'ms', v_total_ms, 'isolated', v_iso);
end $function$
