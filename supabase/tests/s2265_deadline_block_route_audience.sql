-- Guards: CF-247 s2265 Deadline-BlockRouteAudienceStop (COORD-S1 release 434 section 1). Run after its migration in one transaction, then rolled back.
--   (A) the invented pages of the contract spec, read by the database function: only the part from the audience line to the stop line gives a date;
--   (B) every university with a central layout switched on and neither key in it reads its newest stored central page as the whole page: at least one
--       dated term, and the same terms when the page is read with a stop line it does not print.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '60s';  -- fixed: below the Management API's answer limit
do $t$
declare v_base jsonb := '{"block_heading":"{term} {year}","terms":["Term A"],"line_order":"label_date","separator":":","deadline_label":"Applications close","start_label":"Starts","date_formats":["FMDD FMMonth YYYY"]}';
        v_keys jsonb := '{"audience_line":"International applicants","stop":["Domestic applicants"]}'; b10 text := E'Term A 2031\nApplications close: 10 May 2031\nStarts: 26 July 2031\n';
        b31 text := E'Term A 2031\nApplications close: 31 May 2031\nStarts: 26 July 2031\n'; i text := E'International applicants\n'; d text := E'Domestic applicants\n'; r record; v_n int := 0; v_u int := 0; v_t int; v_lay jsonb; v_text text; a text; z text;
begin
  for r in select * from (values
      (1, i || b10 || d, v_keys, '2031-05-10'), (2, i || E'See each course\n' || d || b31, v_keys, null), (3, i || b10 || d || b31, v_keys, '2031-05-10'),
      (4, d || b31 || i || b10, v_keys, '2031-05-10'), (5, b31, v_keys, null), (6, upper(i) || b10, v_keys, '2031-05-10'),
      (7, d || b31, '{}'::jsonb, '2031-05-31'), (8, b10 || d || b31, '{}'::jsonb, '2031-05-10,2031-05-31'), (9, b31 || i || b10, v_keys - 'stop', '2031-05-10'), (10, b10 || d || b31, v_keys - 'audience_line', '2031-05-10')) c(n, page, keys, want) loop
    select string_agg(x.deadline::text, ',' order by x.deadline) into a from security.central_term_dates_v1(r.page, v_base || r.keys, 2031) x;
    if a is distinct from r.want then raise exception 's2265 (A): case % gives %, expected %', r.n, a, r.want; end if;
    v_n := v_n + 1;
  end loop;
  for r in select distinct q.provider_id from pipeline.reader_rules q where q.rule_key = 'central_term_layout' and q.state = 'active' and q.provider_id is not null loop
    v_lay := security.reader_layout_v1(security.reader_rule_v1(r.provider_id, 'intakes', 'central_term_layout', '[]'::jsonb)) || jsonb_build_object('date_formats', security.reader_rule_v1(r.provider_id, 'intakes', 'date_formats', null));
    continue when v_lay ? 'relative_terms' or v_lay ? 'audience_line' or v_lay ? 'stop';
    select t.output ->> 'text' into v_text from pipeline.evidence_artifacts e join pipeline.reader_job_results t on t.evidence_id = e.id and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 = e.content_hash
     where e.entity_id = r.provider_id and exists (select 1 from jsonb_array_elements_text(security.reader_rule_v1(r.provider_id, 'intakes', 'central_term_pages', '[]'::jsonb)) p where e.source_url ~ p)
     order by e.captured_at desc nulls last, t.recorded_at desc limit 1;
    select string_agg(x::text, '|' order by x.term), count(*) into a, v_t from security.central_term_dates_v1(v_text, v_lay, security.d74_reporting_year_v1()) x;
    select string_agg(x::text, '|' order by x.term) into z from security.central_term_dates_v1(v_text, v_lay || '{"stop":["s2265 a line no page prints"]}', security.d74_reporting_year_v1()) x;
    if v_t < 1 or a is distinct from z then raise exception 's2265 (B): % terms, or a different reading', v_t; end if;
    v_u := v_u + 1;
  end loop;
  if v_u < 1 then raise exception 's2265 (B): no switched-on block layout to read'; end if;
  raise exception 'CF-DBTEST-PASSED s2265: % invented pages as expected; % switched-on block layout(s) read as before', v_n, v_u;
end $t$;
