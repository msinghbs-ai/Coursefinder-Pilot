-- CF-247 s2104 case scope, fee proof keys and caller test (COORD-S1 release 93 §1 and §3; S3-Build QA 04:12 and QA-8 05:14), rolled back.
-- The three handed-over jobs of release 93 §1 are found by their id prefix (UNSW v25 fees 2ac032b8, Melbourne v59 fees 1cf4bae3, UTS v32
-- 849890a3); every negative is planted inside this transaction.
--   (1) scope helper: every case evidence of the three jobs is in scope; another university's page is not;
--   (2) the three jobs: no case that is an item of its job fails on scope; UNSW and Melbourne fees pass and save a qualified successor;
--   (3) on UNSW v25: another university's page (planted as a job item) and a bound page that is not a job item are refused; a string "true"
--       quote, a missing aud_value, two disagreeing periods and a false basis_proved on a year proof each fail; the module does not pass and no
--       successor or qualification row is saved;
--   (4) callers: rank 2 is refused 42501 before validation on the scope route, the fee registration route and the case qualifier; at the route's
--       floor (scope 3, fees 5, qualify 5, or the lowest rank above it that exists) the caller passes and the call fails on validation instead.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
create function pg_temp.s2104_user(p_min int) returns uuid language sql as $u$
  select ur.user_id from security.user_roles ur join security.roles r on r.code = ur.role_code
   where r.status = 'active' and (ur.expires_at is null or ur.expires_at > now())
   group by ur.user_id having max(coalesce(r.access_rank, r.rank)) >= p_min
   order by max(coalesce(r.access_rank, r.rank)), ur.user_id limit 1
$u$;
create function pg_temp.s2104_rank2() returns uuid language sql as $u$
  select ur.user_id from security.user_roles ur join security.roles r on r.code = ur.role_code
   where r.status = 'active' and (ur.expires_at is null or ur.expires_at > now())
   group by ur.user_id having max(coalesce(r.access_rank, r.rank)) = 2 order by ur.user_id limit 1
