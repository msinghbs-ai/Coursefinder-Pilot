-- CF-247 s2184 Untether-Equivalence (COORD-S1 release 193 §2; acceptance case T12): an older stored copy never replaces a fee proved from a newer
-- copy of the same address, measured on live rows, rolled back. No university, address, course code, amount or year is written here: the rows are
-- chosen by their shape, and each amount is the live amount plus one.
--   (a) definition: the one fee writer (D74 and Admit now) compares when the copies were stored, and answers newer_copy_kept.
--   (b) an active fee proved from a stored copy that has an older open copy of the same address: a reading of the older copy with another amount is
--       unchanged / newer_copy_kept, and the live amount stays.
--   (c) an active fee proved from a stored copy older than the course's bound copy of the same address: a reading of the newer (bound) copy with
--       another amount still replaces it (the first such fee the write fence lets through).
--   (d) nothing else moves: the active fee count is the same before and after (b).
-- Ends with CF-DBTEST-PASSED and the measures. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare out jsonb; n0 bigint; n1 bigint; fd text; b record; c record; rb jsonb; rc jsonb; amt_b numeric; amt_c numeric; tried int := 0; fenced jsonb := '[]'::jsonb;
begin
  -- (a)
  fd := pg_get_functiondef('security.native_fee_admit_v1(jsonb,jsonb,text)'::regprocedure);
  if fd not like '%and live.created_at > mine.created_at%' or fd not like '%''newer_copy_kept''%' then
    raise exception 's2184 (a): the fee writer does not compare when the copies were stored'; end if;
  select count(*) into n0 from catalogue.course_fees where status = 'active';
  -- (b)
  select x.id, x.course_id, x.fee_year, x.audience, x.fee_type, x.amount, x.currency_code, x.source_id, x.source_fee_key, o.id older into b
    from catalogue.course_fees x
    join pipeline.evidence_artifacts live on live.id = x.evidence_id
    join lateral (select o.id from pipeline.evidence_artifacts o
                   where split_part(o.source_url, '#', 1) = split_part(live.source_url, '#', 1) and o.created_at < live.created_at
                     and o.storage_path is not null and o.valid_to is null order by o.created_at desc limit 1) o on true
   where x.status = 'active' and x.source_id is not null and x.source_fee_key is not null and x.amount > 0
     and not security.fee_row_is_vet_v1(null, x.source_fee_key)
     and exists (select 1 from search.enrichment_source_gates g where g.source_id = x.source_id and g.projection_code = 'courses'
                  and g.domain_code = x.fee_type and g.gate_status = 'approved')
   order by x.id limit 1;
  if b.id is null then raise exception 's2184 (b): no live fee with an older copy of its page to measure'; end if;
  rb := security.native_fee_admit_v1(jsonb_build_array(jsonb_build_object('course_id', b.course_id, 'fee_year', b.fee_year, 'audience', b.audience,
          'fee_type', b.fee_type, 'amount', b.amount + 1, 'period', 'year', 'currency_code', b.currency_code, 'source_id', b.source_id,
          'source_fee_key', b.source_fee_key, 'evidence_id', b.older)), null, 's2184 db test (b), rolled back');
  select amount into amt_b from catalogue.course_fees where id = b.id;
  if rb->'counts' <> '{"unchanged:newer_copy_kept": 1}'::jsonb or amt_b <> b.amount then
    raise exception 's2184 (b): an older copy replaced the newer value: % (amount % to %)', rb->'counts', b.amount, amt_b; end if;
  select count(*) into n1 from catalogue.course_fees where status = 'active';
  if n1 <> n0 then raise exception 's2184 (d): active fee count moved'; end if;
  -- (c) the first of up to 25 such fees the write fence lets through (a golden page hold or a lock refuses a write whatever its copy); none of them
  --     may answer newer_copy_kept
  for c in
  select x.id, x.course_id, x.fee_year, x.audience, x.fee_type, x.amount, x.currency_code, x.source_id, x.source_fee_key, g.evidence_id newer
    from catalogue.course_fees x
    join pipeline.evidence_artifacts live on live.id = x.evidence_id
    join pipeline.coverage_course_pages g on g.course_id = x.course_id and g.status = 'bound' and g.read_status = 'read'
    join pipeline.evidence_artifacts nw on nw.id = g.evidence_id
   where x.status = 'active' and x.source_id is not null and x.source_fee_key is not null and x.amount > 0
     and split_part(nw.source_url, '#', 1) = split_part(live.source_url, '#', 1) and nw.created_at > live.created_at
     and nw.storage_path is not null and nw.valid_to is null
     and not security.fee_row_is_vet_v1(null, x.source_fee_key)
     and not exists (select 1 from pipeline.manual_locks k where k.entity = 'course' and k.entity_id = x.course_id)
     and exists (select 1 from search.enrichment_source_gates s where s.source_id = x.source_id and s.projection_code = 'courses'
                  and s.domain_code = x.fee_type and s.gate_status = 'approved')
   order by x.id limit 25  -- fixed: candidates tried
  loop
    tried := tried + 1;
    rc := security.native_fee_admit_v1(jsonb_build_array(jsonb_build_object('course_id', c.course_id, 'fee_year', c.fee_year, 'audience', c.audience,
            'fee_type', c.fee_type, 'amount', c.amount + 1, 'period', 'year', 'currency_code', c.currency_code, 'source_id', c.source_id,
            'source_fee_key', c.source_fee_key, 'evidence_id', c.newer)), null, 's2184 db test (c), rolled back');
    if rc->'rows'->0->>'reason' = 'newer_copy_kept' then
      raise exception 's2184 (c): a reading of the newer copy was kept out: %', rc->'counts'; end if;
    if rc->'rows'->0->>'outcome' = 'admitted' then
      select max(amount) into amt_c from catalogue.course_fees where course_id = c.course_id and status = 'active' and fee_year = c.fee_year
         and audience = c.audience and fee_type = c.fee_type;
      if amt_c <> c.amount + 1 then raise exception 's2184 (c): admitted but the live amount did not change'; end if;
      exit;
    end if;
    fenced := fenced || jsonb_build_array(rc->'counts');
  end loop;
  if amt_c is null then raise exception 's2184 (c): no candidate written (% tried): %', tried, fenced; end if;
  out := jsonb_build_object('a', 'the writer compares when the copies were stored',
                            'b', jsonb_build_object('counts', rb->'counts', 'amount_kept', amt_b = b.amount),
                            'c', jsonb_build_object('counts', rc->'counts', 'replaced', true, 'tried', tried, 'fenced', fenced),
                            'd', jsonb_build_object('active_fees', n1));
  raise exception 'CF-DBTEST-PASSED s2184 %', out;
end $t$;
