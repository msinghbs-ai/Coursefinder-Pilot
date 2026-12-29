-- Guards: CF-247 s2241 Reader-EntryGridOnDemand (COORD-S1 release 352 §1). Run after the migration, then rolled back.
-- No university, address or course is named here: the sources are chosen read-only by query.
--   (A) a stored PDF entry source on its own site with no pdf_rows mapping is submitted to entry_tables_v1 while reading.entry_grid_reader_on is 1;
--       its queued dispatch body carries settings.grid with the switch on and the governed heading list equal to reading.entry_grid_headings;
--   (B) with the switch at 0 (changed here, rolled back) the same source is not submitted (no stored HTML copy among the sources), as before s2241;
--   (C) a stored HTML source is submitted as before, its dispatch carrying grid with the switch as set;
--   (D) the validator's qualified set, the D74 build key and the active jobs are unchanged.
-- Every dispatch is queued in this transaction only and rolled back with it (pg_net sends after commit), so nothing reaches the reader.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '110s';  -- fixed: below the Management API's answer limit

do $t$
declare
  v_pdf uuid; v_html uuid; v jsonb; v_body jsonb; v_q bigint; v_list jsonb := (select value from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'reading.entry_grid_headings');
  v_vmd5 text := security.pilot_write_validator_md5_v1(); v_bkey text := security.d74_build_key_v1(); v_cron bigint; v_jobs int;
begin
  select count(*) into v_cron from cron.job where active;
  if security.pipeline_num_v1('reading.entry_grid_reader_on', 0) < 1 then raise exception 's2241 setup: the aligned grid reader is off'; end if;
  -- (A)
  select s.id into v_pdf from pipeline.entry_matrix_sources s join pipeline.evidence_artifacts e on e.id = s.evidence_id
   where s.status <> 'inactive' and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$' and (e.mime_type ~* 'pdf' or e.storage_path ~* '\.pdf')
     and security.provider_page_host_v1(s.provider_id, s.url) = 'own'
     and not exists (select 1 from pipeline.aer_table_mappings m0 where m0.provider_id = s.provider_id and m0.state <> 'retired' and m0.mapping->>'shape' = 'pdf_rows')
   order by e.captured_at desc, s.id limit 1;
  if v_pdf is null then raise exception 's2241 setup: no stored PDF source without a pdf_rows mapping'; end if;
  select coalesce(max(id), 0) into v_q from net.http_request_queue;
  v := security.aer_container_submit_v1(array[v_pdf], 's2241 rolled-back (A)', 's2241-test');
  if jsonb_array_length(coalesce(v->'jobs', '[]'::jsonb)) <> 1 or (v->>'items')::int <> 1 then raise exception 's2241 (A): the stored PDF was not submitted: %', v; end if;
  select convert_from(q.body, 'utf8')::jsonb into v_body from net.http_request_queue q where q.id > v_q order by q.id desc limit 1;
  if v_body->>'route' is distinct from 'entry_tables_v1' or v_body->'settings'->'grid'->>'on' is distinct from 'true'
     or v_body->'settings'->'grid'->'headings' is distinct from v_list then
    raise exception 's2241 (A): the dispatch does not carry the grid settings: %', left((v_body->'settings'->'grid')::text, 300);
  end if;
  -- (B)
  update pipeline.platform_toolset_settings set value = to_jsonb(0) where toolset_key = 'pipeline' and key = 'reading.entry_grid_reader_on';
  v := security.aer_container_submit_v1(array[v_pdf], 's2241 rolled-back (B)', 's2241-test');
  if jsonb_array_length(coalesce(v->'jobs', '[]'::jsonb)) <> 0 then raise exception 's2241 (B): with the switch off the stored PDF was still submitted: %', v; end if;
  -- (C)
  select s.id into v_html from pipeline.entry_matrix_sources s join pipeline.evidence_artifacts e on e.id = s.evidence_id
   where s.status <> 'inactive' and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$' and coalesce(e.mime_type, '') !~* 'pdf' and e.storage_path !~* '\.pdf'
     and security.provider_page_host_v1(s.provider_id, s.url) = 'own'
   order by e.captured_at desc, s.id limit 1;
  if v_html is null then raise exception 's2241 setup: no stored HTML source'; end if;
  select coalesce(max(id), 0) into v_q from net.http_request_queue;
  v := security.aer_container_submit_v1(array[v_html], 's2241 rolled-back (C)', 's2241-test');
  if jsonb_array_length(coalesce(v->'jobs', '[]'::jsonb)) <> 1 then raise exception 's2241 (C): the stored HTML source was not submitted: %', v; end if;
  select convert_from(q.body, 'utf8')::jsonb into v_body from net.http_request_queue q where q.id > v_q order by q.id desc limit 1;
  if v_body->'settings'->'grid'->>'on' is distinct from 'false' then raise exception 's2241 (C): the HTML dispatch grid switch is not as set: %', v_body->'settings'->'grid'->>'on'; end if;
  -- (D)
  if security.pilot_write_validator_md5_v1() is distinct from v_vmd5 then raise exception 's2241 (D): the validator moved'; end if;
  if security.d74_build_key_v1() is distinct from v_bkey then raise exception 's2241 (D): the D74 build key moved'; end if;
  if (select count(*) from cron.job where active) <> v_cron then raise exception 's2241 (D): the active jobs moved'; end if;
  raise exception 'CF-DBTEST-PASSED s2241 entry grid on demand: A to D; PDF source % submitted with grid on and the heading list (% entries); off: not submitted; HTML source % submitted as before',
    v_pdf, jsonb_array_length(v_list), v_html;
end $t$;
