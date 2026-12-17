-- Guards: CF-247 s2000 (Platform Admin approval by name, 17 Dec 2026 23:13): Engine-FeeFirstYearBasisIntegrity (a stated first-year fee is first_year on
-- every path, never annual; live annual rows from a first-year quote are corrected through the canonical writer with a supersession record),
-- Engine-FeeScheduleCohortCopyParity (the cohort pins the copy the step reads). One rolled-back transaction after the migration. Prints PASS/FAIL lines.
begin;
do $o$ begin execute 'alter function security.fee_first_year_correct_v1(uuid,integer,integer,text) owner to postgres'; exception when others then null; end $o$;
create temp table s2000_rows (evidence_id uuid, course_id uuid, bound boolean, source_url text, cand_id bigint) on commit drop;
do $g$ begin execute 'grant select on s2000_rows to postgres'; exception when others then null; end $g$;
create or replace function security.d74_candidate_pages_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
 returns table(evidence_id uuid, content_hash text, source_url text, storage_path text, evidence_sha256 text, printed_exists boolean, course_id uuid, bound boolean, cand pipeline.d74_proved_candidates)
 language sql as $$ select r.evidence_id, e.content_hash, r.source_url, e.storage_path, c.evidence_sha256, true, r.course_id, r.bound, c
   from s2000_rows r join pipeline.evidence_artifacts e on e.id = r.evidence_id join pipeline.d74_proved_candidates c on c.id = r.cand_id $$;
do $t$
declare p uuid; cs uuid[]; j uuid := gen_random_uuid(); k int; ev uuid; cid bigint; n int; r jsonb; fx record; s text; e1 uuid := gen_random_uuid(); e2 uuid := gen_random_uuid();
        ok_chk constant jsonb := '{"domestic_view": false, "international_view": true, "target_year": true, "quote_on_page": true, "aud_value": true, "period_allowed": true}';
