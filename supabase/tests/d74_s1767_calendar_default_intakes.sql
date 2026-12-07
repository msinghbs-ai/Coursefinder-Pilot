-- CF-247 s1767 integration fixture (COORD-20261207-387 items 1, 2, 4; D80; defects 16 and 12). Run by scripts/ci/db-test.sh inside one transaction
-- that always ends in an exception, so nothing is kept. It passes only when the last block raises CF-DBTEST-PASSED.
-- T1: ANU v8 (calendar block, default_intakes true): a page with no 2027 intake gets one calendar_default fact per period; a page with a 2027
--     intake keeps its own facts; a mapping without default_intakes adds nothing.
-- T2: the calendar proof on ANU's stored calendar evidence passes; another date, a missing evidence and an unprinted quote are held with typed reasons.
-- T3: defect 16: ANU v8's {year} pattern selects stored 2027 program pages.
-- T4: with ANU v8 as the active intakes version, the D74 proof gives calendar rows a calendar decision instead of QUOTE_NOT_ON_PAGE, and the
--     candidates take ANU's job.
-- T5: defect 12: the trigger exists, and a page_text_v1 result re-queues a page's held QUOTE_NOT_ON_PAGE row.

do $t$
declare v_anu uuid := 'e47a940d-186f-4a17-bb22-2b794b73248c'; m jsonb; a jsonb; r jsonb; n int; v_job uuid := 'f76c95d9-dbfe-4a6a-b400-b127c1d39e3c'; x record;
begin
  select mapping into m from pipeline.uni_adapter_mapping_versions where provider_id = v_anu and version = 8;
  a := security.d74_calendar_intakes_v1(m, 2027, '{"intakes": []}'::jsonb);
  if jsonb_array_length(a) <> 2 or a->0->>'kind' <> 'calendar_default' or a->0->>'date' <> '2027-02-22' or a->1->>'date' <> '2027-07-26'
     or a->0->>'evidence_id' <> '871e7475-7dde-44e4-b734-8c793047387f' or a->0->>'quote' <> '22 Feb Semester 1 begins 2027' then raise exception 'T1.1 %', a; end if;
  a := security.d74_calendar_intakes_v1(m, 2027, '{"intakes": [{"year": 2027, "date": "2027-03-01", "kind": "dated", "quote": "x"}]}'::jsonb);
  if jsonb_array_length(a) <> 1 or a->0->>'kind' <> 'dated' then raise exception 'T1.2 %', a; end if;
  a := security.d74_calendar_intakes_v1(m - 'calendar', 2027, '{}'::jsonb);
  if a <> '[]'::jsonb then raise exception 'T1.3 %', a; end if;

  r := security.d74_calendar_default_v1(v_anu, 2027, security.d74_calendar_intakes_v1(m, 2027, '{}'::jsonb)->0);
  if r->>'reason' is not null or r->>'sha256' is null then raise exception 'T2.1 %', r; end if;
  r := security.d74_calendar_default_v1(v_anu, 2027, (security.d74_calendar_intakes_v1(m, 2027, '{}'::jsonb)->0) || '{"date": "2027-02-23"}');
  if r->>'reason' is distinct from 'CALENDAR_DATE_NOT_IN_QUOTE' then raise exception 'T2.2 %', r; end if;
  r := security.d74_calendar_default_v1(v_anu, 2027, (security.d74_calendar_intakes_v1(m, 2027, '{}'::jsonb)->0) || jsonb_build_object('evidence_id', gen_random_uuid()));
  if r->>'reason' is distinct from 'CALENDAR_EVIDENCE_MISSING' then raise exception 'T2.3 %', r; end if;
  r := security.d74_calendar_default_v1(v_anu, 2027, (security.d74_calendar_intakes_v1(m, 2027, '{}'::jsonb)->0) || '{"quote": "22 Feb Semester 1 starts on the moon"}');
  if r->>'reason' is distinct from 'CALENDAR_QUOTE_NOT_ON_EVIDENCE' then raise exception 'T2.4 %', r; end if;

  n := (security.mapping_qualify_pages_v2(v_anu, 8)->>'count')::int;
  if n = 0 then raise exception 'T3 ANU v8 {year} pattern still selects no page'; end if;

  update pipeline.mapping_module_state set active_version = 8 where provider_id = v_anu and module = 'intakes';
  select count(*) filter (where p.reason = 'QUOTE_NOT_ON_PAGE') held_q, count(*) cal,
         count(*) filter (where p.reason in ('ROW_VERIFIED', 'FIELD_ALREADY_FILLED')) ok
    into x from security.d74_intake_proofs_v1(v_anu, v_job, 2027) p
   where p.quote in ('22 Feb Semester 1 begins 2027', '26 Jul Semester 2 begins 2027');
  if x.cal = 0 then raise exception 'T4.1 no calendar rows in the ANU proof'; end if;
  if x.held_q > 0 then raise exception 'T4.2 % calendar rows still judged against the course page', x.held_q; end if;
  raise notice 'T4 ANU calendar rows: %, proven or already filled: %', x.cal, x.ok;
  if strpos(pg_get_functiondef('security.d74_intake_candidates_v1(integer,integer)'::regprocedure), 'calendar''->>''default_intakes''') = 0 then raise exception 'T4.3 candidates'; end if;
  if strpos(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure), 'security.d74_calendar_intakes_v1(v.mapping, v_year, sp.o)') = 0 then raise exception 'T4.4 qualify'; end if;

  if not exists (select from pg_trigger where tgname = 'd74_quote_recheck_on_page_text') then raise exception 'T5.1 no trigger'; end if;
  select d.evidence_id, d.batch_id into x from pipeline.d74_row_dispositions d join pipeline.d74_field_batches b on b.id = d.batch_id
    join pipeline.evidence_artifacts e on e.id = d.evidence_id
    join catalogue.course_links l on l.course_id = d.course_id and l.url = e.source_url and l.status = 'active' and l.link_type in ('official_course','official')
   where d.reason = 'QUOTE_NOT_ON_PAGE'
     and not exists (select from pipeline.d74_row_dispositions d2 join pipeline.d74_field_batches b2 on b2.id = d2.batch_id
                      where b2.job_id = b.job_id and (d2.evidence_id, d2.row_number) = (d.evidence_id, d.row_number) and b2.created_at > b.created_at)
   order by b.created_at desc limit 1;
  if x.evidence_id is not null then
    delete from pipeline.d74_official_link_rechecks q where q.evidence_id = x.evidence_id;
    n := security.d74_quote_recheck_enqueue_v1(x.evidence_id);
    if n = 0 then raise exception 'T5.2 the held row of page % was not queued', x.evidence_id; end if;
  end if;
end $t$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1767 (T1 calendar facts, T2 calendar proof, T3 {year} pages, T4 D74 and qualify wiring, T5 quote recheck)'; end $done$;
