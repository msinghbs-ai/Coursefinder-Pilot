-- Guards: CF-247 s2250 Validator-OnDemandReceipts, part 2: the source and the evidence sha256 are on the receipt when it is written (COORD-S1 releases
-- 397 §1 and 424 §1). Run after both parts of the migration (20261217230500, 20261217230510), then rolled back. Short on purpose: the trigger's lock on
-- the receipt table is held until the rollback.
--   The newest receipt of each on-demand writer that left something out is written again, as that writer wrote it, into the area validator_qualification
--   (no screen, feed or queue reads it), and read back:
--   (A) it now carries the sha256 of its own stored copy and a source that exists, and says where each came from;
--   (B) everything the writer wrote is unchanged, "after" included;
--   (C) a receipt that already carries both, one with no course and one of another contract are stored exactly as written;
--   (D) a receipt citing another university's copy gets nothing.
-- Ends with CF-DBTEST-PASSED and the figures. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '30s';  -- fixed: a short lock on the receipt table

do $t$
declare r record; w pipeline.admin_control_events%rowtype; v_in jsonb; v_out text := ''; v_n int := 0; v_other uuid; v_full jsonb;
begin
  for r in
    select distinct on (e.action) e.action, e.detail from pipeline.admin_control_events e
     where e.created_at >= now() - interval '10 days' and e.area in ('intakes', 'course_links', 'fees', 'courses') and e.detail->>'contract' = 'pilot_write_v1'
       and (coalesce(e.detail->'evidence'->>'sha256', '') = '' or coalesce(e.detail->>'source_id', e.detail->'after'->>'source_id', '') = '')
     order by e.action, e.id desc
  loop
    v_in := r.detail;
    insert into pipeline.admin_control_events (area, action, target, detail) values ('validator_qualification', r.action, 's2250-test', v_in) returning * into w;
    if (w.detail - 'evidence' - 'source_id' - 'receipt_completed') is distinct from (v_in - 'evidence' - 'source_id')
       or not (coalesce(w.detail->'evidence', '{}'::jsonb) @> coalesce(nullif(v_in->'evidence', 'null'::jsonb), '{}'::jsonb))
       or (coalesce(v_in->>'source_id', '') <> '' and w.detail->'source_id' is distinct from v_in->'source_id') then
      raise exception 's2250 (B): the receipt of % changed: % -> %', r.action, left(v_in::text, 500), left(w.detail::text, 500); end if;
    if not exists (select 1 from pipeline.evidence_artifacts a where a.id = (w.detail->'evidence'->>'id')::uuid and a.content_hash = w.detail->'evidence'->>'sha256')
       or not exists (select 1 from pipeline.sources s where s.id::text = coalesce(w.detail->>'source_id', w.detail->'after'->>'source_id', w.detail->'after'->'first_cycle_after'->>'source_id')) then
      raise exception 's2250 (A): the receipt of % is not complete: %', r.action, left(w.detail::text, 800); end if;
    v_n := v_n + 1; v_out := v_out || r.action || ' ' || (w.detail->'receipt_completed')::text || '; ';
    v_full := w.detail - 'receipt_completed';
  end loop;
  if v_n < 5 then raise exception 's2250: only % on-demand writers found', v_n; end if;
  insert into pipeline.admin_control_events (area, action, target, detail) values ('validator_qualification', 'q', 's2250-test', v_full) returning * into w;
  if w.detail is distinct from v_full and coalesce(v_full->>'source_id', v_full->'after'->>'source_id', '') <> '' then raise exception 's2250 (C): a complete receipt changed'; end if;
  v_in := jsonb_build_object('contract', 'pilot_write_v1', 'evidence', jsonb_build_object('id', v_full->'evidence'->'id'));
  insert into pipeline.admin_control_events (area, action, target, detail) values ('validator_qualification', 'q', 's2250-test', v_in) returning * into w;
  if w.detail is distinct from v_in then raise exception 's2250 (C): a receipt with no course changed'; end if;
  v_in := v_in || jsonb_build_object('contract', 'value_withdraw_v1', 'course_id', v_full->'course_id');
  insert into pipeline.admin_control_events (area, action, target, detail) values ('validator_qualification', 'q', 's2250-test', v_in) returning * into w;
  if w.detail is distinct from v_in then raise exception 's2250 (C): a receipt of another contract changed'; end if;
  select c.id into v_other from catalogue.courses c where c.provider_id <> (select o.provider_id from catalogue.courses o where o.id = (v_full->>'course_id')::uuid) limit 1;
  v_in := v_in || jsonb_build_object('contract', 'pilot_write_v1', 'course_id', v_other);
  insert into pipeline.admin_control_events (area, action, target, detail) values ('validator_qualification', 'q', 's2250-test', v_in) returning * into w;
  if w.detail is distinct from v_in then raise exception 's2250 (D): a copy of another university completed a receipt: %', left(w.detail::text, 500); end if;
  raise exception 'CF-DBTEST-PASSED s2250 at write: % writers complete: %', v_n, v_out;
end $t$;
