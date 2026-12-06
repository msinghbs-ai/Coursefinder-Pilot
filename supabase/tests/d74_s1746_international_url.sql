do $test$
declare
  provider constant uuid:='fbe38fea-5f2c-4946-9097-1de27ea0940f';
  job constant uuid:='f51e6b42-f59b-4194-873f-c8c844fec2ba';
  dom_evidence constant uuid:='74f3e40a-88e2-457b-90a9-d1cab8807529';
  result text;
begin
  if not security.d74_domestic_course_url_v1('https://www.murdoch.edu.au/course/postgraduate/c1151?studentType=domestic')
    or not security.d74_domestic_course_url_v1('https://www.latrobe.edu.au/courses/example?year=2027&studentType=Dom')
    or security.d74_domestic_course_url_v1('https://www.latrobe.edu.au/courses/example?studentType=int')
    or security.d74_domestic_course_url_v1('https://www.latrobe.edu.au/courses/example?studentType=domain')
    or security.d74_domestic_course_url_v1('https://www.latrobe.edu.au/courses/example#section&studentType=dom') then
    raise exception 's1746: explicit domestic URL decision did not respect query boundaries';
  end if;
  if not exists(select from pipeline.reader_job_item_results r where r.job_id=job and r.evidence_id=dom_evidence
    and r.output->'international_view'='true'::jsonb) then
    raise exception 's1746: no contradictory signed reader fixture';
  end if;
  select r.reason into strict result from security.d74_intake_proofs_v1(provider,job,2027) r
    where r.evidence_id=dom_evidence and r.row_number=1;
  if result is distinct from 'DOMESTIC_VIEW_SELECTED' then
    raise exception 's1746: the exact domestic page lost its typed hold %',result;
  end if;
  raise exception 'CF-DBTEST-PASSED s1746 native retained domestic course proof refuses contradictory international reader flag';
end $test$;
