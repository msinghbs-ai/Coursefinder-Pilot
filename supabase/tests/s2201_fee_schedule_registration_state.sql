-- CF-247 s2201 FeeSchedule-RegistrationState (COORD-S1 release 254 §1), rolled back. No university, address, code or amount is written here: the
-- registrations used are live held ones, taken by query; the dry runs name the newest stored copy of the address; every change is rolled back.
--   (1) refused: a blank reason, state held, an unknown state, held -> active with no dry run;
--   (2) a dry run of other codes, of another file, or made before the registration last changed, does not count; one of the present codes and the
--       newest stored copy does: held -> active;
--   (3) active -> held refused; active -> retired; retired -> anything refused (retired is final);
--   (4) held -> retired directly on a second registration;
--   (5) retiring leaves every live fee row of the provider unchanged and deletes no registration;
--   (6) before retiring, registering a subset of the codes again is refused (CODES_ALREADY_REGISTERED); after, it is accepted, held;
--   (7) the dry-run record refuses a retired registration and a missing sha-256; each change is logged with its reverse.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare r1 pipeline.fee_schedule_registrations; r2 pipeline.fee_schedule_registrations; v_prov uuid; v_sha text; v_other text := repeat('ab', 32);
        v_res jsonb; v_err text; v_fees_before text; v_fees_after text; v_regs_before int; v_n int; v_sub text[];
  function_refuses text;
