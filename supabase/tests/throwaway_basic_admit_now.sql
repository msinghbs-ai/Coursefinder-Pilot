-- CF-247 Throwaway-BasicAdmitNow, rolled back (COORD-S1 UI-11 to UI-15). Two runs through the real queue and the admit-now target:
--   A. a whole university (of 20 to 250 active courses, the one most often held for a different fee this year), all three fields, through the Admit now button's
--      function as a signed Pipeline Operator (rank 4); the chunk size is set inside the test so each field takes at least three chunks;
--   B. two courses of two other universities, named by their course codes, through the on-demand API action admit_now with a fixture lane (the lane
--      is recorded), then read with the API's status action.
-- Checks:
--   (1) refusals: a rank 3 caller, both scopes in one request, an unknown field;
--   (2) the call returns a request id at once and the request is running; the target finishes it in chunks; the state is done (never done when all
--       writes failed);
--   (3) the UI-14 shape for every university and field (filled, replaced, held, unchanged); for links and fees every course is counted once;
--   (4) links: each written course's link is its bound page; every replacement keeps the old link in its receipt; no locked course was written;
--   (5) fees: every replacement keeps the old value in its receipt and the course has a live fee for the year;
--   (6) B: one unit per university with only the chosen course, the lane recorded, and the API status answers in the Admit now shape.
-- Ends with CF-DBTEST-PASSED and the per-field counts of both runs. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit, so a slow run reports its own error
do $t$
declare v_pid uuid; v_year int := security.d74_reporting_year_v1(); v_op uuid; v_cur uuid; v jsonb; s jsonb; f text; x jsonb; u jsonb; v_t0 timestamptz := clock_timestamp();
        v_ev bigint; v_n int; v_req uuid; v_courses int; v_c1 record; v_c2 record; v_reqb uuid; v_ticks int := 0; v_sum int; sb jsonb; v_ta numeric;
