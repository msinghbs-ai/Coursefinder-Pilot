-- Probe only (branch …-probe, never merged): s2243 rolled-back trial on Sydney with the candidate central configuration of
-- admin coord-s1/2026-12-29/SYDNEY-RELATIVE-DEADLINE-PREFLIGHT.md (central_term_pages and central_term_layout only; no course_section_layout),
-- job 0272b0f1 (29 Dec), reporting year 2027. Everything is rolled back.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare v_p uuid := '68022bdf-43e8-44b3-ac14-e9eed9f71e83'; v_j uuid := '0272b0f1-eb92-4839-8e3e-abaf8f4d238a'; v_counts text; v_rows text; v_n int;
begin
  insert into pipeline.reader_rules(scope, provider_id, field, rule_key, value, state, reason, created_by) values
  ('provider', v_p, 'intakes', 'central_term_pages', '["^https://www\\.sydney\\.edu\\.au/study/applying/application-dates\\.html$"]', 'active', 's2243 probe', null),
  ('provider', v_p, 'intakes', 'central_term_layout', '["audience_line=International students","start_heading=### {year} start dates","stop=Important notes and exceptions","relative_term=Semester 1 (Feb)|Semester 1","relative_term=Semester 2 (Aug)|Semester 2","relative_offset=of the year prior to commencement|-1","relative_offset=of the commencing year|0","include_level=bachelor","exclude_title=Sciences Po|Honours|Doctor of (Medicine|Dental Medicine|Clinical Dentistry|Physiotherapy|Veterinary Medicine)|Graduate Certificate in Pharmacy Practice|Master of (Speech Language Pathology|Indigenous Languages Education)"]', 'active', 's2243 probe', null),
  ('provider', v_p, 'intakes', 'companion_pages', '[]', 'active', 's2243 probe: assumes no separate own apply page', null);
  select count(*), string_agg(reason || ' ' || n, ', ' order by n desc) into v_n, v_counts
    from (select reason, count(*) n from security.d74_deadline_central_proofs_v1(v_p, v_j, 2027) group by 1) x;
  select string_agg(r, ' ; ') into v_rows from (
    select c.course_code || ' ' || i.intake_label || ' start ' || i.start_date || ' close ' || coalesce(x.deadline::text, '-') || ' ' || x.reason r
      from security.d74_deadline_central_proofs_v1(v_p, v_j, 2027) x join catalogue.course_intakes i on i.id = x.intake_id join catalogue.courses c on c.id = x.course_id
     order by (x.reason = 'ROW_VERIFIED') desc, (x.reason = 'START_ROW_RECEIPT_MISSING'), c.course_code, i.start_date limit 12) y;
  raise exception 'CF-DBTEST-PASSED s2243-probe-sydney reasons=[%] rows=[%]', v_counts, v_rows;
end $t$;
