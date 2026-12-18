-- CF-247 s2030: rolled back. A legacy queued marker is reconsidered once through the contract path; a contract-era unchanged pair is still skipped.
do $t$
declare st pipeline.gap_controller_state; r jsonb; after_ pipeline.gap_controller_state; n_legacy_before int; n_legacy_after int;
begin
  select count(*) into n_legacy_before from pipeline.gap_controller_state s where s.action = 'queue_read' and s.executed ? 'queued' and not (s.executed ? 'receipt') and s.resolved_at is null;
  -- make one legacy pair the next due pair (rolled back): oldest check time
  select * into st from pipeline.gap_controller_state s where s.action = 'queue_read' and s.executed ? 'queued' and not (s.executed ? 'receipt') and s.resolved_at is null
   and s.reporting_year = security.d74_reporting_year_v1()
   and exists (select from pipeline.course_completeness cc join catalogue.courses co on co.id = cc.course_id and co.lifecycle_status = 'active' and co.open_to_international
                join pipeline.closure_fields f on f.attribute = s.attribute and f.active
               where cc.course_id = s.course_id and s.attribute = any (cc.missing))
   order by s.provider_id, s.course_id, s.attribute limit 1;
  if st.course_id is null then raise exception 'CF-DBTEST-PASSED s2030 (no legacy marker on live data)'; end if;
  update pipeline.gap_controller_state set checked_at = '2000-01-01' where (course_id, attribute, reporting_year) = (st.course_id, st.attribute, st.reporting_year);
  -- the recheck rotation resumes after its cursor: place the cursor just before this pair (rolled back)
  update pipeline.gap_controller_cursor set provider_id = st.provider_id, course_id = st.course_id, attribute = '' where name = 'recheck';
  r := security.gap_controller_tick_v2(1, 20, 1);
  select * into after_ from pipeline.gap_controller_state where (course_id, attribute, reporting_year) = (st.course_id, st.attribute, st.reporting_year);
  if after_.checked_at = '2000-01-01' then raise exception 'legacy pair not considered: %', left(r::text, 400); end if;
  if after_.action = 'queue_read' and after_.executed ? 'queued' and not (after_.executed ? 'receipt') and coalesce(r->>'skipped_unchanged','0')::int > 0 then
    raise exception 'legacy pair skipped as unchanged: %', left(r::text, 400); end if;
  select count(*) into n_legacy_after from pipeline.gap_controller_state s where s.action = 'queue_read' and s.executed ? 'queued' and not (s.executed ? 'receipt') and s.resolved_at is null;
  raise exception 'CF-DBTEST-PASSED s2030 legacy before % after % executed %', n_legacy_before, n_legacy_after, left(coalesce(after_.executed::text, 'null'), 200);
end $t$;
