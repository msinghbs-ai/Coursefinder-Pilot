-- Guards: CF-247 s2273 Capture-SpreadsheetAndChoice (COORD-S1 release 441 section 2). Run after its migration in one transaction, then rolled back. Invented addresses.
--   (A) an original file recorded at the spreadsheet path has the spreadsheet type and queues no page text read; (B) a PDF and a page are recorded as before;
--   (C) the spreadsheet type needs an original_file capture and the exact path; (D) a page view choice is checked. Ends with CF-DBTEST-PASSED. No temporary objects.
set local statement_timeout = '60s';  -- fixed: below the Management API's answer limit
do $t$
declare p uuid; cid uuid; ev uuid; r jsonb; q record; v_job text; v_mime text; v_reads int; v_rec int := 0; v_steps int := 0; sha text := repeat('ab', 32);
begin
  select x.id into p from catalogue.providers x order by x.id limit 1;
  for q in select * from (values
      ('a spreadsheet', 'original_file', 'xlsx', true, 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', false),
      ('a PDF', 'original_file', 'pdf', true, 'application/pdf', true),
      ('a page', 'original_file', 'html', true, 'text/html', true),
      ('the ending on a page capture', null, 'xlsx', true, 'text/html', false),
      ('the ending on another path', 'original_file', 'xlsx', false, 'text/html', false)) v(n, fmt, ext, own, want, reads) loop
    cid := gen_random_uuid(); v_job := 'page:' || cid || ':direct';
    insert into pipeline.ondemand_crawls (id, provider_id, mapping_version, reservation_key, include_paths, page_limit, page_url, page_read, page_format, state, reason, requested_via, firecrawl_job_id)
    values (cid, p, 0, 'ondemand-crawl:' || cid, '{}'::text[], 1, 'https://s2273-test.invalid/' || cid, 'direct_first', q.fmt, 'running', 's2273 rolled-back proof', 'claude_session', v_job);
    r := public.svc_ondemand_crawl_page_v1(v_job, 'https://s2273-test.invalid/' || cid,
           'layer2/AU/ondemand-crawl/' || p || '/' || case when q.own then cid else p end || '/' || sha || '.' || q.ext || '.gz', sha);
    ev := (r->>'evidence_id')::uuid;
    select e.mime_type into v_mime from pipeline.evidence_artifacts e where e.id = ev;
    if v_mime is distinct from q.want then raise exception 's2273 (A to C): % is recorded as %', q.n, v_mime; end if;
    select count(*) into v_reads from pipeline.reader_job_manifests m where m.items @> jsonb_build_array(jsonb_build_object('evidence_id', ev));
    v_reads := v_reads + (select count(*) from pipeline.admin_control_events a where a.area = 'ondemand_crawl' and a.action = 'reads_not_queued' and a.target = cid::text);
    if (v_reads > 0) is distinct from q.reads then raise exception 's2273 (A, B): % has % reads queued or refused', q.n, v_reads; end if;
    v_rec := v_rec + 1;
  end loop;
  for q in select * from (values
      ('a choice and a wait', '[{"type":"choose","selector":"#c","value":"one"},{"type":"wait","milliseconds":500}]', true),
      ('click, wait and scroll as before', '[{"type":"click","selector":"#a"},{"type":"wait","selector":"#b"},{"type":"scroll"}]', true),
      ('no wait after it', '[{"type":"choose","selector":"#c","value":"one"}]', false),
      ('no value', '[{"type":"choose","selector":"#c"},{"type":"wait","milliseconds":500}]', false),
      ('markup in the value', '[{"type":"choose","selector":"#c","value":"<b>"},{"type":"wait","milliseconds":500}]', false),
      ('a script', '[{"type":"executeJavascript","script":"x"},{"type":"wait","milliseconds":500}]', false),
      ('typing', '[{"type":"write","text":"x"}]', false)) v(n, j, ok) loop
    if (security.page_view_actions_check_v1(q.j::jsonb) is null) is distinct from q.ok then raise exception 's2273 (D): % is answered %', q.n, security.page_view_actions_check_v1(q.j::jsonb); end if;
    v_steps := v_steps + 1;
  end loop;
  raise exception 'CF-DBTEST-PASSED s2273: % captures recorded with their own type and reads; % page view step lists answered as expected', v_rec, v_steps;
end $t$;
