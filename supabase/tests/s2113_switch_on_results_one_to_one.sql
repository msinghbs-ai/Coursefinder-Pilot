-- CF-247 s2113 the case switch-on uses the saved case results one to one with their designations (COORD-S1 release 97 §4), rolled back.
-- Every live cases qualification that may be switched on today is found by query (none is named); each must still pass. One of them is then
-- mutated inside sub-blocks that are rolled back:
--   (1) control: every live passing cases qualification still passes (no live switch-on is affected);
--   (2) results = [] refuses;
--   (3) a missing result (one bound id dropped, the counts kept) refuses;
--   (4) a duplicate result (one bound id repeated in place of another) refuses;
--   (5) a swapped result (an evidence id that is not bound in place of a bound one) refuses;
--   (6) a designation that differs from the saved case refuses; a designation that is not a JSON boolean refuses.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare q record; b text; ca timestamptz; w jsonb; n int := 0; res jsonb; r0 jsonb; r1 jsonb; mpath text[];
begin
  b := security.reader_build_intended_v1() ->> 'build';
  ca := (security.reader_build_intended_v1() ->> 'confirmed_at')::timestamptz;
  -- (1) the live passing qualifications (the latest cases qualification of each provider, version and module)
  for q in select distinct on (x.provider_id, x.version, x.module) x.id, x.provider_id, x.version, x.module
             from pipeline.mapping_module_qualifications x where x.baseline = 'cases' order by x.provider_id, x.version, x.module, x.saved_at desc, x.id desc loop
    w := security.mapping_case_switch_v1(q.provider_id, q.module, q.version, b, ca);
    if w ->> 'why' is null then n := n + 1; end if;
  end loop;
  if n = 0 then raise exception 'test setup: no live cases qualification may be switched on'; end if;
  -- the old function's pass set is the new one's (s2113 runs after the migration; a refusal here would be a live switch-on change)
  for q in select distinct on (x.provider_id, x.version, x.module) x.id, x.provider_id, x.version, x.module
             from pipeline.mapping_module_qualifications x where x.baseline = 'cases' order by x.provider_id, x.version, x.module, x.saved_at desc, x.id desc loop
    w := security.mapping_case_switch_v1(q.provider_id, q.module, q.version, b, ca);
    if w ->> 'why' in ('CASE_RESULTS_NOT_ONE_TO_ONE', 'CASE_DESIGNATION_DIFFERS') then
      raise exception '(1) a live qualification is refused by the new checks: % %', q.id, w ->> 'why'; end if;
  end loop;

  -- the qualification mutated below: the first live passing one
  select x.id, x.provider_id, x.version, x.module, x.result into q
    from (select distinct on (y.provider_id, y.version, y.module) y.* from pipeline.mapping_module_qualifications y where y.baseline = 'cases'
           order by y.provider_id, y.version, y.module, y.saved_at desc, y.id desc) x
   where security.mapping_case_switch_v1(x.provider_id, x.module, x.version, b, ca) ->> 'why' is null
   order by x.id limit 1;
  mpath := array['modules', q.module, 'results'];
  res := q.result #> mpath;
  if jsonb_array_length(res) < 3 then raise exception 'test setup: the qualification has fewer than three results'; end if;

  -- (2) results = []
  begin
    update pipeline.mapping_module_qualifications set result = jsonb_set(result, mpath, '[]'::jsonb) where id = q.id;
    w := security.mapping_case_switch_v1(q.provider_id, q.module, q.version, b, ca);
    if w ->> 'why' is null then raise exception '(2) results = [] switched on: %', w; end if;
    raise exception 's2113-undo';
  exception when raise_exception then if sqlerrm <> 's2113-undo' then raise; end if;
  end;

  -- (3) a missing result, the counts kept (one result's evidence id replaced by another bound result's: one bound id missing, one repeated)
  -- (4) is the same set seen from the duplicate; both are refused as not one to one
  begin
    r1 := jsonb_set(res -> 0, '{evidence_id}', res -> 1 -> 'evidence_id');
    update pipeline.mapping_module_qualifications set result = jsonb_set(result, mpath, jsonb_set(res, '{0}', r1)) where id = q.id;
    w := security.mapping_case_switch_v1(q.provider_id, q.module, q.version, b, ca);
    if w ->> 'why' is distinct from 'CASE_RESULTS_NOT_ONE_TO_ONE' then raise exception '(3) a missing and duplicate result switched on: %', w; end if;
    raise exception 's2113-undo';
  exception when raise_exception then if sqlerrm <> 's2113-undo' then raise; end if;
  end;
  begin
    update pipeline.mapping_module_qualifications set result = jsonb_set(result, mpath, res || jsonb_build_array(res -> 2)) where id = q.id;
    update pipeline.mapping_module_qualifications set result = jsonb_set(result, array['modules', q.module, 'results'],
                                                                          (select jsonb_agg(z) from jsonb_array_elements(result #> mpath) with ordinality a(z, o) where o > 1))
     where id = q.id;  -- the same count, bound id 0 gone, bound id 2 twice
    w := security.mapping_case_switch_v1(q.provider_id, q.module, q.version, b, ca);
    if w ->> 'why' is distinct from 'CASE_RESULTS_NOT_ONE_TO_ONE' then raise exception '(4) a duplicate result switched on: %', w; end if;
    raise exception 's2113-undo';
  exception when raise_exception then if sqlerrm <> 's2113-undo' then raise; end if;
  end;

  -- (5) a swapped result: an evidence id that is not bound in place of a bound one
  begin
    r1 := jsonb_set(res -> 0, '{evidence_id}', to_jsonb(gen_random_uuid()::text));
    update pipeline.mapping_module_qualifications set result = jsonb_set(result, mpath, jsonb_set(res, '{0}', r1)) where id = q.id;
    w := security.mapping_case_switch_v1(q.provider_id, q.module, q.version, b, ca);
    if w ->> 'why' is distinct from 'CASE_RESULTS_NOT_ONE_TO_ONE' then raise exception '(5) a swapped result switched on: %', w; end if;
    raise exception 's2113-undo';
  exception when raise_exception then if sqlerrm <> 's2113-undo' then raise; end if;
  end;

  -- (6) a designation that differs from the saved case, then one that is not a JSON boolean
  begin
    r1 := jsonb_set(res -> 0, '{must_be_empty}', to_jsonb(not (res -> 0 ->> 'must_be_empty')::boolean));
    update pipeline.mapping_module_qualifications set result = jsonb_set(result, mpath, jsonb_set(res, '{0}', r1)) where id = q.id;
    w := security.mapping_case_switch_v1(q.provider_id, q.module, q.version, b, ca);
    if w ->> 'why' is distinct from 'CASE_DESIGNATION_DIFFERS' then raise exception '(6) a differing designation switched on: %', w; end if;
    raise exception 's2113-undo';
  exception when raise_exception then if sqlerrm <> 's2113-undo' then raise; end if;
  end;
  begin
    r1 := jsonb_set(res -> 0, '{must_be_empty}', to_jsonb(res -> 0 ->> 'must_be_empty'));  -- the same value as a string
    update pipeline.mapping_module_qualifications set result = jsonb_set(result, mpath, jsonb_set(res, '{0}', r1)) where id = q.id;
    w := security.mapping_case_switch_v1(q.provider_id, q.module, q.version, b, ca);
    if w ->> 'why' is distinct from 'CASE_DESIGNATION_DIFFERS' then raise exception '(6) a designation that is not a JSON boolean switched on: %', w; end if;
    raise exception 's2113-undo';
  exception when raise_exception then if sqlerrm <> 's2113-undo' then raise; end if;
  end;

  -- the unmutated qualification still passes
  if security.mapping_case_switch_v1(q.provider_id, q.module, q.version, b, ca) ->> 'why' is not null then raise exception '(1) the control no longer passes'; end if;
  raise exception 'CF-DBTEST-PASSED s2113: % live cases qualification(s) still pass; results = [], missing, duplicate and swapped results and a differing or non-boolean designation refuse', n;
end $t$;
