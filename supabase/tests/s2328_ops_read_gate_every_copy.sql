-- Guards: CF-247 s2328 OpsRead-GateEveryCopy (COORD-S1 release 531 sections 1 and 2). Run after its own migration, then rolled back.
-- Copies are picked at run time from the stored signed readings. The container is not called and nothing is read from a page.
--   (A) evidence_check answers every copy it is given: a stored copy that passes the gate's test is passed, one that fails and one that is not stored are refused by name; a copy named
--       twice is answered once; a wrong list is refused; no run row is opened and no slot is taken;
--   (B) the test is the gate's own: on every copy that carries a stored signed reading, and on the newest stored copies, it agrees with the gate's conditions as the gate writes them;
--   (C) an entry clause copy that fails the test proves nothing (silent, NOT_PUBLIC_STORED_EVIDENCE) although a signed reading of exactly its text is stored; no clause is taken from it;
--   (D) an entry clause copy that passes the test is judged as before: it is never refused by this test;
--   (E) the gate and the other actions are as they were: the action list names evidence_check, status answers, nothing else is changed.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '115s';  -- fixed: below the Management API's answer limit
do $t$
declare
  v_say text[] := '{}'; r jsonb; x record; y record; v_pass uuid; v_fail uuid; v_none uuid := gen_random_uuid(); v_runs bigint; v_running bigint; v_n int; v_m int; v_had int;
  v_build text := security.reader_build_intended_v1()->>'build'; v_keys jsonb; v_bad jsonb;
