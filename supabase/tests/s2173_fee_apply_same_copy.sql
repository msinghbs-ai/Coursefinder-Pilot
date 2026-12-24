-- CF-247 s2173 (COORD-S1 release 163 §2): an apply whose bytes have the SHA-256 of a readable, open stored copy of the registered address cites that
-- copy and registers none, rolled back. A registration with a qualified source and a readable stored copy of its address is picked at run time from
-- live rows; other copies are clones made inside the transaction the runner rolls back. No university, address, course code, amount or year here.
--   (1) the same-copy read finds a readable open copy of the address with that hash, for the provider;
--   (2) an earlier clone that is closed (valid_to set) is passed over; (3) an earlier clone whose stored object is missing is passed over;
--   (4) another hash finds nothing; (5) public.svc_fee_schedule_apply with that hash cites the found copy and registers no new evidence row.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare reg pipeline.fee_schedule_registrations; prov uuid; e pipeline.evidence_artifacts; s record; r jsonb; want uuid; cl uuid; gone uuid; n0 int; n1 int;
  out text[] := '{}';
begin
  <<pick>>
  for s in select r0.ctid rid, pr.provider_id pid
             from pipeline.fee_schedule_registrations r0
             join catalogue.provider_registrations pr on pr.status = 'active' and lower(pr.registration_scheme) = 'cricos' and upper(btrim(pr.registration_code)) = upper(btrim(r0.provider_cricos))
             join pipeline.sources s0 on s0.source_type = 'provider_fee_schedule' and s0.url = r0.url and s0.status = 'active' and s0.provider_id = pr.provider_id
            where r0.state = 'active' and not coalesce(r0.authorised_scope_required, false)
              and exists (select from pipeline.course_fact_source_qualifications q where q.source_id = s0.id and q.qualification_status = 'qualified' and 'international_fee' = any(q.admitted_domains))
              and (select count(*) from catalogue.provider_registrations p2 where p2.status = 'active' and lower(p2.registration_scheme) = 'cricos'
                    and upper(btrim(p2.registration_code)) = upper(btrim(r0.provider_cricos))) = 1
            order by r0.schedule_key loop
    select * into reg from pipeline.fee_schedule_registrations where ctid = s.rid;
    want := security.fee_schedule_same_copy_v1(s.pid, reg.url, (select x.content_hash from pipeline.evidence_artifacts x where x.source_url = reg.url and x.valid_to is null
              and x.content_hash ~ '^[0-9a-f]{64}$' and security.evidence_object_readback_v1(x.id) is null
              and (x.entity_id = s.pid or x.metadata->>'provider_id' = s.pid::text) order by x.captured_at desc limit 1));
    if want is not null then prov := s.pid; exit pick; end if;
  end loop;
  if prov is null then raise exception 'test setup: no registration with a readable stored copy of its address'; end if;
  select * into e from pipeline.evidence_artifacts where id = want;

  -- (1)
  r := public.svc_fee_schedule_same_copy_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, reg.url, e.content_hash);
  if (r->>'evidence_id')::uuid is distinct from want or r->>'storage_path' is distinct from e.storage_path then raise exception '(1) same copy not found: %', r; end if;
  out := array_append(out, '1 the readable open copy of the address is found');

  -- (2, 3) earlier clones: one closed, one with no stored object
  insert into pipeline.evidence_artifacts (id, entity_id, source_id, evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata, valid_to)
  values (gen_random_uuid(), e.entity_id, e.source_id, e.evidence_type, e.source_url, e.storage_path, e.content_hash, e.mime_type, e.captured_at - interval '3 days', coalesce(e.metadata, '{}'::jsonb), now())
  returning id into cl;
  insert into pipeline.evidence_artifacts (id, entity_id, source_id, evidence_type, source_url, storage_path, content_hash, mime_type, captured_at, metadata)
  values (gen_random_uuid(), e.entity_id, e.source_id, e.evidence_type, e.source_url, e.storage_path || '.s2173-no-object', e.content_hash, e.mime_type, e.captured_at - interval '2 days', coalesce(e.metadata, '{}'::jsonb))
  returning id into gone;
  if security.fee_schedule_same_copy_v1(prov, reg.url, e.content_hash) is distinct from want then raise exception '(2, 3) a closed or unreadable earlier copy was chosen'; end if;
  out := array_append(out, '2 a closed copy is passed over');
  out := array_append(out, '3 a copy with no stored object is passed over');

  -- (4)
  if security.fee_schedule_same_copy_v1(prov, reg.url, encode(sha256(convert_to('s2173 other ' || gen_random_uuid(), 'UTF8')), 'hex')) is not null then
    raise exception '(4) another hash found a copy'; end if;
  out := array_append(out, '4 another hash finds nothing');

  -- (5) the apply cites the found copy and registers none (no rows to write)
  select count(*) into n0 from pipeline.evidence_artifacts x where x.content_hash = e.content_hash;
  r := public.svc_fee_schedule_apply(reg.provider_cricos, reg.fee_year, e.storage_path, reg.url, e.content_hash, reg.schedule_key, '[]'::jsonb);
  select count(*) into n1 from pipeline.evidence_artifacts x where x.content_hash = e.content_hash;
  if (r->>'evidence_id')::uuid is distinct from want or n1 <> n0 then raise exception '(5) the apply did not cite the found copy: % (rows % then %)', r, n0, n1; end if;
  out := array_append(out, '5 the apply cites the found copy and stores none');

  raise exception 'CF-DBTEST-PASSED s2173_fee_apply_same_copy: % checks: %', cardinality(out), array_to_string(out, '; ');
end $t$;
