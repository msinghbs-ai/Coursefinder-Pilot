-- CF-247 s1802 (S2-Build, 8 Dec 2026; COORD-20261208-425, engine decision 16; Platform Admin 8 Dec 2026 07:39-07:40: "Firecrawl must fetch the
--   university's document straight to storage"): the engine defect that kept a pilot from capturing an original file as configuration.
--   No format profile could ask Firecrawl for the original file (formats markdown, rawHtml, html, links and screenshot only; no "parsers"), so every PDF
--   came back as text and the s1784 pdf_original rule held it.
--   1. A format profile may ask for rawBase64 (the original response body, Base64, content type in metadata.contentType), and only as its one format,
--      with parsers [] (a PDF as the file, not parsed: 1 credit flat). security.fc_scrape_profile_check_v1 makes the same check as the worker.
--   2. security.ondemand_page_capture_v2 accepts read 'original_file'. The crawl row records it in pipeline.ondemand_crawls.page_format (new column;
--      the page_read check is kept, as no constraint is dropped by a migration); the worker is told the document size cap (entry.pdf_max_bytes).
--   3. public.svc_ondemand_crawl_page_v1: an original-file capture stored as a PDF (its sha-named .pdf.gz) is evidence of mime application/pdf; the usual
--      reads are queued for it (pdf_tables and page_text_v1 for a PDF, page_text_v1 for a page) through public.svc_ondemand_submit_v1.
--   The worker (ondemand-crawl v1.10.0) reads directly first ($0, robots.txt respected, the provider's hosts, the size cap) and asks Firecrawl only when
--   the direct read fails; a challenge page is never accepted. No consumer API object is touched (G3).
-- Replaces: security.fc_scrape_profile_check_v1 (0f698d93…), security.ondemand_page_capture_v2 (2e3d6991…) and public.svc_ondemand_crawl_page_v1
--   (1d5965ed…), each by exact replacements of the lines named above.
-- Retires: nothing.
-- New: column pipeline.ondemand_crawls.page_format. Not a scheduled job (G1: no catalogue row). Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.fc_scrape_profile_check_v1(jsonb,text)'::regprocedure)) not like '0f698d93%' then raise exception 's1802 pre-check: fc_scrape_profile_check_v1'; end if;
  if md5(pg_get_functiondef('security.ondemand_page_capture_v2(uuid,text,text,text,text,text)'::regprocedure)) not like '2e3d6991%' then raise exception 's1802 pre-check: ondemand_page_capture_v2'; end if;
  if md5(pg_get_functiondef('public.svc_ondemand_crawl_page_v1(text,text,text,text)'::regprocedure)) not like '1d5965ed%' then raise exception 's1802 pre-check: svc_ondemand_crawl_page_v1'; end if;
end $pre$;

alter table pipeline.ondemand_crawls add column if not exists page_format text check (page_format is null or page_format = 'original_file');
comment on column pipeline.ondemand_crawls.page_format is 'CF-247 s1802: original_file when the capture asked for the university''s document itself (direct read first, then Firecrawl rawBase64); null for a page read.';

-- 1. the server's profile check, as the worker's
do $p$
declare d text := pg_get_functiondef('security.fc_scrape_profile_check_v1(jsonb,text)'::regprocedure); k int; o text; n text;
  pairs text[][] := array[
    array[$o$v_formats text[] := array['markdown', 'rawHtml', 'html', 'links', 'screenshot'];$o$,
          $n$v_formats text[] := array['markdown', 'rawHtml', 'html', 'links', 'screenshot', 'rawBase64'];  -- s1802: rawBase64, the original file, alone$n$],
    array[$o$'actions', 'screenshotFullPage', 'crawl'];$o$, $n$'actions', 'screenshotFullPage', 'crawl', 'parsers'];$n$],
    array[$o$' is never sent (only markdown, rawHtml, html, links, screenshot)');$o$, $n$' is never sent (only markdown, rawHtml, html, links, screenshot, rawBase64)');$n$],
    array[$o$    if not exists (select 1 from jsonb_array_elements_text(p->'formats') x where x in ('markdown', 'rawHtml', 'html', 'links')) then$o$,
          $n$    if p->'formats' ? 'rawBase64' then  -- s1802: the original file is asked for alone
      if jsonb_array_length(p->'formats') > 1 then e := e || (p_name || ': rawBase64 (the original file) is asked for alone'); end if;
    elsif not exists (select 1 from jsonb_array_elements_text(p->'formats') x where x in ('markdown', 'rawHtml', 'html', 'links')) then$n$],
    array[$o$  if p ? 'onlyMainContent' and jsonb_typeof(p->'onlyMainContent') <> 'boolean' then$o$,
          $n$  if p ? 'parsers' and p->'parsers' is distinct from '[]'::jsonb then e := e || (p_name || ': parsers is only [] (a PDF returned as the file, not parsed)'); end if;  -- s1802
  if p ? 'onlyMainContent' and jsonb_typeof(p->'onlyMainContent') <> 'boolean' then$n$]];
