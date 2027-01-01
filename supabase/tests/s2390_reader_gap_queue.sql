-- CF-247 s2390 ReaderGap-Queue on the live tables, rolled back.
--   (1) every public institution times every field stands once; a second count, written here, finds the same institutions; (2) fees and starts: tied here means exactly what security.mdg_cycle_module_plan_v1 says;
--   (3) no line works without a reading of THIS field by the confirmed reader since its confirmation: after a new confirmation nothing works, and where only the fee setting is then tested and read, only the fee works; (4) waiting courses against a second count; (5) the three findings of a person, and that a reader that
--   works wins over them; a claim and its age colour the line; a new institution appears by itself; (6) the answer: totals, order, filters, permissions.
-- Ends with CF-DBTEST-PASSED. All rolled back.
set local statement_timeout = '98s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare t0 timestamptz := clock_timestamp(); v_ms int; n int; m int; r jsonb; q jsonb; v_build text := security.reader_build_intended_v1()->>'build'; c record; v_y int := security.d74_reporting_year_v1(); v_new uuid; v_sum text; v_id uuid; v_f text; v_v int; v_job uuid;
begin
  create temp table g on commit drop as select * from security.reader_gap_cells_v1();
  v_ms := (extract(epoch from clock_timestamp() - t0) * 1000)::int;
  -- (1)
  select count(*), count(distinct (provider_id, field)) into n, m from g;
  if n <> m or n <> (select count(distinct provider_id) * 11 from g) then raise exception '(1) % lines, % different', n, m; end if;
  select count(*) into m from catalogue.providers p left join ref.provider_types t on t.id = p.provider_type_id where p.lifecycle_status = 'active' and exists (select 1 from catalogue.courses x where x.provider_id = p.id and x.lifecycle_status = 'active')
     and (t.code in ('university', 'university_college', 'wananga') or t.code = 'tafe_polytechnic' or t.code is null and (select count(*) from catalogue.providers z where z.country_id = p.country_id and z.lifecycle_status = 'active' and z.provider_type_id is not null) = 0);
  if m <> n / 11 then raise exception '(1) % institutions, a second count finds %', n / 11, m; end if;
  if exists (select 1 from g where state not in ('works', 'not_tied', 'waits_for_review', 'draft', 'no_setting', 'no_page', 'engine_gap', 'not_published', 'blocked') or queue is null or state <> 'works' and (cause is null or next_step is null)) then raise exception '(1) a line without a state, a queue, a cause or a next step'; end if;
  -- (2)
  select count(*) into n from g cross join lateral security.mdg_cycle_module_plan_v1(g.provider_id, v_build) p
   where g.field in ('fee', 'start') and g.switched_on like 'v%' and (g.cause is distinct from 'switched on, no passed test on the confirmed reader') is distinct from (p->'skipped'->>(case g.field when 'fee' then 'fees' else 'intakes' end) is null);
  if n <> 0 then raise exception '(2) % settings are judged otherwise than by the run''s own plan', n; end if;
  -- (4)
  select count(*) into n from g where field = 'english' and waiting <> (select count(*) from catalogue.courses x where x.provider_id = g.provider_id and x.lifecycle_status = 'active' and x.open_to_international is distinct from false
     and x.id not in (select e.course_id from catalogue.course_english_requirements e where e.status = 'active' and e.course_id is not null));
  if n <> 0 then raise exception '(4) English: % counts differ', n; end if;
  select count(*) into n from g where field = 'fee' and waiting <> (select count(*) from catalogue.courses x left join (select distinct f.course_id from catalogue.course_fees f where f.status = 'active' and f.fee_year = v_y) f on f.course_id = x.id
     where x.provider_id = g.provider_id and x.lifecycle_status = 'active' and x.open_to_international is distinct from false and f.course_id is null);
  if n <> 0 then raise exception '(4) fees: % counts differ', n; end if;
  -- (5)
  select provider_id, field into v_id, v_f from g where state = 'no_setting' and owner is null order by waiting desc limit 1;
  if v_id is null then raise exception 'test setup: no line without a setting'; end if;
  if not (select red from g where provider_id = v_id and field = v_f) then raise exception '(5) a line without an owner is not red'; end if;
  insert into pipeline.gap_register (gap_kind, scope_kind, scope_key, provider_id, module, evidence, opened_by, source_key, state, opened_at, last_seen)
  select 'reader_cell', 'university', x.provider_id::text, x.provider_id, x.field, jsonb_build_object('answer', x.a, 'cause', 'test cause'), 's2390', 's2390', 'approved', now(), now()
    from (select v_id provider_id, v_f field, 'blocked' a union all select * from (select g.provider_id, g.field, 'not_published' from g where g.state = 'works' and g.field = 'fee' limit 1) w) x;
  perform security.university_claim_open_v1((select provider_id from g where state = 'no_setting' and field = 'english' and owner is null and provider_id <> v_id order by waiting desc limit 1), 's2390-test', 'english');
  update catalogue.providers p set provider_type_id = (select t.id from ref.provider_types t where t.code = 'university')  -- an institution becomes one of those counted
   where p.id = (select z.id from catalogue.providers z where z.lifecycle_status = 'active' and z.id not in (select g.provider_id from g) and exists (select 1 from catalogue.courses x where x.provider_id = z.id and x.lifecycle_status = 'active')
                   and not exists (select 1 from pipeline.coverage_course_pages y where y.provider_id = z.id and y.evidence_id is not null) and not exists (select 1 from pipeline.uni_adapter_mapping_versions v where v.provider_id = z.id)
                   and not exists (select 1 from pipeline.reader_rules v where v.provider_id = z.id) and not exists (select 1 from pipeline.reader_rule_drafts v where v.provider_id = z.id) order by z.id limit 1) returning p.id into v_new;
  if v_new is null then raise exception 'test setup: no institution to add'; end if;
  create temp table g2 on commit drop as select * from security.reader_gap_cells_v1();
  if (select (state, queue, cause, red)::text from g2 where provider_id = v_id and field = v_f) <> '(blocked,closed,"test cause",f)' then raise exception '(5) a blocked line reads %', (select (state, queue, cause, red)::text from g2 where provider_id = v_id and field = v_f); end if;
  if exists (select 1 from g join g2 using (provider_id, field) where g.state = 'works' and g2.state <> 'works') then raise exception '(5) a finding wins over a reader that works'; end if;
  if (select count(*) from g2 where owner = 's2390-test' and field = 'english' and not red) <> 1 then raise exception '(5) a fresh claim does not clear the red'; end if;
  if (select count(*) from g2 where provider_id = v_new and state = 'no_page') <> 11 then raise exception '(5) a new institution: %', (select string_agg(field || ' ' || state, ', ') from g2 where provider_id = v_new); end if;
  -- (3) the confirmation made again a moment from now: nothing was tested or read since
  select count(*) into n from g where state = 'works';
  update pipeline.reader_build_confirmations k set confirmed_at = now() + interval '1 minute' where k.build = v_build and k.superseded_at is null;
  select count(*) filter (where state = 'works'), count(*) filter (where state = 'not_tied') into m, v_ms from security.reader_gap_cells_v1();
  if m <> 0 or v_ms = 0 then raise exception '(3) after a new confirmation % lines still work', m; end if;
  -- an institution whose three settings are three different ones: only the fee's is tested and used by a job after the new confirmation
  select s.provider_id, s.active_version into v_id, v_v from pipeline.mapping_module_state s join g on g.provider_id = s.provider_id and g.field = 'fee'
   where s.module = 'fees' and not exists (select 1 from pipeline.mapping_module_state o where o.provider_id = s.provider_id and o.module in ('intakes', 'english') and o.active_version is not null
           and security.mapping_module_digest_v1(s.provider_id, s.active_version, o.module) = security.mapping_module_digest_v1(s.provider_id, o.active_version, o.module))
     and exists (select 1 from pipeline.mapping_module_state o where o.provider_id = s.provider_id and o.module = 'intakes' and o.active_version is not null) limit 1;
  if v_id is null then raise exception 'test setup: no institution with a fee setting of its own'; end if;
  insert into pipeline.reader_jobs select (jsonb_populate_record(j, jsonb_build_object('id', gen_random_uuid(), 'reader_build', v_build, 'state', 'done', 'route', 'fields_v1', 'finished_at', now() + interval '2 minutes'))).*
    from pipeline.reader_jobs j where j.route = 'fields_v1' and j.state = 'done' order by j.created_at desc limit 1 returning id into v_job;
  insert into pipeline.mapping_module_qualifications (provider_id, version, module, baseline, reader_build, settings_sha256, result, saved_at, saved_by, job_id)
  select q.provider_id, v_v, k.m, q.baseline, v_build, q.settings_sha256, '{"passed": true}', now() + interval '2 minutes', 's2390', v_job from pipeline.mapping_module_qualifications q cross join (values ('fees')) k(m) where q.provider_id = v_id order by q.id desc limit 1;
  insert into pipeline.mapping_module_qualifications (provider_id, version, module, baseline, reader_build, settings_sha256, result, saved_at, saved_by, job_id)  -- the start dates are tested too, but nothing reads them
  select q.provider_id, (select o.active_version from pipeline.mapping_module_state o where o.provider_id = v_id and o.module = 'intakes'), 'intakes', q.baseline, v_build, q.settings_sha256, '{"passed": true}', now() + interval '2 minutes', 's2390', v_job
    from pipeline.mapping_module_qualifications q where q.provider_id = v_id order by q.id desc limit 1;
  insert into pipeline.reader_job_manifests select (jsonb_populate_record(f, jsonb_build_object('job_id', v_job, 'requested_fields', null, 'mappings', jsonb_build_array(jsonb_build_object('provider_id', v_id, 'mapping_version', v_v))))).*
    from pipeline.reader_job_manifests f where f.route = 'fields_v1' order by f.created_at desc limit 1;
  select string_agg(field, ',' order by sort) into v_sum from security.reader_gap_cells_v1() where state = 'works';
  if v_sum is distinct from 'fee' then raise exception '(3) only the fee was read at one institution, but these work: %', coalesce(v_sum, 'none'); end if;
  if (select cause from security.reader_gap_cells_v1() where provider_id = v_id and field = 'start') not like '%this field not read%' then raise exception '(3) a tested but unread field has another cause'; end if;
  -- the same job, asked for another field only, proves nothing for the fee
  update pipeline.reader_job_manifests f set requested_fields = jsonb_build_array(jsonb_build_object('provider_id', v_id, 'fields', '["intakes"]'::jsonb)) where f.job_id = v_job;
  select string_agg(field, ',' order by sort) into v_sum from security.reader_gap_cells_v1() where state = 'works';
  if v_sum like '%fee%' then raise exception '(3) a job that was not asked for the fee proves the fee'; end if;
  -- (6)
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  t0 := clock_timestamp(); r := public.svc_reader_gap_queue_v1('{"limit": 50}'); v_ms := (extract(epoch from clock_timestamp() - t0) * 1000)::int;
  if jsonb_array_length(r->'rows') <> 50 or (r->>'cells')::int <> (r->>'works')::int + (r->>'open')::int + (select count(*) from jsonb_array_elements(r->'by_country') x, lateral (select (x->>'closed')::int k) y, generate_series(1, y.k)) then raise exception '(6) the totals do not add up: %', r - 'rows'; end if;
  if exists (select 1 from (select (x->>'red')::boolean a, (x->>'waiting')::int w, lag((x->>'red')::boolean) over (order by o) pa, lag((x->>'waiting')::int) over (order by o) pw from jsonb_array_elements(r->'rows') with ordinality z(x, o)) k where k.a and not k.pa or k.a = k.pa and k.w > k.pw) then raise exception '(6) the order is wrong'; end if;
  q := public.svc_reader_gap_queue_v1(jsonb_build_object('provider_id', v_id, 'all', true));
  if jsonb_array_length(q->'rows') <> 11 or (q->>'institutions')::int <> 1 then raise exception '(6) one institution: %', q - 'rows'; end if;
  begin perform public.svc_reader_gap_queue_v1('{"provider_id": "x"}'); raise exception '(6) a wrong id was accepted'; exception when sqlstate '22023' then null; end;
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  begin perform public.admin_reader_gap_queue_v1('{}'); raise exception '(6) read without a sign-in'; exception when insufficient_privilege then null; end;
  for c in select unnest(array['anon', 'authenticated']) k loop
    if has_function_privilege(c.k, 'public.svc_reader_gap_queue_v1(jsonb)', 'execute') or has_function_privilege(c.k, 'security.reader_gap_queue_v1(jsonb)', 'execute') then raise exception '(6) % may call the service''s read', c.k; end if; end loop;
  if has_function_privilege('anon', 'public.admin_reader_gap_queue_v1(jsonb)', 'execute') then raise exception '(6) anon may call the Admin''s read'; end if;
  raise exception 'CF-DBTEST-PASSED s2390: % lines, % work; % ms an answer', (select count(*) from g), n, v_ms;
end $t$;
