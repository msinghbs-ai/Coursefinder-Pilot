-- CF-247 s1760 integration fixture (COORD-20261207-332; Charter 4). Run by scripts/ci/db-test.sh inside one transaction that always ends in an
-- exception, so nothing is kept. It passes only when the last block raises CF-DBTEST-PASSED.
-- T1: security.d74_rule_b_v1 against Wollongong's and QUT's approved 2027 calendars: printed period and exact date pass; another date, an
--     unprinted period, an unknown period, a university with no approved calendar and an unprinted month are held with their typed reasons.
-- T2: two approved starts for one period are ambiguous and held.
-- T3: the D74 intake proof no longer holds Wollongong's calendar-backed rows as RULE_B_APPROVED_CALENDAR_REQUIRED, and dated rows keep the
--     DATE_NOT_IN_QUOTE check.
-- T4: the held rows are queued once on the recheck path, and the receipt carries the calendar proof.

do $t1$
declare v_uow uuid; v_qut uuid; v_fli uuid; r jsonb;
begin
  select id into v_uow from catalogue.providers where canonical_name = 'University of Wollongong';
  select id into v_qut from catalogue.providers where canonical_name ilike 'Queensland University of Technology%';
  select id into v_fli from catalogue.providers where canonical_name = 'Flinders University';
  r := security.d74_rule_b_v1(v_uow, 2027, 'session', 'Trimester 1', 'Trimester 1, 2027 at UOW', date '2027-02-08');
  if r ? 'reason' is false or r->>'reason' is not null or r->>'calendar_date' <> '2027-02-08' or r->>'proposal_id' is null then raise exception 'T1.1 %', r; end if;
  r := security.d74_rule_b_v1(v_uow, 2027, 'session', 'Trimester 1', 'Trimester 1, 2027 at UOW', date '2027-02-09');
  if r->>'reason' is distinct from 'RULE_B_DATE_CONFLICT' then raise exception 'T1.2 %', r; end if;
  r := security.d74_rule_b_v1(v_uow, 2027, 'session', 'Trimester 2', 'Trimesters 1, 2', date '2027-05-17');
  if r->>'reason' is distinct from 'RULE_B_PERIOD_NOT_IN_QUOTE' then raise exception 'T1.3 %', r; end if;
  r := security.d74_rule_b_v1(v_uow, 2027, 'session', 'Trimester 9', 'Trimester 9, 2027', date '2027-05-17');
  if r->>'reason' is distinct from 'RULE_B_NO_MATCHING_START' then raise exception 'T1.4 %', r; end if;
  if v_fli is not null and not exists (select from pipeline.calendar_qualify_decisions d where d.provider_id = v_fli and d.verdict = 'approved' and d.withdrawn_at is null and d.edition_year = 2027) then
    r := security.d74_rule_b_v1(v_fli, 2027, 'month', 'Semester 1', 'March', date '2027-03-01');
    if r->>'reason' is distinct from 'RULE_B_APPROVED_CALENDAR_REQUIRED' then raise exception 'T1.5 %', r; end if;
  end if;
  r := security.d74_rule_b_v1(v_qut, 2027, 'month', 'Semester 1', 'February', date '2027-02-22');
  if r->>'reason' is not null or r->>'basis' <> 'month' then raise exception 'T1.6 %', r; end if;
  r := security.d74_rule_b_v1(v_qut, 2027, 'month', 'Semester 1', 'Starts in semester one', date '2027-02-22');
  if r->>'reason' is distinct from 'RULE_B_PERIOD_NOT_IN_QUOTE' then raise exception 'T1.7 %', r; end if;
end $t1$;

do $t2$
declare v_uow uuid; v_id uuid; r jsonb;
begin
  select id into v_uow from catalogue.providers where canonical_name = 'University of Wollongong';
  select proposal_id into v_id from pipeline.calendar_qualify_decisions d where d.provider_id = v_uow and d.verdict = 'approved' and d.withdrawn_at is null and d.edition_year = 2027
   order by d.decided_at desc limit 1;
  update pipeline.calendar_qualify_decisions set quotes = quotes || jsonb_build_array(jsonb_build_object('date', '2027-02-15', 'quote', '15 Feb - Trimester 1 - session commences', 'period', 'trimester 1'))
   where proposal_id = v_id;
  r := security.d74_rule_b_v1(v_uow, 2027, 'session', 'Trimester 1', 'Trimester 1, 2027 at UOW', date '2027-02-08');
  if r->>'reason' is distinct from 'RULE_B_AMBIGUOUS_START' then raise exception 'T2 %', r; end if;
  raise exception 'T2 rollback' using errcode = 'P0002';
exception when sqlstate 'P0002' then null;
end $t2$;

do $t3$
declare v_uow uuid; v_job uuid; n_old int; n_ok int; d text := pg_get_functiondef('security.d74_intake_proofs_v1(uuid,uuid,integer)'::regprocedure);
begin
  select id into v_uow from catalogue.providers where canonical_name = 'University of Wollongong';
  select b.job_id into v_job from pipeline.d74_row_dispositions x join pipeline.d74_field_batches b on b.id = x.batch_id and b.field = 'intakes'
   where b.provider_id = v_uow and x.reason = 'RULE_B_APPROVED_CALENDAR_REQUIRED' order by b.created_at desc limit 1;
  if v_job is null then raise exception 'T3.0 no Wollongong Rule B job'; end if;
  select count(*) filter (where v.reason = 'RULE_B_APPROVED_CALENDAR_REQUIRED'), count(*) filter (where v.reason in ('ROW_VERIFIED', 'FIELD_ALREADY_FILLED'))
    into n_old, n_ok from security.d74_intake_proofs_v1(v_uow, v_job, 2027) v;
  if n_old > 0 or n_ok = 0 then raise exception 'T3.1 Wollongong job %: % still held for a calendar, % proven', v_job, n_old, n_ok; end if;
  if strpos(d, 'security.d74_rule_b_v1(p_provider,p_year,r.fact->>''kind'',r.fact->>''period'',r.fact->>''quote'',r.read_date)') = 0
     or strpos(d, 'then ''DATE_NOT_IN_QUOTE''') = 0 then raise exception 'T3.2 the proof wiring is not as expected'; end if;
end $t3$;

do $t4$
declare v_uow uuid; n int;
begin
  select id into v_uow from catalogue.providers where canonical_name = 'University of Wollongong';
  select count(*) into n from pipeline.d74_official_link_rechecks q where q.provider_id = v_uow and q.field = 'intakes' and q.rechecked_batch_id is null
     and exists (select from pipeline.d74_row_dispositions d where d.batch_id = q.source_batch_id and (d.evidence_id, d.row_number) = (q.evidence_id, q.row_number)
                   and d.reason = 'RULE_B_APPROVED_CALENDAR_REQUIRED');
  if n = 0 then raise exception 'T4.1 no Wollongong Rule B row was queued'; end if;
  if strpos(pg_get_functiondef('security.d74_intake_batch_v1(uuid,uuid,integer,integer)'::regprocedure), '''rule_b'',(select x from (select security.d74_rule_b_v1(') = 0 then
    raise exception 'T4.2 the receipt has no calendar proof'; end if;
end $t4$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1760 (T1 typed Rule B proofs, T2 ambiguous held, T3 Wollongong rows proven, T4 queued and receipt)'; end $done$;