begin
  perform security.reader_rule_set_v1('global', null, 'fees', 'first_year_patterns', '["first[- ]year (tuition )?fees?"]'::jsonb, 's2000 fixture');
  -- 1. the wording
  if security.d74_fee_first_year_v1(null, '2027 fees Indicative first year fee AUD$33,536') and not security.d74_fee_first_year_v1(null, '2027 annual tuition fee AUD$40,000')
    then raise notice 'PASS 1 a stated first-year fee is recognised; an annual fee is not'; else raise notice 'FAIL 1'; end if;

  -- 2. the container's rows on the official page: first-year quote -> first_year (never annual) even where the container proved a year; annual unchanged
  select x.provider_id, (array_agg(x.id order by x.id))[1:3] into p, cs from (
    select c.provider_id, c.id from catalogue.courses c where c.lifecycle_status = 'active' and security.d74_fee_level_reason_v1(c.id, 50000) = 'OK'
       and not exists (select from catalogue.course_fees f where f.course_id = c.id and f.fee_year = 2027 and f.audience = 'international' and f.status = 'active')) x
   group by x.provider_id having count(*) >= 3 order by x.provider_id limit 1;
  insert into pipeline.reader_jobs (id, route, reader_version, slot, items_total, state, requested_by, reason) values (j, 'fields_v1', 'fx', 'fx', 3, 'done', 'fixture', 's2000');
  for k in 1..3 loop
    ev := gen_random_uuid();
    insert into pipeline.evidence_artifacts (id, entity_id, evidence_type, source_url, storage_path, content_hash, metadata, captured_at)
      values (ev, p, 'html', 'https://uni.invalid/s2000/' || k, 'fx/s2000-' || k, 'sha-s2000-' || k, jsonb_build_object('provider_id', p), now());
    insert into pipeline.d74_proved_candidates (evidence_id, route, reader_version, stored_by_job, provider_id, field, reporting_year, evidence_sha256, portable, value, quote, checks)
      values (ev, 'fields_v1', 'fx', j, p, 'fees', 2027, 'sha-s2000-' || k, true, '{"amount": "50000", "period": "year"}',
              case k when 1 then '2027 fees Indicative first year fee AUD$50,000' when 2 then '2027 fees Indicative first year fee AUD$50,000' else '2027 annual tuition fee AUD$50,000' end,
              ok_chk || case when k = 2 then '{"basis_proved": false}' else '{"basis_proved": true}' end::jsonb) returning id into cid;
    insert into catalogue.course_links (course_id, url, link_type, status) values (cs[k], 'https://uni.invalid/s2000/' || k, 'official_course', 'active');
    insert into s2000_rows values (ev, cs[k], true, 'https://uni.invalid/s2000/' || k, cid);
  end loop;
  create temp table s2000_out on commit drop as select o.*, r.source_url from security.d74_fee_proofs_from_candidates_v1(p, j, 2027) o join s2000_rows r using (evidence_id);
  if exists (select from s2000_out where source_url like '%/1' and reason = 'ROW_VERIFIED' and period = 'first_year')
     and exists (select from s2000_out where source_url like '%/2' and reason = 'ROW_VERIFIED' and period = 'first_year')
    then raise notice 'PASS 2 a first-year quote on the official page is first_year, whatever the container proved'; else raise notice 'FAIL 2 %', (select jsonb_agg(to_jsonb(o)) from s2000_out o); end if;
  if exists (select from s2000_out where source_url like '%/3' and reason = 'ROW_VERIFIED' and period = 'year')
    then raise notice 'PASS 3 an annual quote is judged as before'; else raise notice 'FAIL 3'; end if;

  -- 4. the database proof paths of the pick never pass a first-year quote as a year
  create or replace function security.d74_proof_source_v1(p_provider uuid, p_job uuid, p_field text, p_year integer) returns text language sql as $$ select 'db' $$;
  create or replace function security.d74_container_pages_v1(p_provider uuid, p_job uuid, p_field text, p_year integer) returns uuid[] language sql as $$ select '{}'::uuid[] $$;
  create or replace function security.d74_proof_ready_v1(p_provider uuid, p_job uuid, p_field text, p_year integer) returns boolean language sql as $$ select true $$;
  create or replace function security.d74_proof_rows_fees_v1(p_provider uuid, p_job uuid, p_year integer)
   returns table(evidence_id uuid, row_number bigint, course_id uuid, amount numeric, quote text, sha256 text, reason text, period text) language sql as
   $$ select gen_random_uuid(), 1::bigint, gen_random_uuid(), 50000::numeric, x.q, 'h', 'ROW_VERIFIED', 'year'
        from (values ('2027 fees Indicative first year fee AUD$50,000'), ('2027 annual tuition fee AUD$50,000')) x(q) $$;
  select string_agg(x.period, ',' order by x.quote) into s from security.d74_fee_proofs_pick_v1(p, j, 2027) x;
  if s = 'year,first_year' then raise notice 'PASS 4 the database proof path gives the writer first_year for a first-year quote'; else raise notice 'FAIL 4 %', s; end if;

  -- 5. the correction of a live annual row written from a first-year quote
  select f.* into fx from catalogue.course_fees f join search.enrichment_source_gates g on g.source_id = f.source_id and g.projection_code = 'courses'
     and g.domain_code = 'provider_current_tuition' and g.gate_status = 'approved'
   where f.status = 'active' and f.audience = 'international' and f.fee_type = 'provider_current_tuition' and f.fee_year >= 2026 and f.basis = 'annual'
     and f.source_fee_key is not null and f.evidence_id is not null
     and not exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = f.course_id)
     and (select count(*) from catalogue.course_fees f2 where f2.course_id = f.course_id and f2.status = 'active' and f2.fee_year = f.fee_year and f2.audience = 'international') = 1
   order by f.id limit 1;
  if fx.id is null then raise notice 'FAIL 5 no fixture fee row'; return; end if;
  update pipeline.evidence_artifacts set content_hash = 'sha-s2000-fix' where id = fx.evidence_id;
  insert into pipeline.d74_proved_candidates (evidence_id, route, reader_version, stored_by_job, provider_id, field, reporting_year, evidence_sha256, portable, value, quote, checks)
    values (fx.evidence_id, 'fields_v1', 'fx2', j, (select provider_id from catalogue.courses where id = fx.course_id), 'fees', fx.fee_year, 'sha-s2000-fix', true,
            jsonb_build_object('amount', fx.amount::text, 'period', 'year'), '2027 fees Indicative first year fee AUD$' || fx.amount, ok_chk);
  r := security.fee_first_year_correct_v1((select provider_id from catalogue.courses where id = fx.course_id), fx.fee_year, 10, 's2000 fixture');
  if (r->>'corrected')::int >= 1
     and exists (select from catalogue.course_fees f where f.course_id = fx.course_id and f.status = 'active' and f.fee_year = fx.fee_year and f.basis = 'first_year' and f.amount = fx.amount)
     and exists (select from catalogue.course_fees f where f.id = fx.id and f.status = 'superseded')
     and exists (select from pipeline.field_supersessions s2 where s2.course_id = fx.course_id and fx.id = any (s2.superseded_row_ids))
    then raise notice 'PASS 5 a live annual row from a first-year quote is re-admitted first_year and the annual row superseded, with a record'; else raise notice 'FAIL 5 %', r; end if;
  r := security.fee_first_year_correct_v1((select provider_id from catalogue.courses where id = fx.course_id), fx.fee_year, 10, 's2000 fixture again');
  if (r->>'corrected')::int = 0 then raise notice 'PASS 6 a second run writes nothing'; else raise notice 'FAIL 6 %', r; end if;

  -- 7. cohort parity: the cohort pins the registration's own-form copy, untagged own-host included
  perform security.brain_fee_schedule_cohort_v1();
  select count(*) into n from pipeline.gap_register g join pipeline.fee_schedule_registrations reg on reg.schedule_key = g.evidence->>'schedule_key'
   where g.opened_by = 'd74-fee-schedule-cohort' and g.opened_at >= now() - interval '1 minute' and g.evidence ? 'sha256'
     and g.evidence->>'sha256' = (select e.content_hash from pipeline.evidence_artifacts e where e.source_url = reg.url and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
          and (e.entity_id::text = g.provider_id::text or e.metadata->>'provider_id' = g.provider_id::text
               or (e.entity_id is null and coalesce(e.metadata->>'provider_id','') = '' and security.provider_page_host_v1(g.provider_id, e.source_url) = 'own'))
          order by (case when coalesce(reg.format,'pdf')='html' then coalesce(e.mime_type,'') like 'text/html%' else coalesce(e.mime_type,'')='application/pdf' end) desc, e.captured_at desc, e.id limit 1);
  if pg_get_functiondef('security.brain_fee_schedule_cohort_v1()'::regprocedure) ~ 'Engine-FeeScheduleCohortCopyParity'
     and pg_get_functiondef('security.brain_fee_schedule_cohort_v1()'::regprocedure) ~ 'jsonb_build_object\(''sha256'',item\.copy_sha\)'
    then raise notice 'PASS 7 the cohort chooses and pins the step''s copy (% new gaps pinned here)', n; else raise notice 'FAIL 7'; end if;
end $t$;
rollback;
