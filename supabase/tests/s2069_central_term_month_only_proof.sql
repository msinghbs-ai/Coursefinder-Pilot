-- CF-247 s2069, rolled back, synthetic course sections only: a month-only row proves only with month_formats, the right course code and the intake
-- start's own month; a different month is refused; text that is no month stays unproved; another course's code is refused; dated rows and a layout
-- without month_formats are unchanged; a malformed month format is refused. Ends with CF-DBTEST-PASSED.
do $t$
declare lay jsonb := '{"open":"Course section","close":"End section","identity":"Course code","table":"Starts","row_order":"term_date",
                       "separators":[" - "],"terms":["Term A","Term B"],"date_formats":["DD Month YYYY"]}';
  txt text; r jsonb; s date := date '2027-08-02';
  page text := E'Course section\nStarts\n%ROW%\nCourse code\n%CODE%\nEnd section';
begin
  txt := replace(replace(page, '%ROW%', 'Term B - August'), '%CODE%', 'X123');
  r := security.course_section_term_proof_v1(txt, lay, 'X123', array['Term B'], s);
  if r->>'hold' is distinct from 'unproved_date' then raise exception '(1) without month_formats a month-only row must stay unproved: %', r; end if;
  r := security.course_section_term_proof_v1(txt, lay || '{"month_formats":["FMMonth"]}', 'X123', array['Term B'], s);
  if r->>'hold' is not null or (r#>>'{proof,rows,0,month_only}') is distinct from 'true' then raise exception '(2) a matching month-only row did not prove: %', r; end if;
  r := security.course_section_term_proof_v1(txt, lay || '{"month_formats":["FMMonth"]}', 'X123', array['Term B'], date '2027-07-26');
  if r->>'hold' is distinct from 'different_start' then raise exception '(3) a different month was not refused: %', r; end if;
  r := security.course_section_term_proof_v1(replace(txt, 'August', 'Later'), lay || '{"month_formats":["FMMonth"]}', 'X123', array['Term B'], s);
  if r->>'hold' is distinct from 'unproved_date' then raise exception '(4) text that is no month must stay unproved: %', r; end if;
  r := security.course_section_term_proof_v1(replace(txt, E'\nX123\n', E'\nY999\n'), lay || '{"month_formats":["FMMonth"]}', 'X123', array['Term B'], s);
  if r->>'hold' is distinct from 'identity_or_table' then raise exception '(5) a page printing another code was not refused: %', r; end if;
  txt := replace(replace(page, '%ROW%', 'Term B - 02 August 2027'), '%CODE%', 'X123');
  r := security.course_section_term_proof_v1(txt, lay || '{"month_formats":["FMMonth"]}', 'X123', array['Term B'], s);
  if r->>'hold' is not null or r #> '{proof,rows,0}' ? 'month_only' then raise exception '(6) a dated row changed: %', r; end if;
  r := security.course_section_term_proof_v1(txt, lay, 'X123', array['Term B'], date '2027-08-03');
  if r->>'hold' is distinct from 'different_start' then raise exception '(6) a dated row with another start changed: %', r; end if;
  r := security.course_section_term_proof_v1(replace(replace(page, '%ROW%', 'Term B - August'), '%CODE%', 'X123'), lay || '{"month_formats":["YYYY"]}', 'X123', array['Term B'], s);
  if r->>'hold' is distinct from 'invalid_scope' then raise exception '(7) a non-month format was accepted: %', r; end if;
  -- (8) the layout role and an existing layout unchanged
  if security.reader_layout_v1('["month_format=FMMonth","month_format=FMMon","term=A"]'::jsonb)->'month_formats' is distinct from '["FMMonth","FMMon"]'::jsonb then raise exception '(8) month_format role'; end if;
  if security.reader_layout_v1('["open=O","term=A","separator= - "]'::jsonb) <> '{"open":"O","terms":["A"],"separators":[" - "],"separator":" - "}'::jsonb then
    raise exception '(8) an existing layout changed: %', security.reader_layout_v1('["open=O","term=A","separator= - "]'::jsonb); end if;
  raise exception 'CF-DBTEST-PASSED s2069';
end $t$;
