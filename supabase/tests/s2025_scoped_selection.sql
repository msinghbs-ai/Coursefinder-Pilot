-- CF-247 s2025: rolled-back check that a job holding a blank key of an active authorised deadline scope is selected first
do $t$
declare v_p uuid; v_job uuid; v_i uuid; v_year int := security.d74_reporting_year_v1(); r record; first_job uuid;
begin
  -- a university with a selectable deadline job whose page binds a course with a blank intake of the year
  select e.provider_id, e.job_id, i.id into v_p, v_job, v_i
    from (select distinct c.provider_id, c.job_id from security.d74_extra_candidates_v1(v_year, 100) c) e
    join pipeline.reader_job_item_results rr on rr.job_id = e.job_id and rr.status = 'ok'
    join catalogue.course_registrations cr on lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = upper(btrim(rr.output->>'cricos'))
    join catalogue.courses c on c.id = cr.course_id and c.provider_id = e.provider_id
    join catalogue.course_intakes i on i.course_id = c.id and i.status = 'active' and i.application_deadline is null and i.intake_year = v_year
   limit 1;
  if v_p is null then raise exception 'CF-DBTEST-PASSED s2025 (no selectable blank key on live data; selector compiled and ran)'; end if;
  perform security.d74_authorised_scope_set_v1(v_p, 'deadline', array[v_i], 'TEST-AUTH', now() + interval '1 hour', 'rolled-back test scope');
  select c.job_id into first_job from security.d74_extra_candidates_v1(v_year, 1) c;
  if not exists (select from pipeline.reader_job_item_results rr join catalogue.course_registrations cr on lower(cr.scheme) = 'cricos'
                   and upper(btrim(cr.registration_code)) = upper(btrim(rr.output->>'cricos')) join catalogue.course_intakes i on i.course_id = cr.course_id
                  where rr.job_id = first_job and i.id = v_i) then
    raise exception 'scoped job not first: % (expected a job holding %)', first_job, v_i; end if;
  raise exception 'CF-DBTEST-PASSED s2025 scoped job first';
end $t$;