begin
  -- two held registrations; the first lists at least two codes
  select * into r1 from pipeline.fee_schedule_registrations where state = 'held' and cardinality(codes) >= 2 order by schedule_key limit 1;
  select * into r2 from pipeline.fee_schedule_registrations where state = 'held' and schedule_key <> r1.schedule_key order by schedule_key limit 1;
  if r1.schedule_key is null or r2.schedule_key is null then raise exception 's2201: two held registrations are needed to test with'; end if;
  -- s2202 (release 257 §2): the state route compares the newest stored copy in the registered format, so the test stores one (an invented sha-256,
  -- through the capture path, rolled back) as the newest copy; for an HTML list the newest copy that is not a PDF is used
  if r1.format = 'html' then
    select e.content_hash into v_sha from pipeline.evidence_artifacts e where e.source_url = r1.url and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
       and coalesce(e.mime_type, '') <> 'application/pdf'
     order by coalesce(e.captured_at, e.created_at) desc, e.created_at desc limit 1;
  else
    v_sha := repeat('5d', 32);
    v_res := public.svc_fee_schedule_capture_v1(r1.provider_cricos, r1.fee_year,
               'layer2/AU/fee-schedules/' || upper(r1.provider_cricos) || '/' || r1.fee_year::text || '/' || v_sha || '.pdf', r1.url, v_sha, r1.schedule_key, 1, 'application/pdf');
    update pipeline.evidence_artifacts set captured_at = now() + interval '1 second' where id = (v_res->>'evidence_id')::uuid;
  end if;
  if v_sha is null then raise exception 's2201: the registration to test with has no stored copy'; end if;
  select distinct r.provider_id into v_prov from catalogue.provider_registrations r
   where lower(r.registration_scheme) = 'cricos' and upper(btrim(r.registration_code)) = r1.provider_cricos limit 1;
  select md5(coalesce(string_agg(f.id::text || f.status || f.amount::text, ',' order by f.id), '')) into v_fees_before from catalogue.course_fees f
    join catalogue.courses c on c.id = f.course_id where c.provider_id = v_prov;
  select count(*) into v_regs_before from pipeline.fee_schedule_registrations;

  -- (1)
  foreach function_refuses in array array['blank reason', 'state held', 'unknown state', 'no dry run'] loop
    v_err := null;
    begin
      perform security.fee_schedule_registration_state_set_v1(r1.schedule_key,
        case function_refuses when 'state held' then 'held' when 'unknown state' then 'paused' else 'active' end,
        case function_refuses when 'blank reason' then '  ' else 's2201 rolled-back test' end);
    exception when others then v_err := sqlerrm; end;
    if v_err is null or v_err not like 'INVALID_INPUT%' then raise exception 's2201 (1) %: not refused (%)', function_refuses, v_err; end if;
  end loop;

  -- (2) other codes, then a dry run older than the registration's last change, then the present codes
  v_sub := r1.codes[1:1];
  v_res := security.fee_schedule_dry_run_record_v1(r1.schedule_key, v_sub, null, v_sha, '{"parsed_rows": 1}');
  if (v_res->>'codes_match')::boolean then raise exception 's2201 (2): a subset matched the registration'; end if;
  begin perform security.fee_schedule_registration_state_set_v1(r1.schedule_key, 'active', 's2201 rolled-back test'); v_err := null;
  exception when others then v_err := sqlerrm; end;
  if v_err is null then raise exception 's2201 (2): a dry run of other codes switched the list on'; end if;
  -- another file, the present codes
  perform security.fee_schedule_dry_run_record_v1(r1.schedule_key, r1.codes, null, v_other, '{"parsed_rows": 2}');
  begin perform security.fee_schedule_registration_state_set_v1(r1.schedule_key, 'active', 's2201 rolled-back test'); v_err := null;
  exception when others then v_err := sqlerrm; end;
  if v_err is null then raise exception 's2201 (2): a dry run of another file switched the list on'; end if;
  perform security.fee_schedule_dry_run_record_v1(r1.schedule_key, r1.codes, null, v_sha, '{"parsed_rows": 2}');
  update pipeline.fee_schedule_registrations set updated_at = now() + interval '1 second' where schedule_key = r1.schedule_key;  -- a later change
  begin perform security.fee_schedule_registration_state_set_v1(r1.schedule_key, 'active', 's2201 rolled-back test'); v_err := null;
  exception when others then v_err := sqlerrm; end;
  if v_err is null then raise exception 's2201 (2): a dry run older than the last change switched the list on'; end if;
  update pipeline.fee_schedule_registrations set updated_at = now() - interval '1 second' where schedule_key = r1.schedule_key;
  v_res := security.fee_schedule_dry_run_record_v1(r1.schedule_key, array(select lower(x) from unnest(r1.codes) x order by x desc), null, v_sha, '{"parsed_rows": 2}');
  if not (v_res->>'codes_match')::boolean then raise exception 's2201 (2): the same codes in another order and case did not match'; end if;
  v_res := security.fee_schedule_registration_state_set_v1(r1.schedule_key, 'active', 's2201 rolled-back test: held to active');
  if v_res->>'after' <> 'active' or (v_res->>'dry_run_event') is null then raise exception 's2201 (2): held -> active failed: %', v_res; end if;

  -- (6) control: the same address and a subset of the codes cannot be registered while the list is not retired
  v_res := security.fee_schedule_register_v2(v_prov, r1.url, r1.fee_year, r1.basis, r1.fee_period, 's2201 test subset', 's2201 rolled-back test', 'held', r1.format, v_sub);
  if coalesce((v_res->>'registered')::boolean, false) or v_res->>'reason' <> 'CODES_ALREADY_REGISTERED' then raise exception 's2201 (6): subset registered before retiring: %', v_res; end if;

  -- (3)
  begin perform security.fee_schedule_registration_state_set_v1(r1.schedule_key, 'held', 's2201 rolled-back test'); v_err := null;
  exception when others then v_err := sqlerrm; end;
  if v_err is null then raise exception 's2201 (3): active -> held was not refused'; end if;
  v_res := security.fee_schedule_registration_state_set_v1(r1.schedule_key, 'retired', 's2201 rolled-back test: active to retired');
  if v_res->>'after' <> 'retired' then raise exception 's2201 (3): active -> retired failed'; end if;
  foreach function_refuses in array array['active', 'retired'] loop
    begin perform security.fee_schedule_registration_state_set_v1(r1.schedule_key, function_refuses, 's2201 rolled-back test'); v_err := null;
    exception when others then v_err := sqlerrm; end;
    if v_err is null or v_err not like 'INVALID_INPUT%' then raise exception 's2201 (3): retired -> % was not refused', function_refuses; end if;
  end loop;

  -- (7) the dry-run record
  begin perform security.fee_schedule_dry_run_record_v1(r1.schedule_key, r1.codes, null, v_sha, '{"parsed_rows": 1}'); v_err := null;
  exception when others then v_err := sqlerrm; end;
  if v_err is null then raise exception 's2201 (7): a dry run was recorded for a retired registration'; end if;
  begin perform security.fee_schedule_dry_run_record_v1(r2.schedule_key, r2.codes, null, null, '{"parsed_rows": 1}'); v_err := null;
  exception when others then v_err := sqlerrm; end;
  if v_err is null then raise exception 's2201 (7): a dry run without a sha-256 was recorded'; end if;

  -- (4)
  v_res := security.fee_schedule_registration_state_set_v1(r2.schedule_key, 'retired', 's2201 rolled-back test: held to retired');
  if v_res->>'after' <> 'retired' then raise exception 's2201 (4): held -> retired failed'; end if;

  -- (5) no fee changed and no registration deleted
  select md5(coalesce(string_agg(f.id::text || f.status || f.amount::text, ',' order by f.id), '')) into v_fees_after from catalogue.course_fees f
    join catalogue.courses c on c.id = f.course_id where c.provider_id = v_prov;
  if v_fees_after is distinct from v_fees_before then raise exception 's2201 (5): a live fee row changed'; end if;
  if (select count(*) from pipeline.fee_schedule_registrations) <> v_regs_before then raise exception 's2201 (5): the registration count changed'; end if;

  -- (6) after retiring, the subset registers again, held
  v_res := security.fee_schedule_register_v2(v_prov, r1.url, r1.fee_year, r1.basis, r1.fee_period, 's2201 test subset', 's2201 rolled-back test', 'held', r1.format, v_sub);
  if not coalesce((v_res->>'registered')::boolean, false) then raise exception 's2201 (6): the subset was not registered after retiring: %', v_res; end if;

  -- (7) logged, with the reverse
  select count(*) into v_n from pipeline.admin_control_events where area = 'fee_schedules' and action = 'fee_schedule_state'
     and target in (r1.schedule_key, r2.schedule_key) and detail ? 'reverse' and created_at = now();
  if v_n <> 3 then raise exception 's2201 (7): % state changes logged, 3 expected', v_n; end if;

  raise exception 'CF-DBTEST-PASSED s2201: refusals, held to active on a dry run of the present codes only, active to retired, held to retired, retired final, fees unchanged, subset registered after retiring';
end $t$;
