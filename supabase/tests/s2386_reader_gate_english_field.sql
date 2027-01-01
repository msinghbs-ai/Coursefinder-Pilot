-- CF-247 s2386 ReaderGate-EnglishField, rolled back.
--   (1) the field of both English policy operations is admitted by the gate: a run is opened under english; (2) a field the gate does not know is still refused; (3) every limit still holds the new field:
--   the gate's switch, the field's own switch, the day limit, the yield breaker and the test of public stored evidence; (4) every field the list held before is still there, in the status answer; a reset names
--   english and needs a reason.
-- A missing prerequisite fails the test (test setup). Ends with CF-DBTEST-PASSED. All rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_e uuid; v_bad uuid; r jsonb; v_f text; v_k text; op text; n int := 0;
  procedure_note constant text := 's2386 test, rolled back';
begin
  select e.id into v_e from pipeline.evidence_artifacts e where e.evidence_type = 'source_snapshot' and e.storage_path ~ '^layer2/' and e.source_url ~ '^https://' and e.content_hash ~ '^[0-9a-f]{64}$' limit 1;
  select e.id into v_bad from pipeline.evidence_artifacts e where e.evidence_type <> 'source_snapshot' limit 1;
  if v_e is null or v_bad is null then raise exception 'test setup: no stored page or no other evidence'; end if;
  foreach op in array array['english_policy', 'english_policy_table'] loop
    v_f := security.untether_op_field_v1(op);
    if v_f is distinct from 'english' then raise exception 'test setup: % is asked under %', op, v_f; end if;
    r := public.svc_cloudflare_reader_v1('gate', jsonb_build_object('evidence_id', v_e, 'route', v_f), procedure_note);
    if r->>'held' = 'HELD:SLOT_BUSY' then raise exception 'test setup: every slot is busy, run again'; end if;
    if (r->>'ok')::boolean is not true or r->>'domain' is distinct from 'english' then raise exception '(1) % is refused: %', op, r; end if;
    if not exists (select 1 from pipeline.cloudflare_reader_runs x where x.id = (r->>'run_id')::uuid and x.domain = 'english' and x.status = 'running') then raise exception '(1) no run was opened'; end if;
    perform public.svc_cloudflare_reader_v1('record', jsonb_build_object('run_id', r->>'run_id', 'http', 200, 'wall_ms', 1000, 'result', '{}'::jsonb), procedure_note);
  end loop;
  r := public.svc_cloudflare_reader_v1('gate', jsonb_build_object('evidence_id', v_e, 'route', 'not_a_field'), procedure_note);
  if r->>'held' is distinct from 'HELD:UNKNOWN_DOMAIN' then raise exception '(2) an unknown field answers %', r; end if;
  r := public.svc_cloudflare_reader_v1('gate', jsonb_build_object('evidence_id', v_bad, 'route', 'english'), procedure_note);
  if r->>'held' is distinct from 'HELD:NOT_PUBLIC_STORED_EVIDENCE' then raise exception '(3) evidence that is no stored page answers %', r; end if;
  insert into pipeline.platform_toolset_settings (toolset_key, key, label, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
  values ('pipeline', 'cloudflare_reader.route_english', 'test', 'number', to_jsonb(0), 0, 1, 'switch', 1, 'Job sizes', 'test', procedure_note);
  r := public.svc_cloudflare_reader_v1('gate', jsonb_build_object('evidence_id', v_e, 'route', 'english'), procedure_note);
  if r->>'held' is distinct from 'HELD:ROUTE_OFF' then raise exception '(3) the field switched off answers %', r; end if;
  update pipeline.platform_toolset_settings set value = to_jsonb(1) where toolset_key = 'pipeline' and key = 'cloudflare_reader.route_english';
  foreach v_k in array array['cloudflare_reader.breaker_jobs:1:HELD:YIELD_BREAKER', 'cloudflare_reader.daily_usd_cap:0:HELD:BUDGET_GATE', 'cloudflare_reader.on:0:HELD:SWITCHED_OFF'] loop
    update pipeline.platform_toolset_settings set value = to_jsonb(split_part(v_k, ':', 2)::numeric), min_value = least(min_value, split_part(v_k, ':', 2)::numeric) where toolset_key = 'pipeline' and key = split_part(v_k, ':', 1);
    if not found then raise exception 'test setup: no setting %', split_part(v_k, ':', 1); end if;
    r := public.svc_cloudflare_reader_v1('gate', jsonb_build_object('evidence_id', v_e, 'route', 'english'), procedure_note);
    if r->>'held' is distinct from 'HELD:' || split_part(v_k, ':', 4) then raise exception '(3) % answers %', v_k, r; end if;
    n := n + 1;
  end loop;
  r := public.svc_cloudflare_reader_v1('status', '{}'::jsonb, procedure_note);
  if (select array_agg(x->>'domain' order by x->>'domain') from jsonb_array_elements(r->'domains') x)
     is distinct from array['aer', 'course_descriptions', 'english', 'fees', 'intakes', 'ondemand', 'provider_descriptions', 'scholarships'] then raise exception '(4) the list is %', r->'domains'; end if;
  begin
    perform public.svc_cloudflare_reader_v1('reset', jsonb_build_object('domain', 'english'), procedure_note);
    raise exception '(4) a reset without a reason was accepted';
  exception when others then if sqlerrm not like 'INVALID_INPUT: a reason%' then raise; end if; end;
  raise exception 'CF-DBTEST-PASSED s2386: both English operations open a run; an unknown field, other evidence, the switched-off field and % limits are refused; eight fields in the list', n;
end $t$;
