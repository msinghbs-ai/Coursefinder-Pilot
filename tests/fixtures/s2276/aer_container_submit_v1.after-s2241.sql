-- CF-247 s2276 fixture: security.aer_container_submit_v1 as read live on 30 Dec 2026 (md5 22a889bb) with the two edits of s2241. A scratch database only.
CREATE OR REPLACE FUNCTION security.aer_container_submit_v1(p_source_ids uuid[], p_reason text, p_by text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare g record; v_gset jsonb; v_ev uuid[]; v_maps jsonb; v_settings jsonb; v_ver text; v_job uuid; v_quals jsonb; v_provs uuid[]; v_max int; v_jobs jsonb := '[]'::jsonb; v_chunk uuid[]; i int := 1;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'PIM Admin or the service required' using errcode = '42501';
  end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required'; end if;
  select array_agg(distinct s.evidence_id), array_agg(distinct s.provider_id) into v_ev, v_provs
    from pipeline.entry_matrix_sources s join pipeline.evidence_artifacts e on e.id = s.evidence_id
   where s.id = any (coalesce(p_source_ids, '{}'::uuid[])) and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
     and ((coalesce(e.mime_type, '') !~* 'pdf' and e.storage_path !~* '\.pdf')
          -- s2241 Reader-EntryGridOnDemand: or any stored PDF while the aligned grid reader is on (the container proves the grid or holds the PDF)
          or security.pipeline_num_v1('reading.entry_grid_reader_on', 0) >= 1
          -- s1775: a stored PDF is submitted when the source's current mapping (as chosen below) reads PDFs (pdf_rows)
          or (select m0.mapping->>'shape' from pipeline.aer_table_mappings m0
               where m0.provider_id = s.provider_id and m0.state <> 'retired' and (m0.source_id = s.id or (m0.source_id is null and s.url like m0.url_like))
               order by (m0.source_id = s.id) desc nulls last, m0.version desc limit 1) = 'pdf_rows');
  if coalesce(cardinality(v_ev), 0) = 0 then return jsonb_build_object('jobs', '[]'::jsonb, 'items', 0, 'note', 'no stored HTML copy among the sources'); end if;
  -- each source's newest mapping that is not retired: by its source, else by an address pattern of its provider
  select coalesce(jsonb_object_agg(s.evidence_id::text, jsonb_build_object('mapping', m.mapping, 'version', m.provider_id::text || ':v' || m.version,
                                                                        'provider_country', k.iso_alpha2)), '{}'::jsonb)
    into v_maps
    from pipeline.entry_matrix_sources s
    join catalogue.providers p on p.id = s.provider_id left join ref.countries k on k.id = p.country_id
    cross join lateral (select m0.* from pipeline.aer_table_mappings m0
                         where m0.provider_id = s.provider_id and m0.state <> 'retired' and (m0.source_id = s.id or (m0.source_id is null and s.url like m0.url_like))
                         order by (m0.source_id = s.id) desc nulls last, m0.version desc limit 1) m
   where s.evidence_id = any (v_ev) and s.id = any (p_source_ids);
  v_quals := public.svc_aer_qualifications_v1();
  v_settings := jsonb_build_object(
    'refs', public.svc_entry_country_refs_v1(),
    'quals', case when coalesce((v_quals->>'on')::boolean, false) then coalesce(v_quals->'qualifications', '[]'::jsonb) else '[]'::jsonb end,
    'aliases', case when security.pipeline_num_v1('reading.entry_country_aliases_on', 0) >= 1 then coalesce(security.toolset_setting('pipeline', 'reading.entry_country_aliases'), '{}'::jsonb) else '{}'::jsonb end,
    'opts', jsonb_build_object('minRows', security.pipeline_num_v1('reading.entry_html_table_min_rows', 5)),
    -- gold1-fix item 10: the entry minimum and grade-scale patterns are global reader rules, carried by the job's settings snapshot
    'minimum_patterns', coalesce(security.reader_rule_v1(null, 'aer', 'minimum_patterns', null), '[]'::jsonb),
    'grade_scale_patterns', coalesce(security.reader_rule_v1(null, 'aer', 'grade_scale_patterns', null), '[]'::jsonb),
    -- s2241: the aligned grid reader's switch and governed heading list, the same settings the edge entry-matrix job reads
    'grid', jsonb_build_object('on', security.pipeline_num_v1('reading.entry_grid_reader_on', 0) >= 1,
                               'headings', coalesce(security.toolset_setting('pipeline', 'reading.entry_grid_headings'), '[]'::jsonb)),
    'mappings_by_evidence', v_maps);
  v_ver := 'entry-tables-v1@' || left(md5(v_maps::text), 8);  -- the mapping set is part of the result identity
  v_max := least(security.pipeline_num_v1('aer_container.job_items_max', 500), security.pipeline_num_v1('cloudflare_reader.job_items_max', 2000))::int;
  -- v7.2 close item 5: each source's own entry minimum and grade-scale rules (its provider, then its country, then global; security.reader_rule_v1);
  -- one job set per rule set, so every stored page is read with its own university's rules (the job snapshot carries the group's values)
  for g in
    select x.mp, x.gp, array_agg(x.ev order by x.ev) evs
      from (select s.ev, coalesce(security.reader_rule_v1(s.pid, 'aer', 'minimum_patterns', null), '[]'::jsonb) mp,
                   coalesce(security.reader_rule_v1(s.pid, 'aer', 'grade_scale_patterns', null), '[]'::jsonb) gp
              from (select distinct on (s0.evidence_id) s0.evidence_id ev, s0.provider_id pid from pipeline.entry_matrix_sources s0
                     where s0.id = any (p_source_ids) and s0.evidence_id = any (v_ev) order by s0.evidence_id, s0.provider_id) s) x
     group by x.mp, x.gp
  loop
    v_gset := v_settings || jsonb_build_object('minimum_patterns', g.mp, 'grade_scale_patterns', g.gp);
    i := 1;
    while i <= cardinality(g.evs) loop
      v_chunk := g.evs[i : i + v_max - 1]; v_job := gen_random_uuid();
      insert into pipeline.reader_submissions (job_id, provider_ids, route, pilot_tag, items, reader_version, requested_by, reason)
      values (v_job, v_provs, 'entry_tables_v1', 'aer-entry-tables', cardinality(v_chunk), v_ver, coalesce(p_by, current_user), p_reason);
      perform pipeline.svc_pilot_submit_nonce('ondemand-reader-callback', jsonb_build_object('action', 'dispatch', 'job_id', v_job, 'route', 'entry_tables_v1',
        'evidence_ids', to_jsonb(v_chunk), 'settings', v_gset, 'reader_version', v_ver, 'requested_by', coalesce(p_by, 'aer-container'), 'reason', p_reason));
      v_jobs := v_jobs || to_jsonb(v_job); i := i + v_max;
    end loop;
  end loop;
  return jsonb_build_object('jobs', v_jobs, 'items', cardinality(v_ev), 'reader_version', v_ver, 'mapped', (select count(*) from jsonb_object_keys(v_maps)),
                            'status', 'select public.svc_ondemand_jobs_v1(<job id>)');
end $function$
