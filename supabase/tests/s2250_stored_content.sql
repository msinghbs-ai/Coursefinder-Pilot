-- Guards: CF-247 s2250 Validator-OnDemandReceipts, the feeds confirmed by content (COORD-S1 release 437 section 1). Run after part 1 of the migration
-- (20261217230580), then rolled back.
--   (A) every fee and start receipt of the last 3 days whose stored feed items are both older than the write and whose course had no refresh revision
--       since is judged; each one that counts as valid says stored_content, and each other one is counted by its reason;
--   (B) the same receipt with a stored item that is no longer what the consumer should hold (website, then Zoho) is not valid;
--   (C) a receipt on a table with no read-back of the row itself still needs the later time.
-- Ends with CF-DBTEST-PASSED and the figures. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit
do $t$
declare r record; v jsonb; c jsonb; v_rows jsonb := '[]'; v_counts text; v_valid int := 0; v_n int := 0; v_ev bigint; v_course uuid; v_hash text; v_no int := 0; v_no_valid int := 0; v_t0 timestamptz := clock_timestamp(); v_left int := 0;
begin
  if not pg_try_advisory_xact_lock(hashtext('cf247_s1621_validator_run')) then raise exception 's2250: a validator run is in progress; run this test again'; end if;
  for r in
    select e.id, e.action, e.detail->>'table' tbl, (e.detail->>'course_id')::uuid course_id
      from pipeline.admin_control_events e
     where e.created_at >= now() - interval '3 days' and e.area in ('intakes', 'fees', 'descriptions', 'course_links', 'courses') and e.detail->>'contract' = 'pilot_write_v1'
       and pg_input_is_valid(coalesce(e.detail->>'course_id', ''), 'uuid') and e.detail->>'table' like 'catalogue.%'
       and not exists (select 1 from pipeline.refresh_revisions f where f.course_id = (e.detail->>'course_id')::uuid and f.requested_at >= e.created_at)
       and exists (select 1 from pipeline.website_sync_items w where w.entity = 'course' and w.ref_id = (e.detail->>'course_id')::uuid and w.removed_at is null and w.seq_at < e.created_at)
     order by (e.detail->>'table' in ('catalogue.course_intakes', 'catalogue.course_fees')) desc, e.id desc
  loop
    if clock_timestamp() - v_t0 > interval '35 seconds' then v_left := v_left + 1; continue; end if;  -- fixed: room for the migration before and (B) after, in one API answer
    v := security.pilot_write_validate_v1(r.id, 0, true);
    select o.checks into c from pipeline.pilot_write_outcomes o where o.receipt_event_id = r.id order by o.id desc limit 1;
    if r.tbl in ('catalogue.course_intakes', 'catalogue.course_fees') then
      v_n := v_n + 1;
      if v->>'state' = 'valid' and c ? 'stored_rebuilt' and c->>'stored_rebuilt' = 'false' then
        if c->>'stored_content' is distinct from 'true' then raise exception 's2250 (A): receipt % is valid on an older item with no content check', r.id; end if;
        v_valid := v_valid + 1; v_ev := coalesce(v_ev, r.id); v_course := coalesce(v_course, r.course_id);
      end if;
    elsif c->>'stored_rebuilt' = 'false' then
      v_no := v_no + 1; if v->>'state' = 'valid' then v_no_valid := v_no_valid + 1; end if;
    end if;
    v_rows := v_rows || jsonb_build_object('t', r.tbl, 's', v->>'state', 'r', v->>'reason');
  end loop;
  if v_valid = 0 then raise exception 's2250 (A): no receipt rests on the content of an older item (% judged)', v_n; end if;
  if v_no_valid <> 0 then raise exception 's2250 (C): % receipts with no read-back of the row are valid on an older item', v_no_valid; end if;
  select string_agg(format('%s %s/%s %s', t, s, r1, n), '; ' order by t, n desc) into v_counts
    from (select x->>'t' t, x->>'s' s, x->>'r' r1, count(*) n from jsonb_array_elements(v_rows) x group by 1, 2, 3) q;
  -- (B)
  select w.hash into v_hash from pipeline.website_sync_items w where w.entity = 'course' and w.ref_id = v_course and w.removed_at is null limit 1;
  update pipeline.website_sync_items set hash = repeat('0', 32) where entity = 'course' and ref_id = v_course;
  v := security.pilot_write_validate_v1(v_ev, 0, true);
  if v->>'reason' is distinct from 'consumer_not_showing' then raise exception 's2250 (B): receipt % on a stale Website item answers %', v_ev, v; end if;
  update pipeline.website_sync_items set hash = v_hash where entity = 'course' and ref_id = v_course;
  update pipeline.zoho_sync_items set hash = repeat('0', 32) where entity = 'course' and ref_id = v_course;
  v := security.pilot_write_validate_v1(v_ev, 0, true);
  if v->>'reason' is distinct from 'consumer_not_showing' then raise exception 's2250 (B): receipt % on a stale Zoho item answers %', v_ev, v; end if;
  raise exception 'CF-DBTEST-PASSED s2250 stored content: % fee and start receipts older-item judged, % valid by content; % others with no row read-back, 0 valid; 2 stale items refused; not reached %; % s | %',
    v_n, v_valid, v_no, v_left, round(extract(epoch from clock_timestamp() - v_t0)), v_counts;
end $t$;
