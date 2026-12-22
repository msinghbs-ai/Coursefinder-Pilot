-- CF-247 s2129 (COORD-S1 release 117 item 2(a) and 2(b)), rolled back. A university with a current fees golden specimen and an active fees
-- module, and one of its courses with an active international current-tuition fee of the reporting year (the template row; none named, taken
-- from the live store). Before any specimen is held, the course's active fees are set aside and a copy of the template for the year before is
-- made active (the year to roll over; when the fee-year gate does not keep it active the test fails setup, so the roll-over proof never skips:
-- QA HOLD #2467 23:17, s2136; the guard itself is proved by planting an inactive predecessor, which must fail setup), with an earlier row of another basis family (not rolled over by the reporting-year fee). Then the
-- university's fees specimens are held, and:
--   (1) ungoverned: an insert of the reporting year's fee (no active fee of that year) is refused GOLDEN_PAGE_HOLD;
--   (2) governed first fill: the same insert under the course's own fees fence is written, and its previous-year roll-over sets the year-before
--       row superseded (allowed: nothing else changed);
--  (2b) notes rewrite (s2136): a governed active -> superseded update of the other-family row, a later active fee of the same type and
--       audience existing, that rewrites notes to anything else is refused GOLDEN_PAGE_HOLD; the same update with exactly the roll-over's own
--       note (security.course_previous_year_supersede_v1) is written (positive control); s2138 (QA HOLD #2473 01:24:33): the same update
--       clearing the non-empty note to NULL is refused GOLDEN_PAGE_HOLD with the original status and note intact;
--   (3) governed replacement: a second insert of the same year and audience while the first fill is active is refused GOLDEN_PAGE_HOLD;
--   (4) governed update: changing the first fill's amount is refused GOLDEN_PAGE_HOLD;
--   (5) governed delete: deleting the first fill is refused GOLDEN_PAGE_HOLD;
--   (6) canary, infrastructure outcome: a recheck run whose build is missing (NO_ACTIVE_READER_OR_MAPPING) leaves an unheld specimen unheld
--       and a held specimen held (never newly held, never released);
--   (7) canary, page outcome: a recheck whose specimen copy no longer matches (EVIDENCE_CHANGED) holds the specimen (control);
--   (8) recheck_held: security.golden_specimen_recheck_held_v1 opens one recheck run per held specimen of the module and none for an unheld
--       one; a second call opens none (runs in flight);
--   (9) lane_call: security.ondemand_api_v1 with an enabled lane key, action golden_recheck, opens the recheck for the held specimen; a body
--       without universities is refused INVALID_INPUT;
--  (10) canary_pass / (11) canary_drift (release 118 §2): the newest PASS check on the current build and switched-on version (any university),
--       re-validated with its own signed read: a held specimen is released on PASS; with the expected value changed on the specimen and its
--       check, the same read is FIELD_DRIFT and the specimen is held.
-- A missing prerequisite fails the test (s2129-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit

create or replace function pg_temp.s2129_try(p_sql text) returns text language plpgsql as $f$
  -- run one statement in its own subtransaction; the error text, or null when it succeeded
begin
  execute p_sql;
  return null;
exception when others then return sqlerrm;
end $f$;

create or replace function pg_temp.s2129_prev_active(p_prev uuid, p_year int) returns void language plpgsql as $f$
  -- s2136 (QA HOLD #2467 23:17): the roll-over proof needs an active predecessor; without one the test fails setup, it never skips
begin
  if (select status from catalogue.course_fees where id = p_prev) is distinct from 'active' then
    raise exception 's2129-setup: the % row is not kept active by the fee-year gate; the roll-over proof cannot run', p_year; end if;
end $f$;

do $t$
declare cand record; c uuid; p uuid; tpl catalogue.course_fees; y int; cur int; gid uuid; gid2 uuid; f jsonb; e text; n int; fid uuid; prev uuid; old2 uuid;
        run uuid; res jsonb; k text; lk text; chk pipeline.module_canary_checks; bld text;
begin
  y := security.d74_reporting_year_v1();  -- the reporting year the governed writer fills
  cur := y - 1;                              -- the year a first fill rolls over
  for cand in
    select fe.*, co.provider_id pid
      from catalogue.course_fees fe
      join catalogue.courses co on co.id = fe.course_id and co.lifecycle_status = 'active'
     where fe.status = 'active' and fe.fee_type = 'provider_current_tuition' and fe.audience = 'international' and fe.fee_year = y
       and exists (select 1 from pipeline.module_golden_pages g where g.provider_id = co.provider_id and g.module = 'fees' and g.retired_at is null)
       and (select count(*) from pipeline.module_golden_pages g where g.provider_id = co.provider_id and g.module = 'fees' and g.retired_at is null) >= 2
       and exists (select 1 from pipeline.mapping_module_state m where m.provider_id = co.provider_id and m.module = 'fees' and m.active_version is not null)
       and exists (select 1 from pipeline.module_registry r where r.module = 'fees' and r.state = 'active')
       and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = co.id)
       and not exists (select 1 from pipeline.module_canary_checks cc join pipeline.university_runs u on u.id = cc.run_id
                        join pipeline.module_golden_pages g on g.id = cc.specimen
                       where g.provider_id = co.provider_id and u.state not in ('done', 'failed', 'refused'))
       and not exists (select 1 from pipeline.work_resource_claims w where w.resource_key = security.mdg_fence_key_v1(co.id, 'fees')
                         and w.state = 'active' and w.lease_until > clock_timestamp())
     order by fe.course_id limit 50  -- fixed: fixture sample size
  loop
    c := cand.course_id; p := cand.pid;
    select * into tpl from catalogue.course_fees where id = cand.id;
    exit;
  end loop;
  if c is null then raise exception 's2129-setup: no university with two current fees specimens, an active fees module and a course with an active % international fee', y; end if;
  if (select value #>> '{}' from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'cycle.intended_reader_build') is null then
    raise exception 's2129-setup: no intended reader build'; end if;

  bld := (select value #>> '{}' from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'cycle.intended_reader_build');
  select x.key_name into lk from pipeline.ondemand_api_actors x where x.enabled order by x.key_name limit 1;
  if lk is null then raise exception 's2129-setup: no enabled on-demand lane key'; end if;
  -- the newest PASS on the intended build and the switched-on version, re-validated with its own signed read
  select cc.* into chk from pipeline.module_canary_checks cc
    join pipeline.university_runs u on u.id = cc.run_id
    join pipeline.module_golden_pages g on g.id = cc.specimen and g.retired_at is null and g.expected = cc.expected
    join pipeline.mapping_module_state m on m.provider_id = g.provider_id and m.module = g.module and m.active_version = cc.mapping_version
   where cc.outcome = 'PASS' and cc.job_id is not null and u.build = bld
   order by cc.checked_at desc limit 1;
  if chk.run_id is null then raise exception 's2129-setup: no PASS check on the intended build and the switched-on version to re-validate'; end if;

  for k in select unnest(array['fence', 'canary_infra', 'canary_page', 'recheck_held', 'lane_call', 'canary_pass', 'canary_drift']) loop
    begin
      update pipeline.module_golden_pages set held = false where provider_id = p and module = 'fees' and retired_at is null;

      if k = 'fence' then
        -- before any hold: the course's active fees set aside, the current year made active from the template (the year to roll over)
        update catalogue.course_fees set status = 'inactive' where course_id = c and status = 'active';
        insert into catalogue.course_fees
        select (jsonb_populate_record(null::catalogue.course_fees, to_jsonb(tpl) || jsonb_build_object(
                  'id', gen_random_uuid(), 'fee_year', cur, 'status', 'active', 'source_fee_key', coalesce(tpl.source_fee_key, 'k') || ':s2129-prev'))).*
        returning id into prev;
        perform pg_temp.s2129_prev_active(prev, cur);
        -- s2136 (QA HOLD #2467 23:17): an inactive predecessor fails setup (planted, then undone)
        begin
          update catalogue.course_fees set status = 'inactive' where id = prev;
          perform pg_temp.s2129_prev_active(prev, cur);
          raise exception 's2129-guard: an inactive predecessor did not fail setup';
        exception when raise_exception then
          if sqlerrm is distinct from format('s2129-setup: the %s row is not kept active by the fee-year gate; the roll-over proof cannot run', cur) then
            raise exception '(setup guard) an inactive predecessor did not fail setup: %', sqlerrm; end if;
        end;
        if (select status from catalogue.course_fees where id = prev) is distinct from 'active' then
          raise exception 's2129-setup: the planted inactive predecessor was not undone'; end if;
        -- s2136: an earlier row of another basis family (two years back, set up past the fee-year gate), which the reporting-year fee does not
        -- roll over (same type and audience)
        perform set_config('cf.manual_edit', 'on', true);
        insert into catalogue.course_fees
        select (jsonb_populate_record(null::catalogue.course_fees, to_jsonb(tpl) || jsonb_build_object(
                  'id', gen_random_uuid(), 'fee_year', cur - 1, 'status', 'active', 'notes', 's2129 other-family row',
                  'basis', case when security.fee_basis_family_v1(tpl.basis) = 'session' then 'semester' else 'session' end,
                  'source_fee_key', coalesce(tpl.source_fee_key, 'k') || ':s2129-old2'))).*
        returning id into old2;
        perform set_config('cf.manual_edit', '', true);
        if (select status from catalogue.course_fees where id = old2) is distinct from 'active' then
          raise exception 's2129-setup: the other-family % row is not kept active', cur - 1; end if;
        update pipeline.module_golden_pages set held = true where provider_id = p and module = 'fees' and retired_at is null;

        -- (1) ungoverned first fill
        perform set_config('mdg.governed', 'off', true); perform set_config('mdg.claims', '', true);
        e := pg_temp.s2129_try(format($q$insert into catalogue.course_fees select (jsonb_populate_record(null::catalogue.course_fees, %L::jsonb || jsonb_build_object('id', gen_random_uuid(), 'status', 'active', 'source_fee_key', %L))).*$q$,
                                      to_jsonb(tpl)::text, coalesce(tpl.source_fee_key, 'k') || ':s2129-a'));
        if e is null or strpos(e, 'GOLDEN_PAGE_HOLD') = 0 then raise exception '(1) an ungoverned first fill passed a held specimen: %', e; end if;

        -- (2) governed first fill, with its previous-year roll-over
        f := security.mdg_governed_begin_v1('s2129-test:' || c, array[c], array['fees'], null);
        if not (coalesce(f->'claimed', '[]'::jsonb) ? c::text) then raise exception 's2129-setup: the test fence did not claim the course'; end if;
        perform security.mdg_present_v1(f);
        e := pg_temp.s2129_try(format($q$insert into catalogue.course_fees select (jsonb_populate_record(null::catalogue.course_fees, %L::jsonb || jsonb_build_object('id', gen_random_uuid(), 'status', 'active', 'source_fee_key', %L))).*$q$,
                                      to_jsonb(tpl)::text, coalesce(tpl.source_fee_key, 'k') || ':s2129-b'));
        if e is not null then raise exception '(2) a governed first fill was refused: %', e; end if;
        select id into fid from catalogue.course_fees where course_id = c and source_fee_key = coalesce(tpl.source_fee_key, 'k') || ':s2129-b';
        if fid is null or (select status from catalogue.course_fees where id = fid) <> 'active' then
          raise exception '(2) the first fill is not active: %', (select to_jsonb(x) from catalogue.course_fees x where x.id = fid); end if;
        if (select status from catalogue.course_fees where id = prev) is distinct from 'superseded' then
          raise exception '(2) the previous-year row was not rolled over: %', (select status from catalogue.course_fees where id = prev); end if;
        if (select status from catalogue.course_fees where id = old2) is distinct from 'active' then
          raise exception 's2129-setup: (2b) the other-family row was rolled over too: %', (select status from catalogue.course_fees where id = old2); end if;

        -- (2b) notes rewrite on a held specimen: refused; the roll-over's own note: written
        e := pg_temp.s2129_try(format('update catalogue.course_fees set status = %L, updated_at = now(), notes = %L where id = %L',
                                      'superseded', 's2136 any other note', old2));
        if e is null or strpos(e, 'GOLDEN_PAGE_HOLD') = 0 then raise exception '(2b) a roll-over that rewrites notes passed a held specimen: %', e; end if;
        if (select status from catalogue.course_fees where id = old2) is distinct from 'active' then raise exception '(2b) the refused rewrite changed the row'; end if;
        -- s2138: clearing the note to NULL is refused too, the status and note intact
        e := pg_temp.s2129_try(format('update catalogue.course_fees set status = %L, updated_at = now(), notes = null where id = %L', 'superseded', old2));
        if e is null or strpos(e, 'GOLDEN_PAGE_HOLD') = 0 then raise exception '(2b) a roll-over that clears the note passed a held specimen: %', e; end if;
        if (select status from catalogue.course_fees where id = old2) is distinct from 'active'
           or (select notes from catalogue.course_fees where id = old2) is distinct from 's2129 other-family row' then
          raise exception '(2b) the refused note clearing changed the row: %', (select to_jsonb(x) from catalogue.course_fees x where x.id = old2); end if;
        e := pg_temp.s2129_try(format($q$update catalogue.course_fees f set status = 'superseded', updated_at = now(),
                 notes = coalesce(f.notes || ' | ', '') || 'superseded by the ' || security.d74_reporting_year_v1() || ' fee of the same course, type and audience (s1764) ' || to_char(now() at time zone 'Australia/Melbourne', 'YYYY-MM-DD')
               where f.id = %L$q$, old2));
        if e is not null then raise exception '(2b) the roll-over''s own note was refused on a held specimen: %', e; end if;
        if (select status from catalogue.course_fees where id = old2) is distinct from 'superseded' then
          raise exception '(2b) the roll-over with its own note was not written'; end if;

        -- (3) governed replacement of the same year and audience
        e := pg_temp.s2129_try(format($q$insert into catalogue.course_fees select (jsonb_populate_record(null::catalogue.course_fees, %L::jsonb || jsonb_build_object('id', gen_random_uuid(), 'status', 'active', 'amount', %s, 'source_fee_key', %L))).*$q$,
                                      to_jsonb(tpl)::text, tpl.amount + 1, coalesce(tpl.source_fee_key, 'k') || ':s2129-c'));
        if e is null or strpos(e, 'GOLDEN_PAGE_HOLD') = 0 then raise exception '(3) a governed replacement passed a held specimen: %', e; end if;
        -- (4) governed update
        e := pg_temp.s2129_try(format('update catalogue.course_fees set amount = amount + 1 where id = %L', fid));
        if e is null or strpos(e, 'GOLDEN_PAGE_HOLD') = 0 then raise exception '(4) a governed update passed a held specimen: %', e; end if;
        -- (5) governed delete
        e := pg_temp.s2129_try(format('delete from catalogue.course_fees where id = %L', fid));
        if e is null or strpos(e, 'GOLDEN_PAGE_HOLD') = 0 then raise exception '(5) a governed delete passed a held specimen: %', e; end if;
        if (select count(*) from catalogue.course_fees where course_id = c and status = 'active') <> 1 then
          raise exception '(3-5) the course does not hold exactly the first fill'; end if;
        perform security.mdg_governed_end_v1(f, 's2129_test');

      elsif k in ('canary_infra', 'canary_page') then
        select g.id into gid from pipeline.module_golden_pages g where g.provider_id = p and g.module = 'fees' and g.retired_at is null order by g.id limit 1;
        if k = 'canary_infra' then
          foreach e in array array['false', 'true'] loop
            update pipeline.module_golden_pages set held = e::boolean where id = gid;
            res := security.golden_specimen_recheck_v1(gid, 's2129 test', 's2129');
            if not coalesce((res->>'opened')::boolean, false) then raise exception 's2129-setup: (6) no recheck run opened: %', res; end if;
            run := (res->>'run')::uuid;
            update pipeline.university_runs set build = null where id = run;
            res := security.module_canary_stage_v1(run, 'validate');
            if (select outcome from pipeline.module_canary_checks where run_id = run) is distinct from 'NO_ACTIVE_READER_OR_MAPPING' then
              raise exception 's2129-setup: (6) the run did not end NO_ACTIVE_READER_OR_MAPPING: %', res; end if;
            if (select held from pipeline.module_golden_pages where id = gid) is distinct from e::boolean then
              raise exception '(6) an infrastructure outcome changed the hold (was %): %', e, res; end if;
          end loop;
        else
          res := security.golden_specimen_recheck_v1(gid, 's2129 test', 's2129');
          if not coalesce((res->>'opened')::boolean, false) then raise exception 's2129-setup: (7) no recheck run opened: %', res; end if;
          run := (res->>'run')::uuid;
          update pipeline.module_golden_pages set evidence_sha256 = encode(sha256(convert_to('s2129 not the stored copy', 'UTF8')), 'hex') where id = gid;
          res := security.module_canary_stage_v1(run, 'read');
          if (select outcome from pipeline.module_canary_checks where run_id = run) is distinct from 'EVIDENCE_CHANGED' then
            raise exception 's2129-setup: (7) the run did not end EVIDENCE_CHANGED: %', res; end if;
          if not (select held from pipeline.module_golden_pages where id = gid) then raise exception '(7) a page outcome did not hold the specimen: %', res; end if;
        end if;

      elsif k = 'lane_call' then
        select g.id into gid from pipeline.module_golden_pages g where g.provider_id = p and g.module = 'fees' and g.retired_at is null order by g.id limit 1;
        update pipeline.module_golden_pages set held = true where id = gid;
        e := pg_temp.s2129_try(format('select security.ondemand_api_v1(%L, %L, %L::jsonb)', lk, 'golden_recheck', '{"module": "fees"}'));
        if e is null or strpos(e, 'INVALID_INPUT') = 0 then raise exception '(9) a golden_recheck without universities was not refused: %', e; end if;
        res := security.ondemand_api_v1(lk, 'golden_recheck', jsonb_build_object('universities', jsonb_build_array(p), 'module', 'fees'));
        if res->>'action' is distinct from 'golden_recheck' or (res->'universities'->0->>'opened')::int <> 1
           or res->'universities'->0->'specimens'->0->>'specimen' <> gid::text then
          raise exception '(9) the lane call did not open the recheck for the held specimen: %', res; end if;

      elsif k in ('canary_pass', 'canary_drift') then
        update pipeline.module_canary_checks set checked_at = null, outcome = null, actual = null where run_id = chk.run_id;
        if k = 'canary_pass' then
          update pipeline.module_golden_pages set held = true where id = chk.specimen;
        else
          update pipeline.module_golden_pages set held = false, expected = chk.expected || '{"value": -1}'::jsonb where id = chk.specimen;
          update pipeline.module_canary_checks set expected = chk.expected || '{"value": -1}'::jsonb where run_id = chk.run_id;
        end if;
        res := security.module_canary_stage_v1(chk.run_id, 'validate');
        e := (select outcome from pipeline.module_canary_checks where run_id = chk.run_id);
        if k = 'canary_pass' then
          if e is distinct from 'PASS' then raise exception 's2129-setup: (10) the re-validated read is no longer PASS (%): %', e, res; end if;
          if (select held from pipeline.module_golden_pages where id = chk.specimen) then raise exception '(10) a PASS did not release the held specimen: %', res; end if;
        else
          if e is distinct from 'FIELD_DRIFT' then raise exception '(11) a changed expected value was not FIELD_DRIFT (%): %', e, res; end if;
          if not (select held from pipeline.module_golden_pages where id = chk.specimen) then raise exception '(11) FIELD_DRIFT did not hold the specimen: %', res; end if;
        end if;

      else  -- recheck_held
        select g.id into gid from pipeline.module_golden_pages g where g.provider_id = p and g.module = 'fees' and g.retired_at is null order by g.id limit 1;
        select g.id into gid2 from pipeline.module_golden_pages g where g.provider_id = p and g.module = 'fees' and g.retired_at is null and g.id <> gid order by g.id limit 1;
        update pipeline.module_golden_pages set held = true where id = gid;
        res := security.golden_specimen_recheck_held_v1(p, 'fees', 's2129 test', 's2129');
        if (res->>'held')::int <> 1 or (res->>'opened')::int <> 1 or res->'specimens'->0->>'specimen' <> gid::text then
          raise exception '(8) not one recheck for the one held specimen: %', res; end if;
        if exists (select 1 from pipeline.module_canary_checks cc join pipeline.university_runs u on u.id = cc.run_id
                    where cc.specimen = gid2 and u.state not in ('done', 'failed', 'refused')) then
          raise exception '(8) an unheld specimen was rechecked'; end if;
        res := security.golden_specimen_recheck_held_v1(p, 'fees', 's2129 test', 's2129');
        if (res->>'opened')::int <> 0 or res->'specimens'->0->>'why' is distinct from 'run_in_flight' then
          raise exception '(8) a second call opened another run: %', res; end if;
      end if;
      raise exception 's2129-undo';
    exception when raise_exception then if sqlerrm <> 's2129-undo' then raise; end if;
    end;
  end loop;

  raise exception 'CF-DBTEST-PASSED s2129 (course %, university %, specimen re-validated %, 11 cases)', c, p, chk.specimen;
end $t$;
