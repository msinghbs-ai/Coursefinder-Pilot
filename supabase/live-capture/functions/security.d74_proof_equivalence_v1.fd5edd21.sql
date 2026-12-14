CREATE OR REPLACE FUNCTION security.d74_proof_equivalence_v1(p_provider uuid, p_job uuid, p_field text, p_year integer, p_chunk integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_kind text; v_out jsonb := '{}'::jsonb; v_whole jsonb; v_chunked jsonb; v_pages uuid[]; v_i int; v_diff jsonb; v_size int := greatest(1, coalesce(p_chunk, 1));
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select array_agg(evidence_id order by evidence_id) into v_pages from security.d74_proof_pages_v1(p_job);
  foreach v_kind in array security.d74_proof_kinds_v1(p_field) loop
    select coalesce(jsonb_object_agg(s.evidence_id, s.proof_rows), '{}'::jsonb) into v_whole from security.d74_proof_scoped_rows_v1(p_provider, p_job, p_year, v_kind, null) s;
    v_chunked := '{}'::jsonb; v_i := 1;
    while v_i <= coalesce(cardinality(v_pages), 0) loop
      select v_chunked || coalesce(jsonb_object_agg(s.evidence_id, s.proof_rows), '{}'::jsonb) into v_chunked
        from security.d74_proof_scoped_rows_v1(p_provider, p_job, p_year, v_kind, v_pages[v_i:v_i + v_size - 1]) s;
      v_i := v_i + v_size;
    end loop;
    select coalesce(jsonb_agg(k order by k), '[]'::jsonb) into v_diff
      from (select k from jsonb_object_keys(v_whole || v_chunked) k where (v_whole->k) is distinct from (v_chunked->k)) d;
    v_out := v_out || jsonb_build_object(v_kind, jsonb_build_object('pages', coalesce(cardinality(v_pages), 0),
      'whole_rows', (select coalesce(sum(jsonb_array_length(value)), 0) from jsonb_each(v_whole)),
      'chunked_rows', (select coalesce(sum(jsonb_array_length(value)), 0) from jsonb_each(v_chunked)),
      'equal', jsonb_array_length(v_diff) = 0, 'differing_pages', v_diff));
  end loop;
  return v_out;
end $function$
