-- Guards: CF-247 s2250 Validator-OnDemandReceipts, part 2: the source and the evidence sha256 are on the receipt when it is written (COORD-S1 releases
-- 397 §1 and 424 §1). Run after both parts of the migration (20261217230580, 20261217230590), then rolled back. Short on purpose: the trigger's lock on
-- the receipt table is held until the rollback.
--   The newest receipt of each on-demand writer that left something out is written again, as that writer wrote it, into the area validator_qualification
--   (no screen, feed or queue reads it), and read back:
--   (A) it now carries the sha256 of its own stored copy and a source that exists, and says where each came from;
--   (B) everything the writer wrote is unchanged, "after" included;
--   (C) a receipt that already carries both, one with no course and one of another contract are stored exactly as written;
--   (D) a receipt citing another university's copy gets nothing.
--   (E) release 435 §6: a copy with no source of its own, bound to one course, completes that course's receipt and is refused by name for another course
--       of the same university; the same copy with an address off the university's site is refused by name.
-- Ends with CF-DBTEST-PASSED and the figures. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '30s';  -- fixed: a short lock on the receipt table

do $t$
declare x record; v_c jsonb; r record; w pipeline.admin_control_events%rowtype; v_in jsonb; v_out text := ''; v_n int := 0; v_other uuid; v_full jsonb;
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
  -- (E)
  select a.id, g.course_id, (select c2.id from catalogue.courses c2 where c2.provider_id = c.provider_id and c2.id <> c.id
            and not exists (select 1 from pipeline.coverage_course_pages g2 where g2.evidence_id = a.id and g2.course_id = c2.id) limit 1) other into x
    from pipeline.admin_control_events e join pipeline.evidence_artifacts a on a.id::text = e.detail->'evidence'->>'id' and a.source_id is null
    join pipeline.coverage_course_pages g on g.evidence_id = a.id and g.status = 'bound' and g.course_id::text = e.detail->>'course_id' join catalogue.courses c on c.id = g.course_id
   where e.area = 'courses' and e.created_at >= now() - interval '10 days' and e.detail->>'contract' = 'pilot_write_v1' order by e.id desc limit 1;
  if x.other is null then raise exception 's2250 (E): no copy without a source to test with'; end if;
  v_in := jsonb_build_object('contract', 'pilot_write_v1', 'evidence', jsonb_build_object('id', x.id));
  v_c := security.pilot_write_receipt_complete_v1(v_in || jsonb_build_object('course_id', x.course_id), null);
  if v_c->'receipt_completed'->>'source' is distinct from 'registered_page_source' or coalesce(v_c->>'source_id', '') = '' then raise exception 's2250 (E): its own course: %', v_c; end if;
  v_c := security.pilot_write_receipt_complete_v1(v_in || jsonb_build_object('course_id', x.other), null);
  if v_c->'receipt_completed'->>'source_refused' is distinct from 'copy_not_of_this_course' or v_c ? 'source_id' then raise exception 's2250 (E): another course: %', v_c; end if;
  update pipeline.evidence_artifacts set source_url = 'https://not-the-university.invalid/course' where id = x.id;
  v_c := security.pilot_write_receipt_complete_v1(v_in || jsonb_build_object('course_id', x.course_id), null);
  if v_c->'receipt_completed'->>'source_refused' is distinct from 'copy_not_on_own_site' or v_c ? 'source_id' then raise exception 's2250 (E): off the site: %', v_c; end if;
  v_out := v_out || '(E) 1 completed, 2 refused by name';
  raise exception 'CF-DBTEST-PASSED s2250 at write: % writers complete: %', v_n, v_out;
end $t$;
