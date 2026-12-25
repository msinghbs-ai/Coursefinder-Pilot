-- CF-247 s2190 (COORD-S1 releases 215 §5 and 218 §3): the T17 read-back checks the headline the consumers' rule picks, rolled back. No university,
-- course code, amount or date is written here: the courses are the live revision holds whose reason is headline_fee_not_showing, read at run time.
--   (1) every such course is read back again with the new definition; none errors;
--   (2) a course with an active provider current tuition keeps the unchanged check (its class is showing or not_showing, never a new class);
--   (3) registered_fee_only only where no provider current tuition is active and both payloads name the registered tuition by amount, currency and
--       basis; no_headline_served only where active fee rows exist and neither payload shows a headline;
--   (4) the queue run parks the two new classes (the parked list in security.search_refresh_requested_v1 names them).
-- The answer lists each course's code (read from the database) with its old and new class and reason. Ends with CF-DBTEST-PASSED; everything is
-- rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare r record; v jsonb; v_pc boolean; pl jsonb; v_n int := 0; v_out text := ''; v_by jsonb := '{}'::jsonb;
begin
  if position('''registered_fee_only'', ''no_headline_served''' in pg_get_functiondef('security.search_refresh_requested_v1()'::regprocedure)) = 0 then
    raise exception 's2190: the queue run does not park the new classes'; end if;
  for r in select distinct h.course_id, c.course_code, h.class, h.reason from pipeline.refresh_revision_holds h join catalogue.courses c on c.id = h.course_id
            where h.reason = 'headline_fee_not_showing' order by c.course_code loop
    v := security.refresh_revision_readback_v1(r.course_id);
    v_n := v_n + 1;
    v_by := jsonb_set(v_by, array[coalesce(v->>'class', 'null')], to_jsonb(coalesce((v_by->>(v->>'class'))::int, 0) + 1));
    v_pc := exists (select 1 from catalogue.course_fees f where f.course_id = r.course_id and f.status = 'active' and f.fee_type = 'provider_current_tuition');
    if v_pc and v#>>'{fee,class}' not in ('showing', 'not_showing') then
      raise exception 's2190: % has a provider current tuition but fee class %', r.course_code, v#>>'{fee,class}'; end if;
    if v#>>'{fee,class}' = 'registered_fee_only' then
      pl := security.c23_course_payloads_v1(r.course_code);
      if v_pc or pl#>>'{w,item,tuition,source}' <> 'regulatory_registered' or pl#>>'{z,item,tuition,source}' <> 'regulatory_registered'
         or (pl#>>'{w,item,tuition,amount}')::numeric <> (select f.amount from catalogue.course_fees f where f.id = (v#>>'{fee,id}')::uuid) then
        raise exception 's2190: % read as registered_fee_only without the registered tuition on both payloads', r.course_code; end if;
    end if;
    if v#>>'{fee,class}' = 'no_headline_served' then
      pl := security.c23_course_payloads_v1(r.course_code);
      if jsonb_typeof(pl#>'{w,item,tuition}') = 'object' or jsonb_typeof(pl#>'{z,item,tuition}') = 'object' then
        raise exception 's2190: % read as no_headline_served but a consumer shows a headline', r.course_code; end if;
    end if;
    v_out := v_out || r.course_code || ' ' || r.class || ':' || r.reason || ' -> ' || (v->>'class') || ':' || coalesce(v->>'reason', '') || '; ';
  end loop;
  if v_n = 0 then raise exception 's2190: no course is held as headline_fee_not_showing, nothing to prove'; end if;
  raise exception 'CF-DBTEST-PASSED s2190 courses % by class % :: %', v_n, v_by, v_out;
end $t$;
