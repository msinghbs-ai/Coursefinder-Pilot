-- CF-247 s1775 executed cases. Runs only inside a rolled-back rehearsal after 20261213230100.
create temp table s1775_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare vu uuid; src uuid := 'a84c16f4-7ada-4319-b900-b0e07eacabcf'; r jsonb; bad text; ev uuid[];
begin
  select provider_id into vu from pipeline.entry_matrix_sources where id = src;
  r := security.aer_table_mapping_save_v1(vu, src, null, '{"shape":"pdf_rows","country":{"from":"section"},"level_header":"VU course","qualification_header":"Highest qualification","minimum_header":"Result","levels":[{"header_contains":"Bachelor","study_level":"Bachelor"},{"header_contains":"Diploma","study_level":"Diploma"}],"audience":"international"}'::jsonb, 's1775 rehearsal', 'S2-Build');
  insert into s1775_t values (1, 'a pdf_rows mapping saves as data', coalesce((r->>'saved')::boolean, false), r);
  begin
    perform security.aer_table_mapping_save_v1(vu, src, null, '{"shape":"pdf_rows","levels":[{"header_contains":"Bachelor","study_level":"Bachelor"}],"country":{"from":"column"}}'::jsonb, 's1775 rehearsal', 'S2-Build');
    bad := 'accepted';
  exception when others then bad := sqlerrm; end;
  insert into s1775_t values (2, 'a country column without its header is refused', bad like 'INVALID_INPUT: pdf_rows needs%', jsonb_build_object('error', bad));
  -- the submit's source filter as the migration writes it: the VU PDF is now chosen (its current mapping is pdf_rows); no job is submitted here
  select array_agg(distinct s.evidence_id) into ev from pipeline.entry_matrix_sources s join pipeline.evidence_artifacts e on e.id = s.evidence_id
   where s.id = src and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
     and ((coalesce(e.mime_type, '') !~* 'pdf' and e.storage_path !~* '\.pdf')
          or (select m0.mapping->>'shape' from pipeline.aer_table_mappings m0
               where m0.provider_id = s.provider_id and m0.state <> 'retired' and (m0.source_id = s.id or (m0.source_id is null and s.url like m0.url_like))
               order by (m0.source_id = s.id) desc nulls last, m0.version desc limit 1) = 'pdf_rows');
  insert into s1775_t values (3, 'the VU PDF passes the submit filter with a pdf_rows mapping', coalesce(cardinality(ev), 0) = 1, jsonb_build_object('evidence', ev));
  insert into s1775_t values (4, 'the submit function carries the PDF branch once', (select count(*) from regexp_matches(pg_get_functiondef('security.aer_container_submit_v1(uuid[],text,text)'::regprocedure), 's1775: a stored PDF', 'g')) = 1, '{}'::jsonb);
  insert into s1775_t values (5, 'md5', true, jsonb_build_object('save', md5(pg_get_functiondef('security.aer_table_mapping_save_v1(uuid,uuid,text,jsonb,text,text)'::regprocedure)),
    'submit', md5(pg_get_functiondef('security.aer_container_submit_v1(uuid[],text,text)'::regprocedure))));
end $t$;
