CREATE OR REPLACE FUNCTION security.d74_proof_claim_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_key text := security.d74_proof_field_key_v1(p_provider, p_field, p_year);  -- CF-247 s1897: the field's proof key (its kinds' proof keys)
  v_chunk int := greatest(1, security.pipeline_num_v1('d74.proof_chunk_pages', 25)::int);
  v_per_job int := greatest(1, security.pipeline_num_v1('d74.proof_claims_per_job', 8)::int);
  v_fresh timestamptz := now() - make_interval(mins => security.pipeline_num_v1('d74.proof_checkpoint_max_age_minutes', 120)::int);
  v_acct jsonb; v_kkeys jsonb; v_open int; v_new int := 0; v_total int; v_todo int; v_todo_ids uuid[];
begin
  if p_field is null or security.d74_proof_kinds_v1(p_field) is null then raise exception 'INVALID_INPUT: field %', p_field using errcode = '22023'; end if;
  v_acct := security.d74_proof_account_v1();
  if exists (select from pipeline.d74_proof_parks k where (k.job_id, k.field, k.reporting_year, k.inputs_key) = (p_job, p_field, p_year, v_key)) then
    return jsonb_build_object('state', 'held', 'reason', 'PROOF_TIMEOUT_PARKED', 'job_id', p_job, 'field', p_field, 'accounting', v_acct);
  end if;
  update pipeline.d74_proof_claims set state = 'superseded', finished_at = now()
   where (job_id, field, reporting_year) = (p_job, p_field, p_year) and state = 'claimed' and inputs_key <> v_key;
  select count(*) into v_open from pipeline.d74_proof_claims k where (k.job_id, k.field, k.reporting_year, k.inputs_key) = (p_job, p_field, p_year, v_key) and k.state = 'claimed';
  select jsonb_object_agg(kd.kind, security.d74_proof_key_v1(p_provider, kd.kind, p_year)) into v_kkeys from unnest(security.d74_proof_kinds_v1(p_field)) kd(kind);  -- CF-247 s1897
  -- CF-247 PR N: the pages the database proves for each kind of the field (container-proved pages are not proved again)
  select coalesce(array_agg(t.evidence_id order by t.evidence_id), '{}') into v_todo_ids from (
    select distinct pg.evidence_id from unnest(security.d74_proof_kinds_v1(p_field)) kd(kind)
      cross join lateral security.d74_proof_kind_pages_v1(p_provider, p_job, kd.kind, p_year) pg
     where not exists (select from pipeline.d74_proof_checkpoints c
                        where (c.job_id, c.kind, c.reporting_year, c.evidence_id, c.evidence_sha256, c.inputs_key) = (p_job, kd.kind, p_year, pg.evidence_id, pg.sha, v_kkeys->>kd.kind)
                          and c.proved_at >= v_fresh and c.proved_at >= security.d74_page_text_at_v1(pg.evidence_id, pg.sha))  -- CF-247 s1913
       and not exists (select from pipeline.d74_proof_claims k where (k.job_id, k.field, k.reporting_year, k.inputs_key) = (p_job, p_field, p_year, v_key)
                         and k.state = 'claimed' and pg.evidence_id = any (k.evidence_ids))) t;
  v_todo := cardinality(v_todo_ids);
  select count(*) into v_total from security.d74_proof_pages_v1(p_job);
  if v_open < v_per_job and v_todo > 0 then
    insert into pipeline.d74_proof_claims(provider_id, job_id, field, reporting_year, inputs_key, evidence_ids)
    select p_provider, p_job, p_field, p_year, v_key, array_agg(t.evidence_id order by t.evidence_id)
      from (select u.evidence_id, (u.n - 1) / v_chunk grp from unnest(v_todo_ids) with ordinality u(evidence_id, n)) t
     group by t.grp order by t.grp limit v_per_job - v_open;
    get diagnostics v_new = row_count;
  end if;
  return jsonb_build_object('state', 'busy', 'reason', 'PROOF_CHECKPOINT_PENDING', 'job_id', p_job, 'field', p_field, 'pages', v_total,
                            'unclaimed', v_todo, 'open_claims', v_open + v_new, 'new_claims', v_new, 'accounting', v_acct);
end $function$
