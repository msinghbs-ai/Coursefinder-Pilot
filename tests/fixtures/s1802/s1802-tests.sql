-- CF-247 s1802 executed cases. Runs only inside a rolled-back rehearsal after 20261213242000.
create temp table s1802_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare v jsonb; cid uuid := gen_random_uuid(); ev uuid; p uuid := 'f34fae5e-b5b9-4c82-a6ca-44bf0803020e'; r jsonb; sha text := repeat('ab', 32);
begin
  insert into s1802_t values (1, 'a profile asking for the original file alone, with parsers [], passes the server check',
    coalesce(array_length(security.fc_scrape_profile_check_v1('{"formats": ["rawBase64"], "parsers": []}'::jsonb, 'original_file'), 1), 0) = 0,
    to_jsonb(security.fc_scrape_profile_check_v1('{"formats": ["rawBase64"], "parsers": []}'::jsonb, 'original_file')));
  insert into s1802_t values (2, 'rawBase64 beside another format, or a parser, is refused',
    array_to_string(security.fc_scrape_profile_check_v1('{"formats": ["rawBase64", "markdown"]}'::jsonb, 'p'), ' ') like '%asked for alone%'
    and array_to_string(security.fc_scrape_profile_check_v1('{"formats": ["rawBase64"], "parsers": ["pdf"]}'::jsonb, 'p'), ' ') like '%parsers is only []%'
    and array_to_string(security.fc_scrape_profile_check_v1('{"formats": ["screenshot"]}'::jsonb, 'p'), ' ') like '%screenshot alone%', '{}'::jsonb);
  -- a capture that asks for the original file: the row records it beside the page read
  insert into pipeline.ondemand_crawls (id, provider_id, mapping_version, reservation_key, include_paths, page_limit, page_url, page_read, page_format, state, reason, requested_via, firecrawl_job_id)
  values (cid, p, 0, 'ondemand-crawl:' || cid, '{}'::text[], 1, 'https://cdn.csu.edu.au/x/International-Admissions-Matrix.pdf', 'direct_first', 'original_file', 'running', 's1802 rehearsal', 'claude_session', 'page:' || cid || ':firecrawl');
  r := public.svc_ondemand_crawl_page_v1('page:' || cid || ':firecrawl', 'https://cdn.csu.edu.au/x/International-Admissions-Matrix.pdf',
         'layer2/AU/ondemand-crawl/' || p || '/' || cid || '/' || sha || '.pdf.gz', sha);
  ev := (r->>'evidence_id')::uuid;
  insert into s1802_t values (3, 'an original file stored as a PDF is evidence of mime application/pdf',
    (select e.mime_type from pipeline.evidence_artifacts e where e.id = ev) = 'application/pdf'
    and (select e.metadata->>'format' from pipeline.evidence_artifacts e where e.id = ev) = 'original_file', r);
  insert into s1802_t values (4, 'the usual reads are queued for it (pdf_tables and page_text_v1), or a refusal is logged',
    (select count(distinct m.route) from pipeline.reader_job_manifests m where m.items @> jsonb_build_array(jsonb_build_object('evidence_id', ev)) and m.route in ('pdf_tables', 'page_text_v1')) = 2
    or exists (select 1 from pipeline.admin_control_events a where a.area = 'ondemand_crawl' and a.action = 'reads_not_queued' and a.target = cid::text),
    jsonb_build_object('jobs', (select jsonb_agg(distinct m.route) from pipeline.reader_job_manifests m where m.items @> jsonb_build_array(jsonb_build_object('evidence_id', ev))),
                       'refused', (select a.detail from pipeline.admin_control_events a where a.area = 'ondemand_crawl' and a.target = cid::text limit 1)));
  begin perform security.ondemand_page_capture_v2(p, 'https://cdn.csu.edu.au/x.pdf', 's1802 rehearsal', 'claude_session', 'pdf_please', null);
    insert into s1802_t values (6, 'an unknown read is refused', false, '{}'::jsonb);
  exception when others then insert into s1802_t values (6, 'an unknown read is refused; original_file is named', sqlerrm like '%direct_first, firecrawl or original_file%', jsonb_build_object('error', sqlerrm)); end;
end $t$;