begin
  for i in 1 .. array_length(pairs, 1) loop
    o := pairs[i][1]; n := pairs[i][2];
    k := (length(d) - length(replace(d, o, ''))) / length(o);
    if k <> 1 then raise exception 's1802: profile check anchor % found % times', i, k; end if;
    d := replace(d, o, n);
  end loop;
  execute d;
end $p$;

-- 2. a capture may ask for the original file
do $p$
declare d text := pg_get_functiondef('security.ondemand_page_capture_v2(uuid,text,text,text,text,text)'::regprocedure); k int; o text; n text;
  pairs text[][] := array[
    array[$o$  if coalesce(p_read, '') not in ('direct_first', 'firecrawl') then raise exception 'INVALID_INPUT: read is direct_first or firecrawl' using errcode = '22023'; end if;$o$,
          $n$  -- s1802: original_file asks for the university's document itself (direct read first, then Firecrawl rawBase64)
  if coalesce(p_read, '') not in ('direct_first', 'firecrawl', 'original_file') then raise exception 'INVALID_INPUT: read is direct_first, firecrawl or original_file' using errcode = '22023'; end if;$n$],
    array[$o$page_read, state, refused, reason, requested_via, finished_at, request_cookie)$o$,
          $n$page_read, state, refused, reason, requested_via, finished_at, request_cookie, page_format)$n$],
    array[$o$'{}'::text[], 1, v_url, p_read,$o$, $n$'{}'::text[], 1, v_url, case when p_read = 'original_file' then 'direct_first' else p_read end,$n$],
    array[$o$case when v_why is not null then now() end, p_cookie);$o$, $n$case when v_why is not null then now() end, p_cookie, case when p_read = 'original_file' then 'original_file' end);$n$],
    array[$o$case when p_cookie is not null then jsonb_build_object('cookie', p_cookie) else '{}'::jsonb end);$o$,
          $n$case when p_cookie is not null then jsonb_build_object('cookie', p_cookie) else '{}'::jsonb end
   || case when p_read = 'original_file' then jsonb_build_object('document_max_bytes', security.pipeline_num_v1('entry.pdf_max_bytes', 0)::int) else '{}'::jsonb end);$n$]];
begin
  for i in 1 .. array_length(pairs, 1) loop
    o := pairs[i][1]; n := pairs[i][2];
    k := (length(d) - length(replace(d, o, ''))) / length(o);
    if k <> 1 then raise exception 's1802: capture anchor % found % times', i, k; end if;
    d := replace(d, o, n);
  end loop;
  execute d;
end $p$;

-- 3. an original file is stored as itself and read as usual
do $p$
declare d text := pg_get_functiondef('public.svc_ondemand_crawl_page_v1(text,text,text,text)'::regprocedure); k int; o text; n text;
  pairs text[][] := array[
    array[$o$case when r.requested_via='provider_small' and p_job like '%:direct'$o$,
          $n$case when (r.requested_via='provider_small' and p_job like '%:direct' or r.page_format = 'original_file')  -- s1802$n$],
    array[$o$'requested_via', r.requested_via))$o$, $n$'requested_via', r.requested_via, 'format', r.page_format))$n$],
    array[$o$    update pipeline.ondemand_crawls set pages_stored = pages_stored + 1 where id = r.id;$o$,
          $n$    update pipeline.ondemand_crawls set pages_stored = pages_stored + 1 where id = r.id;
    -- s1802: an original file gets the usual reads (PDF tables and page text for a PDF; page text for a page); a refused submission is logged
    if r.page_format = 'original_file' and v_ev is not null then
      begin
        perform public.svc_ondemand_submit_v1(r.provider_id, x.route, array[v_ev], null, null, null, 'original file capture ' || r.id::text, null, null)
          from unnest(case when p_storage_path like '%.pdf.gz' then array['pdf_tables', 'page_text_v1'] else array['page_text_v1'] end) x(route);
      exception when others then
        insert into pipeline.admin_control_events (area, action, target, detail)
        values ('ondemand_crawl', 'reads_not_queued', r.id::text, jsonb_build_object('evidence_id', v_ev, 'error', left(sqlerrm, 300), 'change_ref', 'CF-247 s1802'));
      end;
    end if;$n$]];
begin
  for i in 1 .. array_length(pairs, 1) loop
    o := pairs[i][1]; n := pairs[i][2];
    k := (length(d) - length(replace(d, o, ''))) / length(o);
    if k <> 1 then raise exception 's1802: page record anchor % found % times', i, k; end if;
    d := replace(d, o, n);
  end loop;
  execute d;
end $p$;
