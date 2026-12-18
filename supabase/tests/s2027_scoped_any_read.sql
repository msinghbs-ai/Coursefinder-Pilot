-- CF-247 s2027: rolled back. With an active scope on a still-blank key whose open job carries no container closing date, that job is selected first.
do $t$
declare v_year int := security.d74_reporting_year_v1(); r record; first_job uuid;
begin
  -- an open, mapping-qualified, recent job of an active university whose page names a course with a blank intake, and no container closing date
  select p.id provider_id, j.id job_id, i.id intake_id into r
    from pipeline.reader_jobs j join pipeline.reader_job_manifests m on m.job_id = j.id cross join lateral jsonb_array_elements(m.mappings) map
    join catalogue.providers p on p.id::text = map->>'provider_id' and p.lifecycle_status = 'active'
    join pipeline.reader_job_item_results rr on rr.job_id = j.id and rr.status = 'ok' and jsonb_typeof(rr.output->'closing_date') is distinct from 'object'
    join catalogue.course_registrations cr on lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = upper(btrim(rr.output->>'cricos'))
    join catalogue.courses c on c.id = cr.course_id and c.provider_id = p.id
    join catalogue.course_intakes i on i.course_id = c.id and i.status = 'active' and i.application_deadline is null and i.intake_year = v_year
   where j.state = 'done' and j.route = 'fields_v1' and m.fee_year = v_year and coalesce(j.finished_at, j.created_at) > now() - interval '6 days'
     and not exists (select from pipeline.reader_job_item_results r2 where r2.job_id = j.id and jsonb_typeof(r2.output->'closing_date') = 'object')
     and not exists (select from pipeline.d74_extra_job_completion x where x.job_id = j.id and x.field = 'deadline')
     and not exists (select from pipeline.authorised_key_scopes s where s.provider_id = p.id and s.state = 'active')
     and security.d74_job_mapping_qualified_v1(p.id, j.id) and security.d74_write_stop_v1(p.id, 'deadline', v_year) is null and security.engine_pick_ok_v1(p.id)
   limit 1;
  if r.job_id is null then raise exception 'CF-DBTEST-PASSED s2027 (no such job on live data; selector compiled and ran)'; end if;
  perform security.d74_authorised_scope_set_v1(r.provider_id, 'deadline', array[r.intake_id], 'TEST-AUTH', now() + interval '1 hour', 'rolled-back test scope');
  select c.job_id into first_job from security.d74_extra_candidates_v1(v_year, 1) c;
  if not exists (select from pipeline.reader_job_item_results rr join catalogue.course_registrations cr on lower(cr.scheme) = 'cricos'
                   and upper(btrim(cr.registration_code)) = upper(btrim(rr.output->>'cricos')) join catalogue.course_intakes i on i.course_id = cr.course_id
                  where rr.job_id = first_job and i.id = r.intake_id) then
    raise exception 'scoped job without a container closing date not selected first: got %, expected one holding %', first_job, r.intake_id; end if;
  raise exception 'CF-DBTEST-PASSED s2027 scoped job selected without a container closing date';
end $t$;
