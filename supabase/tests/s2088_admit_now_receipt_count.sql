-- CF-247 s2088 Admit now receipt counter (COORD-S1 release 81), rolled back. On the latest Admit now request that has a unit, the unit's
-- per-field counts and examined-row counter are set to known values; the status must give receipts = sum of filled + replaced over the unit's
-- fields, and examined = the stored counter. Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare v_req uuid; v_unit uuid; v_fields text[]; s jsonb; u jsonb; v_want int := 0; i int := 0; f text;
begin
  select ru.request_id, ru.unit_id into v_req, v_unit from pipeline.admit_now_request_units ru join pipeline.admit_now_requests q on q.id = ru.request_id
   order by q.created_at desc limit 1;
  if v_unit is null then raise exception 'test setup: no Admit now request with a unit'; end if;
  select fields into v_fields from pipeline.admit_now_units where id = v_unit;
  update pipeline.admit_now_units set counts = '{}'::jsonb, receipts = 999 where id = v_unit;
  foreach f in array v_fields loop
    i := i + 1;
    update pipeline.admit_now_units set counts = counts || jsonb_build_object(f,
      jsonb_build_object('read', 50, 'filled', i, 'replaced', 10 * i, 'unchanged', 7, 'failed', 1, 'held', jsonb_build_object('X', 3))) where id = v_unit;
    v_want := v_want + i + 10 * i;
  end loop;
  s := public.admit_now_status_v1(v_req);
  select x into u from jsonb_array_elements(s->'universities') x
   where x->>'provider_id' = (select provider_id::text from pipeline.admit_now_units where id = v_unit) limit 1;
  if u is null then raise exception 'the unit is not in the status: %', left(s::text, 500); end if;
  if (u->>'receipts')::int <> v_want then raise exception 'receipts % is not filled + replaced %', u->>'receipts', v_want; end if;
  if (u->>'examined')::int <> 999 then raise exception 'examined % is not the stored counter', u->>'examined'; end if;
  raise exception 'CF-DBTEST-PASSED s2088: receipts % = filled + replaced over % field(s); examined %', u->>'receipts', cardinality(v_fields), u->>'examined';
end $t$;
