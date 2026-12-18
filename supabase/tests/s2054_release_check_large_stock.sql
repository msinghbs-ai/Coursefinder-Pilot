-- CF-247 s2054: rolled back. The release check lists the large-job stock; its counts equal an independent count; nothing else changes.
do $t$
declare r jsonb; c text := 'c32e03af1086'; n_ind int; n_rep int;
begin
  r := security.reader_build_release_check_v1(c);
  if r->'large_jobs_not_compared' is null then raise exception 'large_jobs_not_compared missing'; end if;
  select count(distinct j.id) into n_ind from pipeline.d74_proved_candidates k join pipeline.reader_jobs j on j.id = k.stored_by_job and j.state = 'done' and j.reader_build = c
   where k.field = 'english' and k.created_at >= now() - make_interval(hours => security.pipeline_num_v1('reader.release_check_hours', 48)::integer)
     and j.items_total > security.pipeline_num_v1('d74.proof_chunk_pages', 25)::int;
  n_rep := coalesce((r->'large_jobs_not_compared'->>('english@' || c))::int, 0);
  if n_ind <> n_rep then raise exception 'english large-job count % differs from independent %', n_rep, n_ind; end if;
  raise exception 'CF-DBTEST-PASSED s2054 large jobs not compared %', r->'large_jobs_not_compared';
end $t$;
