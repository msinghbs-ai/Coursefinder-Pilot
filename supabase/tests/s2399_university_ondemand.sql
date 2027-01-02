-- CF-247 s2399 UI-University-OnDemand, rolled back. Universities, settings, pages and people are picked at run time; nothing is named here.
--   (1) in two countries: a signed Platform Admin reads the panel of a university with a saved version and stored course pages, tests that version on every stored course page, and reads the result of an earlier test;
--   (2) the test writes no catalogue value, adds no switched-on version and leaves one receipt;
--   (3) stopped: no signature, a Pipeline Operator who tests, a version that does not exist, a university without a stored course page, a field Admit now does not take, no field at all;
--   (4) Admit now for the whole university with a university field and a named-course field makes one call that the existing report tells.
-- A missing prerequisite fails the test (test setup). Ends with CF-DBTEST-PASSED. All rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_pa uuid; v_op uuid; x record; v jsonb; r jsonb; w jsonb; v_cc text[] := '{}'; v_n int; v_active text; v_ev bigint; v_ok boolean; v_none uuid; v_ver int; v_found int := 0; v_t timestamptz; v_ms int := 0; v_out jsonb := '[]'::jsonb;
begin
  select u.user_id into v_pa from security.user_roles u join security.roles o on o.code = u.role_code and o.status = 'active' join auth.users a on a.id = u.user_id where coalesce(o.access_rank, o.rank) = 6 and (u.expires_at is null or u.expires_at > now()) limit 1;
  if v_pa is null then raise exception 'test setup: no Platform Admin'; end if;
  select u.user_id into v_op from security.user_roles u join security.roles o on o.code = u.role_code and o.status = 'active' where coalesce(o.access_rank, o.rank) = 4 and (u.expires_at is null or u.expires_at > now())
     and not exists (select 1 from security.user_roles z join security.roles y on y.code = z.role_code where z.user_id = u.user_id and coalesce(y.access_rank, y.rank) > 4) order by u.user_id limit 1;
  if v_op is null then raise exception 'test setup: no Pipeline Operator'; end if;
  -- (3) no signature
  v_ok := false; begin perform public.admin_university_ondemand_v1('view', '{}'::jsonb); exception when insufficient_privilege then v_ok := true; end;
  if not v_ok then raise exception '(3) the panel opens without a signature'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', v_pa, 'role', 'authenticated')::text, true);
  if security.current_role_rank() <> 6 then raise exception 'test setup: the signed rank is %', security.current_role_rank(); end if;
  for x in select distinct on (k.iso_alpha2) k.iso_alpha2::text cc, m.provider_id, m.version, s.job_id from pipeline.uni_adapter_mapping_versions m join catalogue.providers p on p.id = m.provider_id and p.lifecycle_status = 'active' join ref.countries k on k.id = p.country_id
             join pipeline.reader_submissions s on s.route = 'fields_v1' and m.provider_id = any (s.provider_ids) and s.submitted_at > now() - interval '4 days' and s.items between 5 and 120
             join pipeline.reader_job_manifests f on f.job_id = s.job_id and f.mappings @> jsonb_build_array(jsonb_build_object('provider_id', m.provider_id, 'mapping_version', m.version)) join pipeline.reader_jobs j on j.id = s.job_id and j.state = 'done'
            where m.state = 'draft' and m.mapping ? 'patterns' and k.iso_alpha2 in (select distinct z.iso_alpha2 from ref.countries z) order by k.iso_alpha2, s.submitted_at desc
  loop
    exit when cardinality(v_cc) >= 3;
    v_t := clock_timestamp(); v := public.admin_university_ondemand_v1('view', jsonb_build_object('provider_id', x.provider_id)); v_ms := greatest(v_ms, (extract(epoch from clock_timestamp() - v_t) * 1000)::int);
    if v->>'name' is null or jsonb_array_length(v->'admit_fields') <> (select count(*) from security.university_ondemand_fields_v1()) or not (v#>>'{can,test}')::boolean then raise exception '(1) the panel is not whole: %', left(v::text, 600); end if;
    if not exists (select 1 from jsonb_array_elements(v->'versions') q where (q->>'version')::int = x.version) and jsonb_array_length(v->'versions') < 10 then raise exception '(1) the saved version is not listed'; end if;
    if exists (select 1 from jsonb_array_elements(v->'settings') q where (q->>'may_switch_on')::boolean and q#>>'{saved,state}' <> 'qualified') then raise exception '(1) a version that is not qualified may be switched on'; end if;
    -- an earlier test, told
    w := public.admin_university_ondemand_v1('test_result', jsonb_build_object('provider_id', x.provider_id, 'jobs', jsonb_build_array(x.job_id)));
    if not (w->>'settled')::boolean or (w->>'read')::int + (w->>'failed')::int <> (w->>'pages')::int or (w->>'nothing_found')::int > (w->>'read')::int then raise exception '(1) the result does not add up: %', (w - 'lines'); end if;
    v_found := v_found + (select coalesce(sum((q.value->>'pages')::int), 0) from jsonb_each(w->'fields') q)::int;
    -- the test itself
    select md5(coalesce(string_agg(s.module || s.active_version::text, ',' order by s.module), '')) into v_active from pipeline.mapping_module_state s where s.provider_id = x.provider_id;
    select coalesce(max(id), 0) into v_ev from pipeline.admin_control_events;
    select count(distinct g.evidence_id) into v_n from pipeline.coverage_course_pages g join catalogue.courses c on c.id = g.course_id and c.lifecycle_status = 'active' join pipeline.evidence_artifacts e on e.id = g.evidence_id and e.storage_path is not null where g.provider_id = x.provider_id and g.status = 'bound';
    continue when v_n = 0;
    r := public.admin_university_ondemand_v1('test', jsonb_build_object('provider_id', x.provider_id, 'version', x.version));
    if (r->>'pages')::int <> v_n or jsonb_array_length(r->'jobs') = 0 then raise exception '(1) the test does not read every stored course page: % of %', r, v_n; end if;
    w := public.admin_university_ondemand_v1('test_result', jsonb_build_object('provider_id', x.provider_id, 'jobs', r->'jobs'));
    if jsonb_array_length(w->'jobs') = 0 or exists (select 1 from jsonb_array_elements(w->'jobs') q where not exists (select 1 from pipeline.uni_adapter_mapping_versions z join pipeline.uni_adapter_mapping_versions y on y.provider_id = z.provider_id and y.mapping = z.mapping
         where z.provider_id = x.provider_id and z.version = (q->>'version')::int and y.version = x.version)) then  -- two versions with the same content carry the newer number
      raise exception '(1) the test read another version: %', (w - 'lines'); end if;
    if v_active <> (select md5(coalesce(string_agg(s.module || s.active_version::text, ',' order by s.module), '')) from pipeline.mapping_module_state s where s.provider_id = x.provider_id) then raise exception '(2) a test changed what is switched on'; end if;
    if (select count(*) from pipeline.admin_control_events a where a.id > v_ev and a.action = 'university_test' and a.actor = v_pa) <> 1 then raise exception '(2) the test left no receipt'; end if;
    v_cc := v_cc || x.cc; v_out := v_out || jsonb_build_object('cc', x.cc, 'pages', r->'pages', 'read', r->'read', 'reused', r->'reused');
    if v_ver is null then
      v_ver := x.version;
      -- (3) for this university
      v_ok := false; begin perform public.admin_university_ondemand_v1('test', jsonb_build_object('provider_id', x.provider_id, 'version', 999999)); exception when invalid_parameter_value then v_ok := true; end;
      if not v_ok then raise exception '(3) a version that does not exist is tested'; end if;
      v_ok := false; begin perform public.admin_university_ondemand_v1('admit', jsonb_build_object('provider_id', x.provider_id, 'fields', jsonb_build_array('no_such_field'))); exception when invalid_parameter_value then v_ok := true; end;
      if not v_ok then raise exception '(3) an unknown field is admitted'; end if;
      v_ok := false; begin perform public.admin_university_ondemand_v1('admit', jsonb_build_object('provider_id', x.provider_id, 'fields', '[]'::jsonb)); exception when invalid_parameter_value then v_ok := true; end;
      if not v_ok then raise exception '(3) no field at all is admitted'; end if;
      -- (4)
      r := public.admin_university_ondemand_v1('admit', jsonb_build_object('provider_id', x.provider_id, 'fields', jsonb_build_array('english', 'links')));
      w := public.admit_now_university_status_v1((r->>'bundle')::uuid);
      if jsonb_array_length(r->'requests') <> 2 or not (w->>'found')::boolean or not (w->'fields' ? 'links' and w->'fields' ? 'english') then raise exception '(4) the one call is not told: % %', r, w; end if;
      if public.admin_university_ondemand_v1('view', jsonb_build_object('provider_id', x.provider_id))#>>'{last_admit,bundle}' <> r->>'bundle' then raise exception '(4) the panel does not find its own call again'; end if;
      -- (3) a Pipeline Operator
      perform set_config('request.jwt.claims', json_build_object('sub', v_op, 'role', 'authenticated')::text, true);
      if security.current_role_rank() <> 4 then raise exception 'test setup: the operator rank is %', security.current_role_rank(); end if;
      v_ok := false; begin perform public.admin_university_ondemand_v1('test', jsonb_build_object('provider_id', x.provider_id, 'version', x.version)); exception when insufficient_privilege then v_ok := true; end;
      if not v_ok then raise exception '(3) a Pipeline Operator tests settings'; end if;
      if (public.admin_university_ondemand_v1('view', jsonb_build_object('provider_id', x.provider_id))#>>'{can,test}')::boolean then raise exception '(3) the panel offers an operator the test'; end if;
      perform set_config('request.jwt.claims', json_build_object('sub', v_pa, 'role', 'authenticated')::text, true);
    end if;
  end loop;
  if cardinality(v_cc) < 2 then raise exception 'test setup: tested in % only', v_cc; end if;
  if v_found = 0 then raise exception '(1) no earlier test shows a value'; end if;
  -- (3) no stored course page: nothing is sent
  select m.provider_id, m.version into v_none, v_ver from pipeline.uni_adapter_mapping_versions m join catalogue.providers p on p.id = m.provider_id and p.lifecycle_status = 'active' where m.state <> 'retired' and m.mapping ? 'patterns' order by m.created_at desc limit 1;
  update pipeline.coverage_course_pages set evidence_id = null where provider_id = v_none;
  r := public.admin_university_ondemand_v1('test', jsonb_build_object('provider_id', v_none, 'version', v_ver));
  if r->>'why' is distinct from 'NO_STORED_COURSE_PAGE' or jsonb_array_length(r->'jobs') <> 0 then raise exception '(3) a university without a stored page is tested: %', r; end if;
  raise exception 'CF-DBTEST-PASSED s2399: countries %, tests %, values in earlier tests %, slowest panel % ms', v_cc, v_out, v_found, v_ms;
end $t$;