begin
  -- (A)
  select a.evidence_id into v_pass from pipeline.untether_op_answers a join pipeline.evidence_artifacts e on e.id = a.evidence_id where e.storage_path ~ '^layer2/' order by a.recorded_at desc limit 1;
  select a.evidence_id into v_fail from pipeline.untether_op_answers a join pipeline.evidence_artifacts e on e.id = a.evidence_id where e.storage_path !~ '^layer2/' order by a.recorded_at desc limit 1;
  if v_pass is null or v_fail is null then raise exception '(A) no stored reading on a passing and on a failing copy to test with'; end if;
  select count(*), count(*) filter (where status = 'running') into v_runs, v_running from pipeline.cloudflare_reader_runs;
  r := public.svc_cloudflare_reader_v1('evidence_check', jsonb_build_object('evidence_ids', jsonb_build_array(v_pass, v_fail, v_none, v_pass)), 's2328 test');
  if r->>'ok' is distinct from 'true' or r->'passed' <> jsonb_build_array(v_pass::text) then raise exception '(A) passed: %', r; end if;
  if r->'refused' <> jsonb_build_object(v_fail::text, 'NOT_PUBLIC_STORED_EVIDENCE', v_none::text, 'NOT_PUBLIC_STORED_EVIDENCE') then raise exception '(A) refused: %', r; end if;
  if (select count(*) from pipeline.cloudflare_reader_runs) <> v_runs or (select count(*) from pipeline.cloudflare_reader_runs where status = 'running') <> v_running then raise exception '(A) a run row was opened'; end if;
  foreach v_bad in array array['{}'::jsonb, '{"evidence_ids": []}', '{"evidence_ids": "x"}', '{"evidence_ids": ["not a uuid"]}', '{"evidence_ids": [1]}',
                               jsonb_build_object('evidence_ids', (select jsonb_agg(gen_random_uuid()) from generate_series(1, 501)))] loop
    begin perform public.svc_cloudflare_reader_v1('evidence_check', v_bad, 's2328 test'); raise exception '(A) taken: %', left(v_bad::text, 80);
    exception when others then if sqlerrm not like 'INVALID_INPUT:%' then raise; end if; end;
  end loop;
  v_say := v_say || format('(A) passed 1, refused 2 (one failing, one not stored), duplicate answered once, 6 wrong lists refused, run rows %s unchanged', v_runs);

  -- (B)
  select count(*), count(*) filter (where security.reader_evidence_public_v1(e.id) is distinct from not (
           e.id is null or e.storage_path is null or e.evidence_type <> 'source_snapshot' or coalesce(e.source_url, '') !~ '^https://'
           or e.storage_path !~ '^layer2/' or coalesce(e.content_hash, '') !~ '^[0-9a-f]{64}$'))
    into v_n, v_m
    from pipeline.evidence_artifacts e
   where e.id in (select a.evidence_id from pipeline.untether_op_answers a) or e.id in (select z.id from pipeline.evidence_artifacts z order by z.created_at desc limit 2000);  -- fixed: test sample
  if v_m <> 0 then raise exception '(B) % of % copies judged otherwise than the gate', v_m, v_n; end if;
  if security.reader_evidence_public_v1(v_none) then raise exception '(B) a copy that is not stored passed'; end if;
  v_say := v_say || format('(B) %s copies, the test agrees with the gate on all', v_n);

  -- (C)
  v_n := 0; v_m := 0; v_had := 0;
  for x in select distinct c.provider_id pid, c.id cid, a.evidence_id ev from pipeline.untether_op_answers a join pipeline.evidence_artifacts e on e.id = a.evidence_id join catalogue.courses c on c.id = e.entity_id
            where a.operation = 'entry_clause' and not security.reader_evidence_public_v1(a.evidence_id) loop
    v_keys := security.untether_entry_clause_keys_v1(x.pid);
    for y in select k.ref, o.reason, o.stands, o.loc from security.entry_clause_copies_v1(x.pid, x.cid, v_keys) k cross join lateral security.entry_clause_copy_outcome_v1(x.pid, x.cid, v_keys, v_build, to_jsonb(k)) o
              where k.evidence_id = x.ev loop
      v_n := v_n + 1;
      if exists (select 1 from pipeline.untether_op_answers a where a.operation = 'entry_clause' and a.copy_digest = y.ref->>'copy' and a.registration = y.ref->>'registration'
                   and a.rule_set_version = y.ref->>'rules' and a.reader_build = v_build) then v_had := v_had + 1; end if;
      if y.loc is not null or y.stands = 'proven' then raise exception '(C) a clause was taken from a copy that fails the test: %', x.ev; end if;
      if y.reason = 'NOT_PUBLIC_STORED_EVIDENCE' and y.stands = 'silent' then v_m := v_m + 1; end if;
    end loop;
  end loop;
  if v_n = 0 then raise exception '(C) no failing copy is among the courses'' entry clause copies'; end if;
  if v_m <> v_n then raise exception '(C) % of % failing copies were refused by name', v_m, v_n; end if;
  v_say := v_say || format('(C) %s failing copies (%s with a signed reading stored for exactly their text on the confirmed build): all silent, NOT_PUBLIC_STORED_EVIDENCE, no clause', v_n, v_had);

  -- (D)
  v_n := 0; v_m := 0;
  for x in select distinct c.provider_id pid, c.id cid, a.evidence_id ev from pipeline.untether_op_answers a join pipeline.evidence_artifacts e on e.id = a.evidence_id join catalogue.courses c on c.id = e.entity_id
            where a.operation = 'entry_clause' and security.reader_evidence_public_v1(a.evidence_id) limit 60 loop  -- fixed: test sample
    v_keys := security.untether_entry_clause_keys_v1(x.pid);
    for y in select o.reason, o.stands from security.entry_clause_copies_v1(x.pid, x.cid, v_keys) k cross join lateral security.entry_clause_copy_outcome_v1(x.pid, x.cid, v_keys, v_build, to_jsonb(k)) o
              where security.reader_evidence_public_v1(k.evidence_id) loop
      v_n := v_n + 1;
      if y.reason = 'NOT_PUBLIC_STORED_EVIDENCE' then raise exception '(D) a passing copy was refused (course %)', x.cid; end if;
      if y.stands = 'proven' then v_m := v_m + 1; end if;
    end loop;
  end loop;
  if v_n = 0 then raise exception '(D) no passing copy to test with'; end if;
  v_say := v_say || format('(D) %s passing copies judged as before, none refused by the test (%s proven)', v_n, v_m);

  -- (E)
  begin perform public.svc_cloudflare_reader_v1('no_such_action', '{}', 's2328 test'); raise exception '(E) an unknown action was taken';
  exception when others then if sqlerrm not like '%action is gate, evidence_check, record, credit, reset, status or list%' then raise; end if; end;
  r := public.svc_cloudflare_reader_v1('status', '{}', 's2328 test');
  if r ? 'on' is false or jsonb_typeof(r->'domains') <> 'array' then raise exception '(E) status: %', r; end if;
  if (select p.prosrc from pg_proc p where p.oid = 'public.svc_cloudflare_reader_v1(text,jsonb,text)'::regprocedure) not like
     '%or e.storage_path !~ ''^layer2/'' or e.content_hash !~ ''^[0-9a-f]{64}$'' then
      return jsonb_build_object(''ok'', false, ''held'', ''HELD:NOT_PUBLIC_STORED_EVIDENCE'');%' then raise exception '(E) the gate''s own test changed'; end if;
  v_say := v_say || '(E) the action list names evidence_check; status answers; the gate''s test is unchanged'::text;

  raise exception 'CF-DBTEST-PASSED s2328: %', array_to_string(v_say, ' | ');
end $t$;
