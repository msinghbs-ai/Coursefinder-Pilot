-- CF-247 s2139 a provider reader-rule change forces a fresh read (COORD-S1 release 118 §5; S3-FieldConfig-EN, UniSQ rule 465, 21 Dec 2026), rolled
-- back. The shape is taken from the live store, none named: a stored page of a university whose fields_v1 result on the intended build would be
-- reused by a submission now (same stored bytes, item inputs and proof field_shas, younger than reader.reread_after_days).
--   (1) control before the rule: the submission reuses it (read 0, reused 1);
--   (2) the university's own row for english.every_band_patterns is set through security.reader_rule_set_v1 (provider scope, as the lane did):
--       the database prover's block rules (security.ielts_block_rules_v2) and the container snapshot's ielts_block carry it; the snapshot's
--       English field sha changes and its fees field sha does not; another university still reads the global rows;
--   (3) the same submission is read again (read 1, reused 0), as release 118 §5 requires;
--   (4) the named-test block (security.english_test_named_block_v2) reads the same row for that university.
-- A missing prerequisite fails the test (s2139-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back; nothing is dispatched.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_build text := security.reader_build_intended_v1() ->> 'build'; v_days numeric := security.pipeline_num_v1('reader.reread_after_days', 7);
        cand record; p uuid; e uuid; v jsonb; s0 jsonb; s1 jsonb; y int := extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1;
        val jsonb := '["s2139 every band at least {n} rolled back"]'::jsonb; other uuid; tries int := 0;
begin
  if v_build is null then raise exception 's2139-setup: no confirmed intended build'; end if;
  -- (1) a page whose fields_v1 result a submission reuses now (each try undone)
  for cand in
    select distinct on (pi.evidence_id) pi.evidence_id, pipeline.evidence_provider_v1(ea.entity_id, ea.metadata, ea.id) pid
      from pipeline.reader_item_inputs pi
      join pipeline.reader_job_items i on i.job_id = pi.job_id and i.evidence_id = pi.evidence_id and i.status = 'ok' and i.receipt = 'result'
      join pipeline.reader_job_results r on r.evidence_id = i.evidence_id and r.route = i.route and r.reader_version = i.result_reader_version and r.status = 'ok'
      join pipeline.evidence_artifacts ea on ea.id = pi.evidence_id
     where pi.route = 'fields_v1' and r.reader_build = v_build and r.recorded_at >= now() - (v_days - 1) * interval '1 day'
       and r.evidence_sha256 = ea.content_hash and jsonb_typeof(r.output -> 'd74_proof' -> 'field_shas') = 'object'
       and not exists (select 1 from pipeline.reader_rules x where x.scope = 'provider' and x.state = 'active' and x.field = 'english'
                         and x.provider_id = pipeline.evidence_provider_v1(ea.entity_id, ea.metadata, ea.id))
     order by pi.evidence_id, r.recorded_at desc
     limit 15  -- fixed: test sample size (each try is a full submission)
  loop
    continue when cand.pid is null;
    tries := tries + 1;
    begin
      v := public.svc_ondemand_submit_v1(cand.pid, 'fields_v1', array[cand.evidence_id], null, null, null, 's2139 rolled-back test', 'fields-v1', null);
      if coalesce((v ->> 'reused')::int, 0) = 1 and coalesce((v ->> 'read')::int, 0) = 0 then p := cand.pid; e := cand.evidence_id; end if;
      raise exception 's2139-undo';
    exception when raise_exception then if sqlerrm <> 's2139-undo' then raise; end if;
    end;
    exit when e is not null;
  end loop;
  if e is null then raise exception 's2139-setup: no page whose fields_v1 result a submission reuses now (% tried)', tries; end if;

  -- (2) the university's own row, through the rule route
  s0 := security.d74_proof_snapshot_v1(p, y, null);
  if s0 is null or jsonb_typeof(s0 -> 'field_shas') <> 'object' then raise exception 's2139-setup: no proof snapshot for the university'; end if;
  perform security.reader_rule_set_v1('provider', p, 'english', 'every_band_patterns', val, 's2139 rolled-back test');
  if security.reader_rule_v1(p, 'english', 'every_band_patterns', null) is distinct from val then raise exception 's2139-setup: the provider row was not set'; end if;
  if security.ielts_block_rules_v2(p) -> 'every' is distinct from val then
    raise exception '(2) the database prover''s block rules do not carry the university''s row: %', security.ielts_block_rules_v2(p) -> 'every'; end if;
  s1 := security.d74_proof_snapshot_v1(p, y, null);
  if s1 -> 'ielts_block' -> 'every' is distinct from val then raise exception '(2) the snapshot''s ielts_block does not carry the row: %', s1 -> 'ielts_block'; end if;
  if s1 #>> '{field_shas,english}' is not distinct from s0 #>> '{field_shas,english}' then raise exception '(2) the English field sha did not change'; end if;
  if s1 #>> '{field_shas,fees}' is distinct from s0 #>> '{field_shas,fees}' then raise exception '(2) the fees field sha changed with an English rule'; end if;
  select x.id into other from catalogue.providers x where x.lifecycle_status = 'active' and x.id <> p
     and not exists (select 1 from pipeline.reader_rules r where r.scope = 'provider' and r.provider_id = x.id and r.state = 'active' and r.field = 'english') limit 1;
  if security.ielts_block_rules_v2(other) is distinct from security.ielts_block_rules_v1() then raise exception '(2) another university reads the row too'; end if;

  -- (3) the same submission is read again
  v := public.svc_ondemand_submit_v1(p, 'fields_v1', array[e], null, null, null, 's2139 rolled-back test after the rule', 'fields-v1', null);
  if coalesce((v ->> 'reused')::int, 0) <> 0 or coalesce((v ->> 'read')::int, 0) <> 1 then
    raise exception '(3) a provider rule change did not force a fresh read: %', left(v::text, 600); end if;

  -- (4) the named-test block reads the same row (its every-band list is the university's)
  if strpos(pg_get_functiondef('security.english_test_named_block_v2(text,text,uuid)'::regprocedure), 'security.ielts_block_rules_v2(p_provider)') = 0 then
    raise exception '(4) the named-test block does not read the university''s block rules'; end if;

  raise exception 'CF-DBTEST-PASSED s2139 (university %, page %, English sha % -> %, % tried)', p, e,
    left(s0 #>> '{field_shas,english}', 8), left(s1 #>> '{field_shas,english}', 8), tries;
end $t$;
