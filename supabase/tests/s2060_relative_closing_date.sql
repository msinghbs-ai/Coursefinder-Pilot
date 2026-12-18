-- CF-247 s2060: rolled back. On the stored central page a7cbfec6 (sha 21532922...), with a test layout (configuration lives only in this test):
--   (a) Semester 2 (start 2027-08-02) resolves 2027-05-29; (b) Semester 1 resolves 2026-12-01, which the central proof refuses as past (before today);
--   (c) the start is the printed start only (an intake on another date cannot match it); (e) a domestic audience block yields nothing and the
--   domestic dates (31 January, 15 July) never appear; conflicts give nothing; existing dated layouts are unchanged (no relative roles).
do $t$
declare txt text; lay jsonb; r record; n int; fmt jsonb;
begin
  select o.output->>'text' into txt from pipeline.reader_job_results o join pipeline.evidence_artifacts e on e.id = o.evidence_id and e.content_hash = o.evidence_sha256
   where e.id = 'a7cbfec6-a017-4195-b2a3-f198c09de314' and e.content_hash = '21532922eb1d3abe82f156d65795218af664a1664cd342ff48cc1198b60d5915'
     and o.route = 'page_text_v1' and o.status = 'ok' order by o.recorded_at desc limit 1;
  if txt is null then raise exception 'stored page text not found'; end if;
  fmt := security.reader_rule_v1(null, 'intakes', 'date_formats', null);
  lay := security.reader_layout_v1(jsonb_build_array('audience_line=International students', 'stop=### Research',
           'relative_term=Semester 1 (Feb)|Semester 1', 'relative_term=Semester 2 (Aug)|Semester 2',
           'relative_offset=of the commencing year|0', 'relative_offset=of the year prior to commencement|-1',
           'start_heading=### {year} start dates', 'include_level=masters_coursework')) || jsonb_build_object('date_formats', fmt);
  if not (lay ? 'relative_terms' and lay ? 'relative_offsets' and lay ? 'include_levels' and lay ? 'audience_line' and lay ? 'start_heading') then
    raise exception 'layout roles not read: %', lay; end if;
  select count(*) into n from security.central_term_dates_v1(txt, lay, 2027);
  if n <> 2 then raise exception 'expected 2 terms, got %', n; end if;
  select * into r from security.central_term_dates_v1(txt, lay, 2027) x where x.term = 'Semester 2';
  if r.start_date <> date '2027-08-02' or r.deadline <> date '2027-05-29' then raise exception '(a) Semester 2: %', row_to_json(r); end if;
  select * into r from security.central_term_dates_v1(txt, lay, 2027) x where x.term = 'Semester 1';
  if r.start_date <> date '2027-02-22' or r.deadline <> date '2026-12-01' then raise exception '(b) Semester 1: %', row_to_json(r); end if;
  if r.deadline >= (now() at time zone 'Australia/Melbourne')::date then raise exception '(b) Semester 1 is not past'; end if;
  -- (c) another year has no start table: nothing
  if exists (select from security.central_term_dates_v1(txt, lay, 2028)) then raise exception '(c) a year without a printed start resolved'; end if;
  -- (e) the domestic block yields nothing; domestic dates never appear
  if exists (select from security.central_term_dates_v1(txt, lay || jsonb_build_object('audience_line', 'Domestic students', 'stop', '["International students"]'::jsonb), 2027)) then
    raise exception '(e) a domestic block resolved'; end if;
  if exists (select from security.central_term_dates_v1(txt, lay, 2027) x where x.deadline in (date '2027-01-31', date '2027-07-15')) then raise exception '(e) domestic date used'; end if;
  -- a conflicting second offset reading for the same row gives nothing for that term
  if exists (select from security.central_term_dates_v1(txt, lay || jsonb_build_object('relative_offsets', '["of the commencing year|0","the commencing year|1"]'::jsonb), 2027) x where x.term = 'Semester 2') then
    raise exception 'a conflicting offset resolved'; end if;
  -- a deny line is never used
  if exists (select from security.central_term_dates_v1(txt, lay || jsonb_build_object('deny', '["29 May"]'::jsonb), 2027) x where x.term = 'Semester 2') then
    raise exception 'a denied row was used'; end if;
  -- existing dated layouts unchanged: no relative roles, the dated reader answers as before (nothing on this page)
  if exists (select from security.central_term_dates_v1(txt, security.reader_layout_v1('["block_heading={term}, {year}","line_order=date_label","separator= — ","deadline_label=Last day to apply","start_label=Commencement date","term=Semester 1"]'::jsonb) || jsonb_build_object('date_formats', fmt), 2027)) then
    raise exception 'dated layout changed'; end if;
  raise exception 'CF-DBTEST-PASSED s2060 relative closing dates';
end $t$;