$u$;
do $t$
declare jb uuid[]; pv uuid[]; vv int[]; i int; r jsonb; x jsonb; ev_other uuid; ev_nojob uuid; pos uuid[]; n_ver int; n_q int; v_dig text; u uuid; st text; msg text;
begin
  -- the three jobs, their university and mapping version
  select array_agg(j.id order by k.ord), array_agg((mm->>'provider_id')::uuid order by k.ord), array_agg((mm->>'mapping_version')::int order by k.ord)
    into jb, pv, vv
    from (values (1, '2ac032b8'), (2, '1cf4bae3'), (3, '849890a3')) k(ord, pre)
    join pipeline.reader_jobs j on j.id::text like k.pre || '%'
    join pipeline.reader_job_manifests mf on mf.job_id = j.id
    cross join lateral (select m from jsonb_array_elements(mf.mappings) m
                         where exists (select 1 from pipeline.mapping_qualify_cases c where c.provider_id = (m->>'provider_id')::uuid and c.version = (m->>'mapping_version')::int) limit 1) z(mm);
  if cardinality(jb) <> 3 then raise exception 'test setup: the three release 93 jobs were not found (%)', cardinality(jb); end if;

  -- (1) the scope helper
  if exists (select 1 from generate_series(1, 3) g join pipeline.mapping_qualify_cases c on c.provider_id = pv[g] and c.version = vv[g]
              where not security.case_evidence_in_scope_v1(c.provider_id, c.module, c.evidence_id)) then
    raise exception '(1) a case page of the three jobs is out of scope: %', (select jsonb_agg(left(c.evidence_id::text, 8)) from generate_series(1, 3) g
      join pipeline.mapping_qualify_cases c on c.provider_id = pv[g] and c.version = vv[g] where not security.case_evidence_in_scope_v1(c.provider_id, c.module, c.evidence_id)); end if;
  select c.evidence_id into ev_other from pipeline.mapping_qualify_cases c where c.provider_id = pv[2] and c.version = vv[2] and not c.must_be_empty order by c.evidence_id limit 1;
  if security.case_evidence_in_scope_v1(pv[1], 'fees', ev_other) then raise exception '(1) another university''s page is in scope'; end if;

  -- (2) the three jobs qualify on scope; UNSW and Melbourne fees pass
  for i in 1 .. 3 loop
    r := security.uni_adapter_mapping_qualify_cases_v1(pv[i], vv[i], jb[i], 's2104 rolled-back test');
    if exists (select 1 from jsonb_each(r->'modules') m cross join lateral jsonb_array_elements(m.value->'results') y
                where y->>'why' like 'cross-scope: the case evidence is not a page%') then
      raise exception '(2) job % still fails on scope: %', i, left((r->'modules')::text, 900); end if;
    if i < 3 and not coalesce((r #>> '{modules,fees,passed}')::boolean, false) then
      raise exception '(2) job % fees did not pass: %', i, left((r #> '{modules,fees,results}')::text, 900); end if;
    if i < 3 and r #>> '{saved,successor_version}' is null and r #>> '{saved,version}' is null then raise exception '(2) job % saved nothing: %', i, left(r->>'saved', 300); end if;
  end loop;

  -- (3) negatives on UNSW (job 1)
  select array_agg(c.evidence_id order by c.evidence_id) into pos from pipeline.mapping_qualify_cases c
   where c.provider_id = pv[1] and c.version = vv[1] and c.module = 'fees' and not c.must_be_empty
     and exists (select 1 from pipeline.reader_job_items ji where ji.job_id = jb[1] and ji.evidence_id = c.evidence_id);
  if cardinality(pos) < 4 then raise exception 'test setup: fewer than four UNSW positives (%)', cardinality(pos); end if;
  v_dig := security.mapping_module_digest_v1(pv[1], vv[1], 'fees');
  -- another university's page, planted as an item of the UNSW job
  insert into pipeline.reader_job_items (job_id, evidence_id, route, result_reader_version, outcome, status, receipt)
  select jb[1], i2.evidence_id, i2.route, i2.result_reader_version, i2.outcome, i2.status, i2.receipt from pipeline.reader_job_items i2 where i2.job_id = jb[2] and i2.evidence_id = ev_other limit 1;
  insert into pipeline.mapping_qualify_cases (provider_id, version, module, evidence_id, expected, must_be_empty, reason, submitted_by, mapping_module_sha256)
  select pv[1], vv[1], 'fees', ev_other, c.expected, false, 's2104 test other university', 's2104-test', v_dig from pipeline.mapping_qualify_cases c
   where c.provider_id = pv[1] and c.version = vv[1] and c.evidence_id = pos[1] and c.module = 'fees';
  -- a bound UNSW page that is not an item of the job
  select g.evidence_id into ev_nojob from pipeline.coverage_course_pages g join catalogue.courses co on co.id = g.course_id
   where co.provider_id = pv[1] and g.status = 'bound' and not exists (select 1 from pipeline.reader_job_items ji where ji.job_id = jb[1] and ji.evidence_id = g.evidence_id)
     and not exists (select 1 from pipeline.mapping_qualify_cases c where c.provider_id = pv[1] and c.version = vv[1] and c.evidence_id = g.evidence_id)
   limit 1;
  insert into pipeline.mapping_qualify_cases (provider_id, version, module, evidence_id, expected, must_be_empty, reason, submitted_by, mapping_module_sha256)
  values (pv[1], vv[1], 'fees', ev_nojob, null, true, 's2104 test not a job item', 's2104-test', v_dig);
  -- proof negatives, each on its own positive
  update pipeline.reader_job_results rr set output = jsonb_set(rr.output, '{d74_proof,rows}',
           (select jsonb_agg(case when e->>'field' = 'fees' then
                     case k.n when 1 then jsonb_set(e, '{checks,quote_on_page}', '"true"'::jsonb)         -- a string, not a JSON boolean
                              when 2 then e #- '{checks,aud_value}'                                       -- a required key missing
                              when 4 then jsonb_set(jsonb_set(e, '{checks,basis_proved}', 'false'::jsonb), '{period}', '"year"'::jsonb)  -- no first-year exception
                              else e end
                     else e end order by o) from jsonb_array_elements(rr.output->'d74_proof'->'rows') with ordinality q(e, o)))
         || case k.n when 3 then jsonb_build_object('fee', (rr.output->'fee') || jsonb_build_object('period', 'year')) else '{}'::jsonb end  -- two periods disagree
    from pipeline.reader_job_items ji, (values (1), (2), (3), (4)) k(n)
   where ji.job_id = jb[1] and ji.evidence_id = pos[k.n] and rr.evidence_id = ji.evidence_id and rr.route = ji.route and rr.reader_version = ji.result_reader_version;
  select count(*) into n_ver from pipeline.uni_adapter_mapping_versions where provider_id = pv[1];
  select count(*) into n_q from pipeline.mapping_module_qualifications where provider_id = pv[1];
  r := security.uni_adapter_mapping_qualify_cases_v1(pv[1], vv[1], jb[1], 's2104 rolled-back negatives');
  x := (select jsonb_object_agg(y->>'evidence_id', y->>'why') from jsonb_array_elements(r #> '{modules,fees,results}') y);
  if coalesce(x->>ev_other::text, '') not like 'cross-scope: the case evidence is not a page%' then raise exception '(3) another university''s page: %', x->>ev_other::text; end if;
  if coalesce(x->>ev_nojob::text, '') not like 'cross-scope: the case evidence is not an item of this job%' then raise exception '(3) a page that is not a job item: %', x->>ev_nojob::text; end if;
  if coalesce(x->>pos[1]::text, '') not like 'a required proof check is missing, null or not true: %quote_on_page%' then raise exception '(3) a string true passed: %', x->>pos[1]::text; end if;
  if coalesce(x->>pos[2]::text, '') not like 'a required proof check is missing, null or not true: %aud_value%' then raise exception '(3) a missing aud_value passed: %', x->>pos[2]::text; end if;
  if coalesce(x->>pos[3]::text, '') <> 'conflicting periods in the output' then raise exception '(3) two periods passed: %', x->>pos[3]::text; end if;
  if coalesce(x->>pos[4]::text, '') not like 'a %proof check%' or coalesce(x->>pos[4]::text, '') not like '%basis_proved%' then raise exception '(3) a false basis_proved on a year proof passed: %', x->>pos[4]::text; end if;
  if coalesce((r #>> '{modules,fees,passed}')::boolean, true) then raise exception '(3) the module passed with planted failures'; end if;
  if (select count(*) from pipeline.uni_adapter_mapping_versions where provider_id = pv[1]) <> n_ver or (select count(*) from pipeline.mapping_module_qualifications where provider_id = pv[1]) <> n_q then
    raise exception '(3) a refusal saved a successor or a qualification'; end if;

  -- (4) callers, through their request identity
  u := pg_temp.s2104_rank2();
  if u is null then raise exception 'test setup: no rank-2 user'; end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
  begin perform security.on_demand_scope_v1(gen_random_uuid(), array['central']); raise exception 'S2104-NOT-REFUSED';
  exception when others then get stacked diagnostics st = returned_sqlstate, msg = message_text; end;
  if st <> '42501' then raise exception '(4) rank 2 reached the scope route: % %', st, msg; end if;
  begin perform security.fee_schedule_register_v1(pv[1], null, null, null, null, null, null, null, 's2104 test'); raise exception 'S2104-NOT-REFUSED';
  exception when others then get stacked diagnostics st = returned_sqlstate, msg = message_text; end;
  if st <> '42501' then raise exception '(4) rank 2 reached the fee registration route: % %', st, msg; end if;
  perform set_config('role', 'none', true);
  -- the qualifier is not granted to signed-in users; its own test is proved with a request identity on the definer path
  begin perform security.uni_adapter_mapping_qualify_cases_v1(gen_random_uuid(), 0, gen_random_uuid(), 's2104 test'); raise exception 'S2104-NOT-REFUSED';
  exception when others then get stacked diagnostics st = returned_sqlstate, msg = message_text; end;
  if st <> '42501' then raise exception '(4) rank 2 reached the case qualifier: % %', st, msg; end if;
  begin perform security.uni_adapter_mapping_qualify_v2(gen_random_uuid(), 0, gen_random_uuid(), 's2104 test', 'cases'); raise exception 'S2104-NOT-REFUSED';
  exception when others then get stacked diagnostics st = returned_sqlstate, msg = message_text; end;
  if st <> '42501' then raise exception '(4) rank 2 reached the qualifier entry point: % %', st, msg; end if;
  -- positive controls at each floor: the caller passes and the call fails on validation, not on rank
  u := pg_temp.s2104_user(3);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
  begin perform security.on_demand_scope_v1(gen_random_uuid(), array['central']); st := 'none';
  exception when others then get stacked diagnostics st = returned_sqlstate, msg = message_text; end;
  if st = '42501' then raise exception '(4) the scope route refused its floor rank: %', msg; end if;
  perform set_config('role', 'none', true);
  u := pg_temp.s2104_user(5);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', u, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
  begin perform security.fee_schedule_register_v1(gen_random_uuid(), null, null, null, null, null, null, null, 's2104 test'); st := 'none';
  exception when others then get stacked diagnostics st = returned_sqlstate, msg = message_text; end;
  if st = '42501' then raise exception '(4) the fee registration route refused its floor rank: %', msg; end if;
  perform set_config('role', 'none', true);
  begin perform security.uni_adapter_mapping_qualify_cases_v1(gen_random_uuid(), 0, gen_random_uuid(), 's2104 test'); st := 'none';
  exception when others then get stacked diagnostics st = returned_sqlstate, msg = message_text; end;
  if st = '42501' then raise exception '(4) the case qualifier refused its floor rank: %', msg; end if;
  perform set_config('request.jwt.claims', '', true);

  raise exception 'CF-DBTEST-PASSED s2104: the three jobs qualify on scope (UNSW and Melbourne fees pass), planted scope and proof failures refused with no successor, rank 2 refused 42501 on the three routes';
end $t$;
