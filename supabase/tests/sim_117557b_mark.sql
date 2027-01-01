-- Simulation of UPDATE-CYCLE-V743.md section 7, line 4 (and 7), on course 117557B: a new reading of the country guide prints another Nepal mark. Live functions; rolled back. Not part of a pull request.
set local statement_timeout = '110s';
do $t$
declare c record; m0 record; r0 record; v_run uuid := gen_random_uuid(); v_doc uuid := gen_random_uuid(); r jsonb; a jsonb; v_out text := ''; v_user uuid; u record; v_other int; v_ev bigint; w text; z text; v_was text;
begin
  for u in select id from auth.users order by created_at loop
    perform set_config('request.jwt.claims', jsonb_build_object('sub', u.id, 'role', 'authenticated')::text, true); if coalesce(security.current_role_rank(), 0) >= 6 then v_user := u.id; exit; end if; end loop;
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  select k.id, k.stable_key, k.provider_id into strict c from catalogue.courses k join catalogue.course_identifiers i on i.course_id = k.id where i.identifier = '117557B' and k.lifecycle_status = 'active' limit 1;
  select * into strict m0 from catalogue.provider_entry_matrix m where m.provider_id = c.provider_id and m.country_code = 'NP' and m.status = 'active' and m.grade_scale = 'gpa' and m.level_label ~* 'undergraduate' order by m.updated_at desc limit 1;
  v_was := (select string_agg(x->>'min_grade', ', ' order by x->>'min_grade') from jsonb_array_elements(public.website_v3_course(c.stable_key, 'NP') #> '{item,entry,resolution,rows}') x);
  select count(*) into v_other from catalogue.provider_entry_matrix m where m.provider_id = c.provider_id and m.status = 'active' and m.id <> m0.id;
  insert into pipeline.evidence_artifacts select (jsonb_populate_record(e, jsonb_build_object('id', v_doc, 'content_hash', encode(extensions.digest('sim 117557B mark', 'sha256'), 'hex'), 'captured_at', now(), 'created_at', now(), 'evidence_group_key', null, 'capture_version', null))).* from pipeline.evidence_artifacts e join pipeline.entry_matrix_sources q on q.evidence_id = e.id where q.id = m0.source_id;
  update pipeline.entry_matrix_sources set evidence_id = v_doc, content_hash = encode(extensions.digest('sim 117557B mark', 'sha256'), 'hex') where id = m0.source_id;
  insert into pipeline.entry_matrix_runs select (jsonb_populate_record(q, jsonb_build_object('id', v_run, 'content_hash', encode(extensions.digest('sim 117557B mark', 'sha256'), 'hex'), 'state', 'leased', 'review_item_id', null, 'result', null, 'done_at', null, 'created_at', now(), 'updated_at', now()))).* from pipeline.entry_matrix_runs q where q.id = m0.run_id;
  r := public.svc_entry_matrix_record(v_run, jsonb_build_object('reader', 'aer-table-map-v1', 'worker', 'reader-container', 'completeness', jsonb_build_object('status', 'complete'), 'rows', jsonb_build_array(jsonb_build_object('country_code', 'NP', 'country_name', 'Nepal', 'confidence', 0.95,
        'study_level', m0.level_label, 'qualification_name', m0.qualification_name, 'min_grade', 'GPA 3.0', 'min_value', 3.0, 'grade_scale', 'gpa', 'conditions', m0.conditions, 'quote', replace(m0.quote, m0.min_value::numeric::float::text, '3.0')))), 0, null);
  v_out := 'recorded: ' || left(r::text, 300);
  select max(id) into v_ev from pipeline.admin_control_events;
  a := security.entry_matrix_review_apply_v1((r->>'review_item_id')::uuid, 'approve', jsonb_build_object('reviewer', 'simulation'), 'simulation 117557B, rolled back');
  v_out := v_out || ' | applied: ' || left(a::text, 300);
  perform search.refresh_course_enrichment_scoped_v1(array[c.id], true);
  w := (select string_agg(x->>'min_grade', ', ' order by x->>'min_grade') from jsonb_array_elements(public.website_v3_course(c.stable_key, 'NP') #> '{item,entry,resolution,rows}') x);
  z := (select string_agg(x->>'min_grade', ', ' order by x->>'min_grade') from jsonb_array_elements(public.zoho_v3_course(c.stable_key, 'NP') #> '{item,entry,resolution,rows}') x);
  v_out := v_out || format(' | before %s | website %s | zoho %s | other active rows %s then %s | old row now %s', v_was, w, z, v_other, (select count(*) from catalogue.provider_entry_matrix m where m.provider_id = c.provider_id and m.status = 'active' and m.id <> m0.id and m.run_id <> v_run), (select m.status || ' v' || m.version || ' ' || coalesce(m.min_value::text, '-') from catalogue.provider_entry_matrix m where m.id = m0.id));
  if clock_timestamp() > timestamptz '2000-01-01' then raise exception 'SIM sim 117557B mark: %', v_out; end if;
  raise exception 'CF-DBTEST-PASSED sim 117557B mark: %', v_out;
end $t$;
