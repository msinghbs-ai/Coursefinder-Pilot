-- CF-247 s2181 (COORD-S1 release 186 item 2, release 188): the governed withdrawal route on the P0 rows, rolled back.
--   (p) the proof set, selected at run time (release 188 §2): every active course fee whose amount equals its fee year (the year read as the amount;
--       S1-Build-Tests FINDING 25 Dec 05:05: one provider, 63 rows expected) and the one Admit now fee of the FINDING named by its row id
--       (release 187 §3), with the Platform Admin's approval reference (admin #5141) and the release 188 §3 reasons. The year-as-amount rows are all
--       withdrawn: each row inactive, one receipt each keeping the old row, the projection publish ran. The Admit now row is either withdrawn the same
--       way or left active with the refusal of a write guard on its course recorded (a held fees golden page: GOLDEN_PAGE_HOLD), never forced; the
--       measures say which. Website v3 is read back for that course.
--   (a) more rows than govern.withdraw_max_rows without an approval reference is refused (22023), nothing changes.
--   (b) a caller that is neither the service nor the Platform Admin is refused (42501).
--   (c) restore of one withdrawal receipt puts the row back to active, once; a second restore answers already_restored.
--   (d) a row that is not active is left with not_active; an unknown table is refused (22023).
--   (e) the start date path: one active start withdrawn and restored.
-- Ends with CF-DBTEST-PASSED and the measures. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare
  yr_ids uuid[]; yr_prov int; adm uuid := 'd39577cf-a45b-40bf-bc24-86015102267d';
  r1 jsonb; r2 jsonb; r3 jsonb; r4 jsonb; r5 jsonb; r6 jsonb; ok boolean; n int; v_code text; v_amt numeric; w jsonb; served boolean;
  rec bigint; ins uuid; out jsonb := '{}'::jsonb; d_ok boolean; d_why text; d_n int;
