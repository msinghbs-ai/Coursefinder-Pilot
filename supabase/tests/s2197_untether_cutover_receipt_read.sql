-- Guards: Untether-Cutover step 1 (fee lists), s2197; COORD-S1 release 332 §2 (S1-Acceptance 28 Dec 03:37 (4)): run after the migration, then rolled
-- back. Each verified apply names the read that produced its rows (route, operation, build, rule digest and the stored copy), and the apply keeps it
-- on every receipt (detail.read). Uses one active registered list with the current rules digest; the evidence id is random, so nothing is written:
-- each call stops either at the read check or at the next one (the retained copy).
--   (R1) one row naming a read and one not: refused FEE_READ_ROUTE_INCOMPLETE.
--   (R2) two rows naming different reads: refused.
--   (R3) a read with no build, no operation or no rule digest, or a route other than old or core: refused.
--   (R4) a read naming another stored copy (evidence id or SHA-256) than the apply cites: refused.
--   (R5) a complete read naming the cited copy, core and old: passes the read check (stops at the retained-copy check).
--   (R6) rows naming no read: not refused by the read check (the earlier direct callers are unchanged).
--   (R7) the definition replaced is not the one the change was written against, and both receipts it writes keep `read`.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  reg record; d0 text; ev uuid := gen_random_uuid(); sha text := repeat('c', 64); ctx text; r jsonb; tried int := 0; done boolean := false;
  good jsonb; row0 jsonb; def text; reasons text[] := '{}';
  k text;  -- the field or route one case changes
begin
  def := pg_get_functiondef('public.svc_fee_schedule_apply_verified_v1(text,integer,text,uuid,text,text,jsonb)'::regprocedure);
  if md5(def) = '12f174c41a1ad88aadfccd788638d7ca' then raise exception 's2197 (R7): the definition was not replaced'; end if;
  if (select count(*) from regexp_matches(def, '''read'', ?v_read', 'g')) <> 2 then raise exception 's2197 (R7): both receipts must keep read'; end if;
  for reg in select r.provider_cricos, r.fee_year, r.schedule_key, s.provider_id from pipeline.fee_schedule_registrations r
               join pipeline.sources s on s.url = r.url and s.source_type = 'provider_fee_schedule'
              where r.state = 'active' and not r.capture_only order by r.schedule_key loop
    tried := tried + 1;
    d0 := security.fee_schedule_rules_digest_v1(reg.provider_id);
    ctx := 'International tuition fees ' || reg.fee_year;
    row0 := jsonb_build_object('course_cricos', '000000A', 'amount', 1, 'quote', 'x', 'rules_digest', d0);
    good := jsonb_build_object('route', 'core', 'operation', 'op', 'op_version', 1, 'build', 'b0', 'rule_digest', repeat('d', 64), 'request_id', 'q',
                               'evidence_id', ev::text, 'sha256', sha);
    begin
      -- does this list reach the read check at all (annual list, period proved, digest current)?
      r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, ev, sha, ctx,
             jsonb_build_array(row0 || jsonb_build_object('read_route', good - 'build')));
      if r->>'reason' is distinct from 'FEE_READ_ROUTE_INCOMPLETE' then reasons := reasons || coalesce(r->>'reason', 'none'); continue; end if;
      -- (R1)
      r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, ev, sha, ctx,
             jsonb_build_array(row0 || jsonb_build_object('read_route', good), row0 || jsonb_build_object('course_cricos', '000000B')));
      if r->>'reason' is distinct from 'FEE_READ_ROUTE_INCOMPLETE' then raise exception 's2197 (R1): %', r; end if;
      -- (R2)
      r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, ev, sha, ctx,
             jsonb_build_array(row0 || jsonb_build_object('read_route', good), row0 || jsonb_build_object('course_cricos', '000000B', 'read_route', good || '{"build":"b1"}')));
      if r->>'reason' is distinct from 'FEE_READ_ROUTE_INCOMPLETE' then raise exception 's2197 (R2): %', r; end if;
      -- (R3)
      foreach k in array array['operation', 'rule_digest'] loop
        r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, ev, sha, ctx,
               jsonb_build_array(row0 || jsonb_build_object('read_route', good - k)));
        if r->>'reason' is distinct from 'FEE_READ_ROUTE_INCOMPLETE' then raise exception 's2197 (R3) %: %', k, r; end if;
      end loop;
      r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, ev, sha, ctx,
             jsonb_build_array(row0 || jsonb_build_object('read_route', good || '{"route":"other"}')));
      if r->>'reason' is distinct from 'FEE_READ_ROUTE_INCOMPLETE' then raise exception 's2197 (R3) route: %', r; end if;
      -- (R4)
      r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, ev, sha, ctx,
             jsonb_build_array(row0 || jsonb_build_object('read_route', good || jsonb_build_object('evidence_id', gen_random_uuid()::text))));
      if r->>'reason' is distinct from 'FEE_READ_ROUTE_INCOMPLETE' then raise exception 's2197 (R4) evidence: %', r; end if;
      r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, ev, sha, ctx,
             jsonb_build_array(row0 || jsonb_build_object('read_route', good || jsonb_build_object('sha256', repeat('e', 64)))));
      if r->>'reason' is distinct from 'FEE_READ_ROUTE_INCOMPLETE' then raise exception 's2197 (R4) sha256: %', r; end if;
      -- (R5) core and old, each complete and naming the cited copy: the next check (the retained copy) is the one that stops it
      foreach k in array array['core', 'old'] loop
        begin
          r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, ev, upper(sha), ctx,
                 jsonb_build_array(row0 || jsonb_build_object('read_route', good || jsonb_build_object('route', k))));
          if r->>'reason' = 'FEE_READ_ROUTE_INCOMPLETE' then raise exception 's2197 (R5) %: a complete read refused', k; end if;
          reasons := reasons || (k || ':' || coalesce(r->>'reason', 'none'));
        exception when no_data_found then reasons := reasons || (k || ':passed_to_retained_copy_check');
        end;
      end loop;
      -- (R6)
      begin
        r := public.svc_fee_schedule_apply_verified_v1(reg.provider_cricos, reg.fee_year, reg.schedule_key, ev, sha, ctx, jsonb_build_array(row0));
        if r->>'reason' = 'FEE_READ_ROUTE_INCOMPLETE' then raise exception 's2197 (R6): rows with no read refused'; end if;
      exception when no_data_found then null;
      end;
      done := true;
      exit;
    exception when no_data_found or too_many_rows then reasons := reasons || 'skipped'::text;
             when raise_exception then if sqlerrm like 'D-4:%' then reasons := reasons || 'D-4'::text; else raise; end if;
    end;
  end loop;
  if not done then raise exception 's2197: no registration reached the read check (tried %, reasons %)', tried, reasons; end if;
  raise exception 'CF-DBTEST-PASSED s2197 receipt read: R1-R7 on list % (tried %; %)', reg.schedule_key, tried, reasons;
end $t$;
