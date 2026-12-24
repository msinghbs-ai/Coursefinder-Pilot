CREATE OR REPLACE FUNCTION security.search_refresh_requested_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'search'
AS $function$
declare v_ids bigint[]; r jsonb;
begin
  select array_agg(id) into v_ids from search.refresh_requests where processed_at is null;
  if v_ids is null then return jsonb_build_object('pending',0); end if;
  -- v2.15.307: requests from Enrich fields tasks and enrichment plans only: at most one full comparison every search.refresh_min_gap_minutes
  if not exists (select 1 from search.refresh_requests q where q.id = any(v_ids) and q.requested_by !~ '^(enrich fields task|enrichment plan) ')
     and exists (select 1 from search.refresh_requests q where q.processed_at > now() - make_interval(mins => security.pipeline_num_v1('search.refresh_min_gap_minutes', 30)::int)) then
    return jsonb_build_object('pending', cardinality(v_ids), 'held', 'automatic requests wait for the refresh gap');
  end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247:search_course_documents_writer')) then  -- fixed: the one writer lock (W27)
    return jsonb_build_object('pending', cardinality(v_ids), 'held', 'another search-document writer is running; the requests wait for the next run');
  end if;
  r := search.refresh_course_documents_v3(true);
  update search.refresh_requests set processed_at=now(), result=jsonb_build_object('base_applied',r->'base'->'applied_rows','base_changed',r->'base'->'changed','generation',r->'base'->'generation') where id = any(v_ids);
  return jsonb_build_object('processed',cardinality(v_ids),'base_applied',r->'base'->'applied_rows');
end $function$
