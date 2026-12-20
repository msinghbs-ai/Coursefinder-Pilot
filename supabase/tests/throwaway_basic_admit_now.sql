-- CF-247 Throwaway-BasicAdmitNow, rolled back (COORD-S1 UI-11 to UI-16, release 69 §2 and §3). Two runs through the real queue and the admit-now target:
--   A. a whole university (of 20 to 250 active courses, the one most often held for a different fee this year: the university of S2-Build's first
--      proof), all three fields, through the Admit now button's function as a signed Pipeline Operator (rank 4); the chunk size is set inside the
--      test so links take at least three chunks.
--      The fresh read is queued for real: the target starts the university's stored-only on-demand run (read, admit, validate, publish) through
--      public.admin_ondemand_run_v1 as the request's actor, and the unit waits for it. The reader container works outside this transaction, so its
--      read cannot finish inside a rolled-back test: the test binds the university's latest completed controller cycle to that run as its read and
--      closes the request, then the target takes the run's per-field result. For the intake step, a proved row for the same intake with a different
--      date is planted on a real course of the university (as the fresh read's governed writer would write it); the step replaces the old date.
--   B. two courses of two other universities, named by their course codes, links only, through the on-demand API action admit_now with a fixture
--      lane (the lane is recorded), then read with the API's status action.
-- Checks:
--   (1) refusals: a rank 3 caller, both scopes in one request, an unknown field;
--   (2) the request id comes back at once and the request is running; the fresh read is an on-demand request of stored-only steps, by the actor;
--       the unit waits for it; then the request ends done (never done when all writes failed);
--   (3) the UI-14/UI-16 shape for every field (read, filled, replaced, held, unchanged); for links every course is counted once;
--   (4) links: each written course's link is its bound page; every replacement keeps the old link in its receipt; no locked course was written;
--   (5) intakes: every replacement receipt keeps the old dated rows, which are now inactive, and the new row is active; no locked course changed;
--   (6) B: one unit per university with only the chosen course, the lane recorded, and the API status answers in the Admit now shape.
-- Ends with CF-DBTEST-PASSED and the per-field counts of both runs. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit, so a slow run reports its own error
do $t$
declare v_pid uuid; v_year int := security.d74_reporting_year_v1(); v_op uuid; v_cur uuid; v jsonb; s jsonb; f text; x jsonb; u jsonb; v_t0 timestamptz := clock_timestamp();
        v_ev bigint; v_n int; v_req uuid; v_courses int; v_c1 record; v_c2 record; v_reqb uuid; v_ticks int := 0; v_sum int; sb jsonb; v_ta numeric;
        v_unit pipeline.admit_now_units; q pipeline.ondemand_requests; v_run uuid; v_cyc uuid; v_cyc_at timestamptz; v_old catalogue.course_intakes; v_new uuid; v_fence jsonb;
begin
  select r.provider_id into v_pid from pipeline.bulk_admission_receipts r join catalogue.providers p on p.id = r.provider_id and p.lifecycle_status = 'active'
   where r.field = 'fees' and r.reporting_year = v_year and r.reasons = array['BULK_DIFFERENT_VALUE']
     and (select count(*) from catalogue.courses k where k.provider_id = r.provider_id and k.lifecycle_status = 'active') between 20 and 250
   group by 1 order by count(*) desc, 1 limit 1;
  if v_pid is null then raise exception 'fixture: no university'; end if;
  select count(*) into v_courses from catalogue.courses c where c.provider_id = v_pid and c.lifecycle_status = 'active';
  select coalesce(max(id), 0) into v_ev from pipeline.admin_control_events;
  select ur.user_id into v_cur from security.user_roles ur join security.roles r on r.code = ur.role_code
   where r.status = 'active' and coalesce(r.access_rank, r.rank) = 3 and (ur.expires_at is null or ur.expires_at > now()) limit 1;
  select ur.user_id into v_op from security.user_roles ur join security.roles r on r.code = ur.role_code
   where r.status = 'active' and coalesce(r.access_rank, r.rank) = 4 and (ur.expires_at is null or ur.expires_at > now()) order by ur.user_id limit 1;
  if v_op is null then raise exception 'fixture: no Pipeline Operator (rank 4)'; end if;
  update pipeline.platform_toolset_settings set value = to_jsonb(greatest(10, ceil(v_courses / 3.0)::int))
   where toolset_key = 'pipeline' and key = 'admit_now.batch_courses';

  -- (1) refusals
  if v_cur is not null then
    perform set_config('request.jwt.claims', json_build_object('sub', v_cur, 'role', 'authenticated')::text, true);
    begin perform public.admin_basic_admit_now_v1(jsonb_build_object('universities', jsonb_build_array(v_pid))); raise exception '(1) a rank 3 caller was not refused';
    exception when insufficient_privilege then null; end;
  end if;
  perform set_config('request.jwt.claims', json_build_object('sub', v_op, 'role', 'authenticated')::text, true);
  begin perform public.admin_basic_admit_now_v1(jsonb_build_object('universities', jsonb_build_array(v_pid), 'courses', jsonb_build_array(v_pid)));
        raise exception '(1) both scopes were not refused';
  exception when invalid_parameter_value then null; end;
  begin perform public.admin_basic_admit_now_v1(jsonb_build_object('universities', jsonb_build_array(v_pid), 'fields', jsonb_build_array('english')));
        raise exception '(1) an unknown field was not refused';
  exception when invalid_parameter_value then null; end;

  -- (2) A: the button's call, then the target as the scheduler runs it (no signed user)
  v := public.admin_basic_admit_now_v1(jsonb_build_object('universities', jsonb_build_array(v_pid)));
  v_req := (v->>'request_id')::uuid;
  if v_req is null or v->>'state' <> 'running' or (public.admit_now_status_v1(v_req))->>'state' <> 'running' then raise exception '(2) not queued at once: %', v; end if;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true); perform set_config('request.jwt.claim.role', '', true);
  v_ta := extract(epoch from clock_timestamp() - v_t0);
  while v_ticks < 20 loop
    perform security.admit_now_tick_v1(); v_ticks := v_ticks + 1;
    select u2.* into v_unit from pipeline.admit_now_units u2 join pipeline.admit_now_request_units ru on ru.unit_id = u2.id where ru.request_id = v_req;
    exit when (v_unit.phase = 'read' and v_unit.detail ? 'read_request') or v_unit.state <> 'running';
  end loop;
  if v_unit.phase is distinct from 'read' or not (v_unit.detail ? 'read_request') or v_unit.next_check_at is null then
    raise exception '(2) the fresh read was not queued: % % % %', v_unit.state, v_unit.phase, v_unit.detail, v_unit.counts; end if;
  select * into q from pipeline.ondemand_requests r where r.id = (v_unit.detail->>'read_request')::uuid;
  if q.id is null or q.requested_by is distinct from v_op or not (q.steps @> array['read', 'admit']) or q.steps && array['fetch', 'plan', 'uniscout', 'website_discover'] then
    raise exception '(2) the fresh read is not a stored-only on-demand request of the actor: %', to_jsonb(q) - 'preview' - 'result'; end if;
  -- s2083: the request's universities are started by the workflow dispatcher, one per subtransaction; here, its per-university start directly
  perform security.ondemand_start_one_v1(q.id, s.provider_id) from pipeline.ondemand_request_starts s where s.request_id = q.id and s.state = 'pending';
  select * into q from pipeline.ondemand_requests r where r.id = q.id;
  select r.id into v_run from pipeline.university_runs r where r.provider_id = v_pid and r.id = any (coalesce(q.run_ids, '{}') || coalesce(q.joined_run_ids, '{}')) limit 1;
  if v_run is null then raise exception '(2) no run for the university: %', to_jsonb(q) - 'preview' - 'result'; end if;
  -- the container reads outside this transaction: bind the university's latest completed controller cycle to the run as its read, and close the request
  select y.id, y.started_at into v_cyc, v_cyc_at from pipeline.mdg_cycles y where v_pid = any (y.provider_ids) and y.state = 'ended' order by y.started_at desc limit 1;
  if v_cyc is null then raise exception 'fixture: no completed controller cycle for the university'; end if;
  update pipeline.university_runs r set stage_state = coalesce(r.stage_state, '{}'::jsonb) || jsonb_build_object('cycle', v_cyc), state = 'done' where r.id = v_run;
  update pipeline.ondemand_requests r set state = 'closed', closed_at = now() where r.id = q.id;
  update pipeline.admit_now_units set next_check_at = null where id = v_unit.id;
  -- the read step: takes the run's per-field result and moves on to the intake step
  perform security.admit_now_chunk_v1(v_unit.id, 1);
  select * into v_unit from pipeline.admit_now_units where id = v_unit.id;
  if v_unit.phase is distinct from 'intakes' or not (v_unit.counts ? 'fees') then raise exception '(2) the read step did not finish: % %', v_unit.phase, v_unit.counts; end if;
  -- planted for the intake step (the replacement rule on a real course of this university): a proved row for the same intake with a different
  -- date, as the fresh read's writer would write it inside its governed fence; the intake step must set the old row inactive and keep it in the receipt
  select i.* into v_old from catalogue.course_intakes i join catalogue.courses c on c.id = i.course_id and c.provider_id = v_pid and c.lifecycle_status = 'active'
   where i.status = 'active' and i.start_date is not null and i.intake_label is not null
     and not exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = i.course_id)
     and (select count(*) from catalogue.course_intakes o where o.course_id = i.course_id and o.status = 'active' and lower(btrim(o.intake_label)) = lower(btrim(i.intake_label))
            and o.intake_year is not distinct from i.intake_year and o.campus_id is not distinct from i.campus_id) = 1
   order by i.course_id, i.id limit 1;
  if v_old.id is null then raise exception 'fixture: no dated intake row of the university to replace'; end if;
  v_fence := security.mdg_governed_begin_v1('admit-now-proof', array[v_old.course_id], array['intakes'], null);
  insert into catalogue.course_intakes (course_id, intake_year, intake_label, start_date, campus_id, status, source_id, evidence_id, confidence, source_intake_key)
  values (v_old.course_id, v_old.intake_year, v_old.intake_label, v_old.start_date + 7, v_old.campus_id, 'active', v_old.source_id, v_old.evidence_id, 0.9,
          'admit-now-proof:' || v_old.id)
  returning id into v_new;
  perform security.mdg_governed_end_v1(v_fence, 'admit_now_proof');
  if v_new is null then raise exception 'fixture: the planted intake row was not stored'; end if;
  update pipeline.admit_now_units set detail = detail || jsonb_build_object('intake_rows', jsonb_build_array(v_new)) where id = v_unit.id;
  v_ticks := 0;
  while (select q2.state from pipeline.admit_now_requests q2 where q2.id = v_req) = 'running' and v_ticks < 30 loop
    perform security.admit_now_tick_v1(); v_ticks := v_ticks + 1;
  end loop;
  v_ta := round((extract(epoch from clock_timestamp() - v_t0) - v_ta)::numeric, 1);
  s := public.admit_now_status_v1(v_req);
  if s->>'state' <> 'done' then raise exception '(2) A ended % after % ticks: %', s->>'state', v_ticks, left(s::text, 600); end if;
  u := s->'universities'->0;
  if jsonb_array_length(s->'universities') <> 1 or (u->>'courses')::int <> v_courses then raise exception '(2) A universities %', left(s::text, 400); end if;
  -- (3) the shape; links count every course once
  foreach f in array array['links', 'fees', 'intakes'] loop
    if not (u->f ?& array['read', 'filled', 'replaced', 'held', 'unchanged']) then raise exception '(3) % shape %', f, u->f; end if;
  end loop;
  v_sum := (u->'links'->>'filled')::int + (u->'links'->>'replaced')::int + (u->'links'->>'unchanged')::int + (u->'links'->>'failed')::int
           + coalesce((select sum(h.value::int) from jsonb_each_text(u->'links'->'held') h), 0);
  if v_sum <> v_courses then raise exception '(3) links count % courses of %: %', v_sum, v_courses, u->'links'; end if;
  -- (4) links
  for x in select e.detail from pipeline.admin_control_events e where e.id > v_ev and e.action in ('admit_now_official_link_fill', 'admit_now_official_link_replace') loop
    if not exists (select 1 from catalogue.courses c join pipeline.coverage_course_pages p on p.course_id = c.id
                    where c.id = (x->>'course_id')::uuid and c.course_url = btrim(coalesce(nullif(p.candidates->>'final_url', ''), p.url))) then
      raise exception '(4) the link is not the bound page %', x->>'course_id'; end if;
    if x->>'write' = 'replace' and (x->'before'->>'course_url') is null then raise exception '(4) a replacement without its old link %', x->>'course_id'; end if;
    if exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = (x->>'course_id')::uuid and m.field in ('course_url', 'official_url', 'all')) then
      raise exception '(4) a locked course was written %', x->>'course_id'; end if;
  end loop;
  -- (5) intakes
  for x in select e.detail from pipeline.admin_control_events e where e.id > v_ev and e.action in ('admit_now_intake_replace', 'admit_now_intake_fill') loop
    if not exists (select 1 from catalogue.course_intakes i where i.id = (x->>'row_id')::uuid and i.status = 'active') then raise exception '(5) the new intake row is not active %', x; end if;
    if x->>'write' = 'replace' and (jsonb_array_length(x->'before') = 0
         or exists (select 1 from jsonb_array_elements(x->'before') b join catalogue.course_intakes i on i.id = (b->>'intake_id')::uuid where i.status = 'active')) then
      raise exception '(5) a replacement without its old rows set inactive %', x; end if;
    if exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = (x->>'course_id')::uuid and m.field in ('intakes', 'all')) then
      raise exception '(5) a locked course was written %', x->>'course_id'; end if;
  end loop;
  select count(*) into v_n from pipeline.admin_control_events e where e.id > v_ev and e.action = 'admit_now_intake_replace';
  if v_n <> (u->'intakes'->>'replaced')::int then raise exception '(5) % intake replacement receipts for % replaced', v_n, u->'intakes'->>'replaced'; end if;
  if (select i.status from catalogue.course_intakes i where i.id = v_old.id) <> 'inactive'
     or not exists (select 1 from pipeline.admin_control_events e where e.id > v_ev and e.action = 'admit_now_intake_replace' and e.target = v_new::text
                      and e.detail->'before'->0->>'intake_id' = v_old.id::text and (e.detail->'before'->0->>'start_date')::date = v_old.start_date) then
    raise exception '(5) the planted replacement was not made with its old date in the receipt'; end if;

  -- (6) B: two courses of two other universities by their course codes, links only, through the on-demand API with a fixture lane
  create temporary table admit_now_unique_codes on commit drop as
    select upper(btrim(i.identifier)) u from catalogue.course_identifiers i
      join ref.identifier_schemes sc on sc.scheme = i.scheme and sc.entity_type = 'course' and sc.official group by 1 having count(*) = 1;
  select c.id, c.provider_id, i.identifier into v_c1 from catalogue.courses c
    join catalogue.course_identifiers i on i.course_id = c.id join ref.identifier_schemes sc on sc.scheme = i.scheme and sc.entity_type = 'course' and sc.official
    join pipeline.coverage_course_pages p on p.course_id = c.id and p.status = 'bound' and p.identity_basis in ('cricos_code', 'exact_title') and p.evidence_id is not null
   where c.lifecycle_status = 'active' and c.provider_id <> v_pid and c.course_url is null
     and upper(btrim(i.identifier)) in (select x.u from pg_temp.admit_now_unique_codes x)
   order by c.id limit 1;
  select c.id, c.provider_id, i.identifier into v_c2 from catalogue.courses c
    join catalogue.course_identifiers i on i.course_id = c.id join ref.identifier_schemes sc on sc.scheme = i.scheme and sc.entity_type = 'course' and sc.official
    join pipeline.coverage_course_pages p on p.course_id = c.id and p.status = 'bound' and p.identity_basis in ('cricos_code', 'exact_title') and p.evidence_id is not null
   where c.lifecycle_status = 'active' and c.provider_id not in (v_pid, coalesce(v_c1.provider_id, v_pid)) and c.course_url is not null
     and security.course_link_norm_v1(c.course_url) <> security.course_link_norm_v1(btrim(coalesce(nullif(p.candidates->>'final_url', ''), p.url)))
     and upper(btrim(i.identifier)) in (select x.u from pg_temp.admit_now_unique_codes x)
   order by c.id limit 1;
  if v_c1.id is null or v_c2.id is null then raise exception 'fixture: two courses of two other universities with unique course codes and bound pages'; end if;
  insert into pipeline.ondemand_api_actors (key_name, lane, actor_user_id, vault_secret_name) values ('ondemand-v1-fixture_lane', 'fixture_lane', v_op, 'fixture_not_a_secret');
  v := security.ondemand_api_v1('ondemand-v1-fixture_lane', 'admit_now', jsonb_build_object('courses', jsonb_build_array(v_c1.identifier, v_c2.identifier), 'fields', jsonb_build_array('links')));
  v_reqb := (v->>'request')::uuid;
  if v_reqb is null or v->>'lane' <> 'fixture_lane' or (v->>'universities')::int <> 2 then raise exception '(6) B call %', v; end if;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true); perform set_config('request.jwt.claim.role', '', true);
  v_ticks := 0;
  while (select q2.state from pipeline.admit_now_requests q2 where q2.id = v_reqb) = 'running' and v_ticks < 20 loop
    perform security.admit_now_tick_v1(); v_ticks := v_ticks + 1;
  end loop;
  sb := security.ondemand_api_v1('ondemand-v1-fixture_lane', 'status', jsonb_build_object('request', v_reqb));
  if sb->>'kind' <> 'admit_now' or sb->>'state' <> 'done' or not (sb->>'settled')::boolean or sb->>'lane' <> 'fixture_lane' then raise exception '(6) B status %', left(sb::text, 600); end if;
  if jsonb_array_length(sb->'universities') <> 2 or exists (select 1 from jsonb_array_elements(sb->'universities') y where (y->>'courses')::int <> 1 or (y->>'chosen_courses')::int <> 1) then
    raise exception '(6) B units %', left((sb->'universities')::text, 600); end if;
  if not exists (select 1 from pipeline.admit_now_requests q2 where q2.id = v_reqb and q2.lane = 'fixture_lane' and q2.requested_by = v_op) then raise exception '(6) B lane not recorded'; end if;

  raise exception 'CF-DBTEST-PASSED Throwaway-BasicAdmitNow: A % (% courses, cycle bound as the read %, % s): links % fees % intakes %; B % and %: %',
    left(v_pid::text, 8), v_courses, v_cyc_at::date, v_ta, u->'links', u->'fees', u->'intakes', v_c1.identifier, v_c2.identifier,
    (select jsonb_agg(y->'links') from jsonb_array_elements(sb->'universities') y);
end $t$;
