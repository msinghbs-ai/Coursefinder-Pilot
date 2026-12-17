-- Guards: CF-247 s1997 Engine-FeeCompanionFirstYear (Platform Admin approval, PC #3475): a fee row bound only through a configured companion fee page is
-- proved first-year from its own wording and written first_year, never annual; without that wording it is held; every other row is judged as before
-- (no general first-year switch). One rolled-back transaction after the migration. Prints PASS/FAIL lines.
begin;
create temp table s1997_rows (evidence_id uuid, course_id uuid, bound boolean, source_url text, cand_id bigint) on commit drop;
do $g$ begin execute 'grant select on s1997_rows to postgres'; exception when others then null; end $g$;
-- stand-in for the page binding (its fee companion edit is checked by the migration's read-back and spec)
create or replace function security.d74_candidate_pages_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
 returns table(evidence_id uuid, content_hash text, source_url text, storage_path text, evidence_sha256 text, printed_exists boolean, course_id uuid, bound boolean, cand pipeline.d74_proved_candidates)
 language sql as $$ select r.evidence_id, e.content_hash, r.source_url, e.storage_path, c.evidence_sha256, true, r.course_id, r.bound, c
   from s1997_rows r join pipeline.evidence_artifacts e on e.id = r.evidence_id join pipeline.d74_proved_candidates c on c.id = r.cand_id $$;
do $t$
declare p uuid; cs uuid[]; j uuid := gen_random_uuid(); k int; ev uuid; cid bigint; n int;
        ok_chk constant jsonb := '{"domestic_view": false, "international_view": true, "target_year": true, "quote_on_page": true, "aud_value": true}';
begin
  -- four active courses of one university, each in a level band at 64,640 and with no 2027 international fee
  select x.provider_id, (array_agg(x.id order by x.id))[1:4] into p, cs from (
    select c.provider_id, c.id from catalogue.courses c where c.lifecycle_status = 'active' and security.d74_fee_level_reason_v1(c.id, 64640) = 'OK'
       and not exists (select from catalogue.course_fees f where f.course_id = c.id and f.fee_year = 2027 and f.audience = 'international' and f.status = 'active')) x
   group by x.provider_id having count(*) >= 4 order by x.provider_id limit 1;
  if p is null then raise notice 'FAIL 0 no fixture courses'; return; end if;
  perform security.reader_rule_set_v1('provider', p, 'fees', 'companion_first_year_patterns', '["indicative first year fee"]'::jsonb, 's1997 fixture');
  insert into pipeline.reader_jobs (id, route, reader_version, slot, items_total, state, requested_by, reason) values (j, 'fields_v1', 'fx', 'fx', 5, 'done', 'fixture', 's1997');
  for k in 1..5 loop
    ev := gen_random_uuid();
    insert into pipeline.evidence_artifacts (id, entity_id, evidence_type, source_url, storage_path, content_hash, metadata, captured_at)
      values (ev, p, 'html', 'https://uni.invalid/s1997/' || k || '/fees', 'fx/s1997-' || k, 'sha-s1997-' || k, jsonb_build_object('provider_id', p), now());
    insert into pipeline.d74_proved_candidates (evidence_id, route, reader_version, stored_by_job, provider_id, field, reporting_year, evidence_sha256, portable, value, quote, checks)
      values (ev, 'fields_v1', 'fx', j, p, 'fees', 2027, 'sha-s1997-' || k, true, '{"amount": "64640", "period": "year"}',
              case when k in (1, 4) then '2027 fees Indicative first year fee AUD$64,640' else '2027 fees Tuition fee AUD$64,640' end,
              ok_chk || case when k = 3 then '{"period_allowed": true, "basis_proved": true}' else '{"period_allowed": true, "basis_proved": false}' end::jsonb)
      returning id into cid;
    -- 1, 2: companion-bound (the official link is another page); 3, 4: the official course page itself; 5: not bound
    insert into catalogue.course_links (course_id, url, link_type, status)
      select cs[least(k, 4)], case when k in (3, 4) then 'https://uni.invalid/s1997/' || k || '/fees' else 'https://uni.invalid/s1997/handbook/' || k end, 'official_course', 'active'
       where k <= 4;
    insert into s1997_rows values (ev, cs[least(k, 4)], k <= 4, 'https://uni.invalid/s1997/' || k || '/fees', cid);
  end loop;
  create temp table s1997_out on commit drop as select o.*, r.source_url from security.d74_fee_proofs_from_candidates_v1(p, j, 2027) o join s1997_rows r using (evidence_id);
  if exists (select from s1997_out o where o.source_url like '%/1/fees' and o.reason = 'ROW_VERIFIED' and o.period = 'first_year' and o.amount = 64640)
    then raise notice 'PASS 1 a companion page''s indicative first-year amount is proved and kept first-year'; else raise notice 'FAIL 1 %', (select jsonb_agg(to_jsonb(o)) from s1997_out o); end if;
  if exists (select from s1997_out o where o.source_url like '%/2/fees' and o.reason = 'FEE_BASIS_UNPROVED' and o.period = '')
    then raise notice 'PASS 2 a companion amount without first-year wording is held, never annual'; else raise notice 'FAIL 2'; end if;
  if exists (select from s1997_out o where o.source_url like '%/3/fees' and o.reason = 'ROW_VERIFIED' and o.period = 'year')
    then raise notice 'PASS 3 the official course page is judged as before'; else raise notice 'FAIL 3'; end if;
  if exists (select from s1997_out o where o.source_url like '%/4/fees' and o.reason = 'FEE_BASIS_UNPROVED' and o.period = 'year')
    then raise notice 'PASS 4 first-year wording on the official page changes nothing: no general first-year switch'; else raise notice 'FAIL 4'; end if;
  if exists (select from s1997_out o where o.source_url like '%/5/fees' and o.reason = 'OFFICIAL_COURSE_BINDING_MISSING')
    then raise notice 'PASS 5 an unbound page stays unbound'; else raise notice 'FAIL 5'; end if;
  if security.fee_annualise_v1(64640, 'first_year', null, null)->>'basis' = 'first_year' and (security.fee_annualise_v1(64640, 'first_year', null, null)->>'amount')::numeric = 64640
    then raise notice 'PASS 6 the writer keeps first_year at the printed amount'; else raise notice 'FAIL 6'; end if;
end $t$;
rollback;
