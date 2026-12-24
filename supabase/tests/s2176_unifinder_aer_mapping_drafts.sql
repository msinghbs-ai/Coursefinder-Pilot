-- CF-247 s2176 (COORD-S1 release 168 item 2): UniFinder entry mapping drafts, rolled back. The university, its entry source page and the quote are
-- picked at run time from live rows (an entry source, not superseded, own site, with a page text reading on its stored bytes). The mapping used is a
-- generic shape example, not a catalogue value. No university, address, country, minimum or year is written here.
--   (1) the bundle of an entry run lists its entry source with the mapping the container reads it by today;
--   (2) an answer with four aer_mapping_proposals keeps one draft (a run page, a shape save_v1 accepts, a quote printed on that page) and refuses
--       three (bad shape, quote not printed, a page that is not the run's), and writes no pipeline.aer_table_mappings row;
--   (3) the run ends draft_saved with the count;
--   (4) a COORD session promotes the draft: one trial mapping saved through aer_table_mapping_save_v1 for that source, the draft promoted with its
--       mapping id; a second decision is refused;
--   (5) the service role cannot decide a draft.
-- Ends with CF-DBTEST-PASSED. Everything is rolled back (scripts/ci/db-test.sh). No temporary objects.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare c record; v_text text; v_quote text; v_run bigint; r jsonb; v_maps_before int; v_draft uuid; v_other uuid; v_seen jsonb; v_set jsonb;
begin
  select s.id sid, s.provider_id pid, s.evidence_id ev into c
    from pipeline.entry_matrix_sources s join pipeline.evidence_artifacts e on e.id = s.evidence_id
    join catalogue.providers p on p.id = s.provider_id and p.lifecycle_status = 'active'
   where s.status <> 'inactive' and e.storage_path is not null
     and exists (select 1 from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'page_text_v1' and x.status = 'ok'
                  and x.evidence_sha256 is not distinct from e.content_hash and length(x.output->>'text') > 400)
     and not exists (select 1 from pipeline.unifinder_runs u where u.anchor_evidence_id = e.id and u.state in ('submitting', 'submitted'))
     and security.provider_page_host_v1(s.provider_id, s.url) = 'own'
   order by s.provider_id, s.id limit 1;
  if c.sid is null then raise exception 'test setup: no entry source page with page text'; end if;
  select t.output->>'text' into v_text from pipeline.reader_job_results t join pipeline.evidence_artifacts e on e.id = t.evidence_id
   where t.evidence_id = c.ev and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 is not distinct from e.content_hash order by t.recorded_at desc limit 1;
  v_quote := array_to_string((regexp_split_to_array(btrim(regexp_replace(substr(v_text, 100, 500), '\s+', ' ', 'g')), ' '))[3:9], ' ');
  if not security.gdam_printed_v1(v_text, v_quote) then raise exception 'test setup: the picked words are not printed: %', v_quote; end if;
  select e.id into v_other from pipeline.evidence_artifacts e where e.id <> c.ev and e.storage_path is not null order by e.captured_at desc limit 1;
  insert into pipeline.unifinder_runs (provider_id, field, anchor_evidence_id, pages, sample, state)
  values (c.pid, 'entry', c.ev, jsonb_build_array(c.ev), '{"make_up": "s2176 test"}'::jsonb, 'submitted') returning id into v_run;
  -- (1)
  v_set := security.unifinder_settings_v1(array[c.ev])->'unifinder_by_evidence'->(c.ev::text);
  if not exists (select 1 from jsonb_array_elements(v_set->'entry_sources') x where x->>'source_id' = c.sid::text and x->>'evidence_id' = c.ev::text) then
    raise exception 's2176 (1): the bundle does not list the entry source: %', v_set->'entry_sources'; end if;
  -- (2)
  select count(*) into v_maps_before from pipeline.aer_table_mappings where provider_id = c.pid;
  r := security.unifinder_record_v1(c.ev, 'ok', jsonb_build_object('cost', 0, 'prompt_version', 0, 'answer', jsonb_build_object('aer_mapping_proposals', jsonb_build_array(
         jsonb_build_object('evidence_id', c.ev, 'quote', v_quote, 'mapping', '{"shape": "label_by_level", "levels": [{"header_contains": "Level", "study_level": "undergraduate"}]}'::jsonb),
         jsonb_build_object('evidence_id', c.ev, 'quote', v_quote, 'mapping', '{"shape": "not_a_shape"}'::jsonb),
         jsonb_build_object('evidence_id', c.ev, 'quote', 's2176 words that this page does not print anywhere', 'mapping', '{"shape": "label_by_level", "levels": []}'::jsonb),
         jsonb_build_object('evidence_id', v_other, 'quote', v_quote, 'mapping', '{"shape": "label_by_level", "levels": []}'::jsonb))))), null);
  if r->>'state' <> 'draft_saved' or (r->>'aer_mapping_drafts')::int <> 1 then raise exception 's2176 (2): %', r; end if;
  if (select count(*) from pipeline.aer_table_mappings where provider_id = c.pid) <> v_maps_before then raise exception 's2176 (2): a mapping row was written by the run'; end if;
  select d.id into v_draft from pipeline.aer_mapping_drafts d where d.unifinder_run_id = v_run and d.source_id = c.sid and d.state = 'draft' and d.quote = v_quote;
  if v_draft is null or (select count(*) from pipeline.aer_mapping_drafts where unifinder_run_id = v_run) <> 1 then raise exception 's2176 (2): drafts kept are wrong'; end if;
  -- (3)
  if (select jsonb_array_length(u.result->'refused_parts') from pipeline.unifinder_runs u where u.id = v_run) <> 3
     or (select u.state from pipeline.unifinder_runs u where u.id = v_run) <> 'draft_saved' then
    raise exception 's2176 (3): %', (select u.result from pipeline.unifinder_runs u where u.id = v_run); end if;
  -- (5) (before the promotion, so the draft is still open)
  begin
    perform set_config('request.jwt.claims', '{"role": "service_role"}', true);
    perform set_config('request.jwt.claim.role', 'service_role', true);
    perform security.aer_mapping_draft_decide_v1(v_draft, 'promote', 's2176 self-approval attempt');
    raise exception 's2176 (5): the service role decided a draft';
  exception when sqlstate '42501' then null;
  end;
  perform set_config('request.jwt.claims', '', true);
  perform set_config('request.jwt.claim.role', '', true);
  -- (4)
  r := security.aer_mapping_draft_decide_v1(v_draft, 'promote', 's2176 rolled-back test');
  if not exists (select 1 from pipeline.aer_table_mappings m join pipeline.aer_mapping_drafts d on d.mapping_id = m.id
                  where d.id = v_draft and d.state = 'promoted' and m.source_id = c.sid and m.state = 'trial' and m.mapping->>'reader' = 'aer-table-map-v1') then
    raise exception 's2176 (4): the promotion did not save a trial mapping: %', r; end if;
  begin
    perform security.aer_mapping_draft_decide_v1(v_draft, 'refuse', 's2176 second decision');
    raise exception 's2176 (4): a second decision was taken';
  exception when sqlstate '22023' then if position('already promoted' in sqlerrm) = 0 then raise exception 's2176 (4) second: %', sqlerrm; end if;
  end;
  v_seen := jsonb_build_object('provider', c.pid, 'source', c.sid, 'run', v_run, 'draft', v_draft, 'mapping', r->'mapping',
                               'refused', (select u.result->'refused_parts' from pipeline.unifinder_runs u where u.id = v_run));
  raise exception 'CF-DBTEST-PASSED s2176_unifinder_aer_mapping_drafts %', v_seen;
end $t$;