begin
  -- the university: the one whose container fees were most often held for a different live value this year (so the overwrite rule is exercised),
  -- among universities small enough for one test request (the Management API answers within 100 seconds); the queue is the same for any size
  select r.provider_id into v_pid from pipeline.bulk_admission_receipts r join catalogue.providers p on p.id = r.provider_id and p.lifecycle_status = 'active'
   where r.field = 'fees' and r.reporting_year = v_year and r.reasons = array['BULK_DIFFERENT_VALUE']
     and (select count(*) from catalogue.courses k where k.provider_id = r.provider_id and k.lifecycle_status = 'active') between 20 and 250
   group by 1 order by count(*) desc, 1 limit 1;
  if v_pid is null then raise exception 'fixture: no university with current fee candidates'; end if;
  select count(*) into v_courses from catalogue.courses c where c.provider_id = v_pid and c.lifecycle_status = 'active';
  select coalesce(max(id), 0) into v_ev from pipeline.admin_control_events;
  select ur.user_id into v_cur from security.user_roles ur join security.roles r on r.code = ur.role_code
   where r.status = 'active' and coalesce(r.access_rank, r.rank) = 3 and (ur.expires_at is null or ur.expires_at > now()) limit 1;
  select ur.user_id into v_op from security.user_roles ur join security.roles r on r.code = ur.role_code
   where r.status = 'active' and coalesce(r.access_rank, r.rank) = 4 and (ur.expires_at is null or ur.expires_at > now()) order by ur.user_id limit 1;
  if v_op is null then raise exception 'fixture: no Pipeline Operator (rank 4)'; end if;
  -- the test's chunk size: at least three chunks a field for this university (rolled back with the rest)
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
  while (select q.state from pipeline.admit_now_requests q where q.id = v_req) = 'running' and v_ticks < 60 loop
    perform security.admit_now_tick_v1(); v_ticks := v_ticks + 1;
  end loop;
  v_ta := round((extract(epoch from clock_timestamp() - v_t0) - v_ta)::numeric, 1);
  s := public.admit_now_status_v1(v_req);
  if s->>'state' <> 'done' then raise exception '(2) A ended % after % ticks: %', s->>'state', v_ticks, left(s::text, 600); end if;
  u := s->'universities'->0;
  if jsonb_array_length(s->'universities') <> 1 or (u->>'courses')::int <> v_courses then raise exception '(2) A universities %', left(s::text, 400); end if;
  if (select u2.chunks from pipeline.admit_now_units u2 join pipeline.admit_now_request_units ru on ru.unit_id = u2.id where ru.request_id = v_req) < 9 then
    raise exception '(2) A was not chunked (% chunks)', (select u2.chunks from pipeline.admit_now_units u2 join pipeline.admit_now_request_units ru on ru.unit_id = u2.id where ru.request_id = v_req);
  end if;
  -- (3) the shape, and each course counted once for links and fees
  foreach f in array array['links', 'fees', 'intakes'] loop
    if not (u->f ?& array['filled', 'replaced', 'held', 'unchanged']) then raise exception '(3) % shape %', f, u->f; end if;
  end loop;
  foreach f in array array['links', 'fees'] loop
    v_sum := (u->f->>'filled')::int + (u->f->>'replaced')::int + (u->f->>'unchanged')::int + (u->f->>'failed')::int
             + coalesce((select sum(h.value::int) from jsonb_each_text(u->f->'held') h), 0);
    if v_sum <> v_courses then raise exception '(3) % counts % courses of %: %', f, v_sum, v_courses, u->f; end if;
  end loop;
  -- (4) links
  for x in select e.detail from pipeline.admin_control_events e where e.id > v_ev and e.action in ('admit_now_official_link_fill', 'admit_now_official_link_replace') loop
    if not exists (select 1 from catalogue.courses c join pipeline.coverage_course_pages p on p.course_id = c.id
                    where c.id = (x->>'course_id')::uuid and c.course_url = btrim(coalesce(nullif(p.candidates->>'final_url', ''), p.url))) then
      raise exception '(4) the link is not the bound page %', x->>'course_id'; end if;
    if x->>'write' = 'replace' and (x->'before'->>'course_url') is null then raise exception '(4) a replacement without its old link %', x->>'course_id'; end if;
    if exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = (x->>'course_id')::uuid and m.field in ('course_url', 'official_url', 'all')) then
      raise exception '(4) a locked course was written %', x->>'course_id'; end if;
  end loop;
  select count(*) into v_n from pipeline.admin_control_events e where e.id > v_ev and e.action like 'admit_now_official_link_%';
  if v_n <> (u->'links'->>'filled')::int + (u->'links'->>'replaced')::int then raise exception '(4) % link receipts for % written', v_n, u->'links'; end if;
  -- (5) fees
  for x in select e.detail from pipeline.admin_control_events e where e.id > v_ev and e.action = 'admit_now_fee_replace' loop
    if x->'before' is null or jsonb_typeof(x->'before') <> 'array' or jsonb_array_length(x->'before') = 0 then raise exception '(5) a fee replacement without its old value %', x; end if;
    if not exists (select 1 from catalogue.course_fees cf where cf.course_id = (x->>'course_id')::uuid and cf.status = 'active' and cf.audience = 'international' and cf.fee_year = v_year) then
      raise exception '(5) no live fee after the replacement %', x->>'course_id'; end if;
  end loop;
  select count(*) into v_n from pipeline.admin_control_events e where e.id > v_ev and e.action = 'admit_now_fee_replace';
  if v_n <> (u->'fees'->>'replaced')::int then raise exception '(5) % fee replacement receipts for % replaced', v_n, u->'fees'->>'replaced'; end if;

  -- (6) B: two courses of two other universities by their course codes, through the on-demand API with a fixture lane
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
  v := security.ondemand_api_v1('ondemand-v1-fixture_lane', 'admit_now', jsonb_build_object('courses', jsonb_build_array(v_c1.identifier, v_c2.identifier)));
  v_reqb := (v->>'request')::uuid;
  if v_reqb is null or v->>'lane' <> 'fixture_lane' or (v->>'universities')::int <> 2 then raise exception '(6) B call %', v; end if;
  perform set_config('request.jwt.claims', '', true); perform set_config('request.jwt.claim.sub', '', true); perform set_config('request.jwt.claim.role', '', true);
  v_ticks := 0;
  while (select q.state from pipeline.admit_now_requests q where q.id = v_reqb) = 'running' and v_ticks < 20 loop
    perform security.admit_now_tick_v1(); v_ticks := v_ticks + 1;
  end loop;
  sb := security.ondemand_api_v1('ondemand-v1-fixture_lane', 'status', jsonb_build_object('request', v_reqb));
  if sb->>'kind' <> 'admit_now' or sb->>'state' <> 'done' or not (sb->>'settled')::boolean or sb->>'lane' <> 'fixture_lane' then raise exception '(6) B status %', left(sb::text, 600); end if;
  if jsonb_array_length(sb->'universities') <> 2 or exists (select 1 from jsonb_array_elements(sb->'universities') y where (y->>'courses')::int <> 1 or (y->>'chosen_courses')::int <> 1) then
    raise exception '(6) B units %', left((sb->'universities')::text, 600); end if;
  if not exists (select 1 from pipeline.admit_now_requests q where q.id = v_reqb and q.lane = 'fixture_lane' and q.requested_by = v_op) then raise exception '(6) B lane not recorded'; end if;

  raise exception 'CF-DBTEST-PASSED Throwaway-BasicAdmitNow: A university % (% courses, % chunks, % s): %; B courses % and %: %', v_pid, v_courses,
    (select u2.chunks from pipeline.admit_now_units u2 join pipeline.admit_now_request_units ru on ru.unit_id = u2.id where ru.request_id = v_req), v_ta,
    (select jsonb_object_agg(k, u->k) from unnest(array['links', 'fees', 'intakes']) k),
    v_c1.identifier, v_c2.identifier,
    (select jsonb_agg(jsonb_build_object('name', y->>'name', 'links', y->'links', 'fees', y->'fees', 'intakes', y->'intakes')) from jsonb_array_elements(sb->'universities') y);
end $t$;
