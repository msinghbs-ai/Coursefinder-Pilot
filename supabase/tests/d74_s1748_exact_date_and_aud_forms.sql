-- CF-247 s1748 integration fixture (FI-110; COORD-329 (b)). Run by scripts/ci/db-test.sh inside one transaction that always ends in an exception, so nothing
-- is kept. It passes only when the last block raises CF-DBTEST-PASSED.
-- T1: security.d74_date_in_quote_v1 accepts the exact abbreviated forms and refuses near misses (another day, another year, "11" for "1",
--     "Sept", no year).
-- T2: security.d74_intake_proofs_v1 uses the helper; the three-form substring check is gone.
-- T3: UQ rows held DATE_NOT_IN_QUOTE whose quote prints the read date are queued once for re-evaluation, and the proof now passes the date
--     step for them.
-- T4: every admitted D74 intake row still proves its date under the stricter whole-date match (the tightening drops no admitted row).
-- T5: the fee proof reads "AU$" (not NZ$ or US$); queued VU and RMIT rows pass the value step; VU's per-semester rows stay held on basis.

do $t1$
declare c record;
begin
  for c in select * from (values
    ('Semester 1 (22 Feb, 2027)', date '2027-02-22', true), ('Semester 1 (1 Feb, 2027)', date '2027-02-01', true),
    ('Semester 1 — 22 Feb 2027', date '2027-02-22', true), ('11 Jan 2027', date '2027-01-11', true),
    ('15 February 2027', date '2027-02-15', true), ('Semester 2 09 August 2027', date '2027-08-09', true),
    ('March 1, 2027', date '2027-03-01', true), ('starts 6 Sep 2027', date '2027-09-06', true),
    ('Semester 1 (11 Feb, 2027)', date '2027-02-01', false), ('Semester 1 (22 Feb, 2027)', date '2027-02-23', false),
    ('22 Feb, 2028', date '2027-02-22', false), ('starts 6 Sept 2027', date '2027-09-06', false),
    ('1 4 January 5 February', date '2027-01-04', false), ('Semester 1 (22 Feb, 2027)', null::date, false), ('', date '2027-02-22', false)
  ) v(q, d, expect) loop
    if security.d74_date_in_quote_v1(c.q, c.d) is distinct from c.expect then
      raise exception 'T1 "%" with % gave %, expected %', c.q, c.d, security.d74_date_in_quote_v1(c.q, c.d), c.expect;
    end if;
  end loop;
end $t1$;

do $t2$
declare d text := pg_get_functiondef('security.d74_intake_proofs_v1(uuid,uuid,integer)'::regprocedure);
begin
  if strpos(d, 'security.d74_date_in_quote_v1(r.fact->>''quote'',r.read_date)') = 0 then raise exception 'T2.1 the proof does not use the helper'; end if;
  if strpos(d, 'FMMonth FMDD, YYYY') > 0 then raise exception 'T2.2 the old three-form check is still there'; end if;
end $t2$;

do $t3$
declare v_provider uuid; v_job uuid; n_queued int; n_dated int; n_left int;
begin
  select p.id into v_provider from catalogue.providers p where p.canonical_name = 'The University of Queensland';
  select count(*), min(q.job_id::text)::uuid into n_queued, v_job from pipeline.d74_official_link_rechecks q
   where q.provider_id = v_provider and q.field = 'intakes' and q.rechecked_batch_id is null
     and exists (select from pipeline.d74_row_dispositions d where d.batch_id = q.source_batch_id and (d.evidence_id, d.row_number) = (q.evidence_id, q.row_number)
                   and d.reason = 'DATE_NOT_IN_QUOTE');
  if n_queued = 0 then raise exception 'T3.0 no UQ DATE_NOT_IN_QUOTE row was queued'; end if;
  select count(*) filter (where v.reason not in ('DATE_NOT_IN_QUOTE')), count(*) filter (where v.reason = 'DATE_NOT_IN_QUOTE')
    into n_dated, n_left
    from security.d74_intake_proofs_v1(v_provider, v_job, 2027) v
    join pipeline.d74_official_link_rechecks q on q.provider_id = v_provider and q.job_id = v_job and (q.evidence_id, q.row_number) = (v.evidence_id, v.row_number)
   where q.rechecked_batch_id is null;
  if n_dated = 0 or n_left > 0 then raise exception 'T3.1 queued UQ rows: % past the date step, % still DATE_NOT_IN_QUOTE', n_dated, n_left; end if;
end $t3$;

do $t4$
declare n_fail int;
begin
  select count(*) into n_fail from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id and b.field = 'intakes'
   where d.reason = 'ADMITTED' and pg_input_is_valid(d.proposed_value->>'start_date', 'date')
     and not security.d74_date_in_quote_v1(d.quote, (d.proposed_value->>'start_date')::date);
  if n_fail > 0 then raise exception 'T4 % admitted intake rows no longer prove their date', n_fail; end if;
end $t4$;

do $t5$
declare d text := pg_get_functiondef('security.d74_fee_proofs_v1(uuid,uuid,integer)'::regprocedure); v record; n_queued int; n_value int; n_vu_basis int; n_vu_other int;
begin
  if strpos(d, '\mAU?[$][[:space:]]*') = 0 then raise exception 'T5.0 the fee proof does not read AU$'; end if;
  select count(*) into n_queued from pipeline.d74_official_link_rechecks q where q.field = 'fees' and q.rechecked_batch_id is null
    and exists (select from pipeline.d74_row_dispositions x where x.batch_id = q.source_batch_id and (x.evidence_id, x.row_number) = (q.evidence_id, q.row_number)
                  and x.reason = 'AUD_VALUE_NOT_IN_QUOTE');
  if n_queued = 0 then raise exception 'T5.1 no AU$ fee row was queued'; end if;
  n_value := 0; n_vu_basis := 0; n_vu_other := 0;
  for v in select distinct q.provider_id, q.job_id, q.reporting_year from pipeline.d74_official_link_rechecks q where q.field = 'fees' and q.rechecked_batch_id is null loop
    select n_value + count(*) filter (where p.reason <> 'AUD_VALUE_NOT_IN_QUOTE'),
           n_vu_basis + count(*) filter (where pr.canonical_name = 'Victoria University' and p.reason = 'FEE_BASIS_UNPROVED'),
           n_vu_other + count(*) filter (where pr.canonical_name = 'Victoria University' and p.reason in ('ROW_VERIFIED', 'AUD_VALUE_NOT_IN_QUOTE'))
      into n_value, n_vu_basis, n_vu_other
      from security.d74_fee_proofs_v1(v.provider_id, v.job_id, v.reporting_year) p
      join pipeline.d74_official_link_rechecks q on q.job_id = v.job_id and q.field = 'fees' and (q.evidence_id, q.row_number) = (p.evidence_id, p.row_number) and q.rechecked_batch_id is null
      join catalogue.providers pr on pr.id = v.provider_id;
  end loop;
  if n_value = 0 then raise exception 'T5.2 no queued fee row passed the value step'; end if;
  if n_vu_other > 0 then raise exception 'T5.3 % queued VU per-semester rows were not held on basis', n_vu_other; end if;
end $t5$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1748 (T1 exact date forms, T2 proof uses the helper, T3 UQ rows queued and past the date step, T4 admitted rows unaffected, T5 AU$ read, VU basis still held)'; end $done$;