begin
  -- (p)
  select array_agg(f.id order by f.id), count(distinct c.provider_id) into yr_ids, yr_prov
    from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id where f.status = 'active' and f.amount = f.fee_year;
  if coalesce(cardinality(yr_ids), 0) = 0 then raise exception 's2181 (p): no active fee whose amount equals its year'; end if;
  select f.amount, c.course_code into v_amt, v_code from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id where f.id = adm and f.status = 'active';
  if v_amt is null then raise exception 's2181 (p): the Admit now fee of the FINDING is not active'; end if;
  r1 := security.value_withdraw_v1('catalogue.course_fees', yr_ids, 'amount is the year, not a fee (S1-Build-Tests FINDING 25 Dec 05:05; release 186 item 2)',
                                   'S1-Build proof (rolled back)', 'admin #5141', null);
  r2 := security.value_withdraw_v1('catalogue.course_fees', array[adm],
                                   'own copy prints the amount as the Commonwealth supported (domestic) price, not the international fee (release 187 §3)',
                                   'S1-Build proof (rolled back)', 'admin #5141', (select evidence_id from catalogue.course_fees where id = adm));
  if (r1->>'withdrawn')::int <> cardinality(yr_ids) then
    raise exception 's2181 (p): % of % year-as-amount rows withdrawn; refusals %', r1->>'withdrawn', cardinality(yr_ids),
      (select jsonb_object_agg(z.why, z.cnt) from (select x->>'why' why, count(*) cnt from jsonb_array_elements(r1->'rows') x where x->>'why' is not null group by 1) z);
  end if;
  d_ok := (r2->>'withdrawn')::int = 1; d_why := r2->'rows'->0->>'why'; d_n := (r2->>'withdrawn')::int;
  if not d_ok and coalesce(d_why, '') not like 'GOLDEN_PAGE_HOLD%' then raise exception 's2181 (p): the Admit now row was refused for another reason: %', r2; end if;
  if not d_ok and (select status from catalogue.course_fees where id = adm) <> 'active' then raise exception 's2181 (p): a refused row changed'; end if;
  select count(*) into n from catalogue.course_fees where (id = any (yr_ids) or (d_ok and id = adm)) and status = 'inactive';
  if n <> cardinality(yr_ids) + d_n then raise exception 's2181 (p): % rows inactive', n; end if;
  select count(*) into n from pipeline.admin_control_events e where e.action = 'value_withdraw' and e.detail->>'approved_ref' = 'admin #5141'
     and (e.detail->>'row_id')::uuid = any (yr_ids || adm) and e.detail->'before'->>'status' = 'active' and e.detail->'before' ? 'amount';
  if n <> cardinality(yr_ids) + d_n then raise exception 's2181 (p): % receipts with the old row', n; end if;
  begin w := public.website_v3_course(v_code, 'IN'); exception when others then w := null; end;
  served := w is not null and position(trim_scale(v_amt)::text in w::text) > 0;
  out := out || jsonb_build_object('p', jsonb_build_object('year_as_amount_rows', cardinality(yr_ids), 'year_as_amount_providers', yr_prov, 'admit_now_rows', 1,
           'withdrawn', (r1->>'withdrawn')::int + (r2->>'withdrawn')::int, 'admit_now_refusal', d_why, 'publish_fees', r1->'publish' is not null,
           'website_v3_read', w is not null, 'website_v3_still_serves_amount', served));

  -- (a)
  begin
    perform security.value_withdraw_v1('catalogue.course_fees', (select array_agg(f.id) from (select id from catalogue.course_fees where status = 'active' limit 100) f),
                                       'probe of the row limit', 'S1-Build proof', null, null);
    ok := false;
  exception when invalid_parameter_value then ok := true;
  end;
  if not ok then raise exception 's2181 (a): a batch above govern.withdraw_max_rows ran without an approval reference'; end if;

  -- (b)
  begin
    set local role authenticated;
    perform security.value_withdraw_v1('catalogue.course_fees', array[adm], 'probe of the caller check', 'S1-Build proof', null, null);
    ok := false;
  exception when insufficient_privilege then ok := true;
  end;
  reset role;
  if not ok then raise exception 's2181 (b): a caller that is not the service or the Platform Admin was not refused'; end if;

  -- (c)
  select e.id into rec from pipeline.admin_control_events e where e.action = 'value_withdraw' and e.target = yr_ids[1]::text order by e.id desc limit 1;
  r3 := security.value_restore_v1(array[rec], 'probe of the restore route', 'S1-Build proof (rolled back)');
  r4 := security.value_restore_v1(array[rec], 'probe of the restore route', 'S1-Build proof (rolled back)');
  if (r3->>'restored')::int <> 1 or (select status from catalogue.course_fees where id = yr_ids[1]) <> 'active' then raise exception 's2181 (c): restore failed: %', r3; end if;
  if r4->'receipts'->0->>'why' is distinct from 'already_restored' then raise exception 's2181 (c): a second restore was not refused: %', r4; end if;

  -- (d)
  r5 := security.value_withdraw_v1('catalogue.course_fees', array[yr_ids[2]], 'probe of a row not active', 'S1-Build proof', null, null);
  if r5->'rows'->0->>'why' is distinct from 'not_active' then raise exception 's2181 (d): %', r5; end if;
  begin
    perform security.value_withdraw_v1('catalogue.courses', array[adm], 'probe of the table check', 'S1-Build proof', null, null);
    ok := false;
  exception when invalid_parameter_value then ok := true;
  end;
  if not ok then raise exception 's2181 (d): an unknown table was not refused'; end if;

  -- (e)
  select i.id into ins from catalogue.course_intakes i
   where i.status = 'active' and not exists (select from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = i.course_id)
     and not exists (select from catalogue.course_intakes o where o.course_id = i.course_id and o.id <> i.id and o.status = 'active'
                       and o.intake_year is not distinct from i.intake_year and o.campus_id is not distinct from i.campus_id and o.start_date is not distinct from i.start_date)
   limit 1;
  r6 := security.value_withdraw_v1('catalogue.course_intakes', array[ins], 'probe of the start date path', 'S1-Build proof (rolled back)', null, null);
  if (r6->>'withdrawn')::int <> 1 or (select status from catalogue.course_intakes where id = ins) <> 'withdrawn' then raise exception 's2181 (e): %', r6; end if;
  select e.id into rec from pipeline.admin_control_events e where e.action = 'value_withdraw' and e.target = ins::text order by e.id desc limit 1;
  r6 := security.value_restore_v1(array[rec], 'probe of the start date path', 'S1-Build proof (rolled back)');
  if (r6->>'restored')::int <> 1 or (select status from catalogue.course_intakes where id = ins) <> 'active' then raise exception 's2181 (e): restore of a start failed: %', r6; end if;

  raise exception 'CF-DBTEST-PASSED s2181 %', out;
end $t$;
