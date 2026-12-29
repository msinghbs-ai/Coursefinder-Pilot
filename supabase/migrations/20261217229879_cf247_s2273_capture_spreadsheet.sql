-- CF-247 s2273 Capture-Spreadsheet (part (a) of Capture-SpreadsheetAndChoice, named and approved by COORD-S1 under item 2 of 26 Dec 2026, release 441 section 2;
-- part (b), a list box step, was taken out by release 447 section 4; author lane S1-Build-3;
-- S1-Build numbers, merges and deploys). Generic engine: no country, university, address or file name.
--   A capture with read original_file stored a PDF or a web page and refused a spreadsheet, although the file had been read. The edge function ondemand-crawl
--   (v1.15.0) now stores a spreadsheet as the file itself, known by its own bytes, under the same size limit (entry.pdf_max_bytes), own-site and robots checks.
--   This migration: public.svc_ondemand_crawl_page_v1 records such a file with its own type, and queues no page text read for it (it is read by its source's
--   mapping, shape json_rows, s2272). Pages and PDFs are recorded as before.
-- Consumer API: untouched (G3): the function is a service-role writer. No table, job, schedule or setting. Nothing dropped or deleted. No temporary objects.
-- Replaces: public.svc_ondemand_crawl_page_v1 (two places, edited in place; every other line is the live definition)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2273-capture-spreadsheet-contract.spec.mjs; rolled-back database test supabase/tests/s2273_capture_spreadsheet.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_ondemand_crawl_page_v1(text,text,text,text)'::regprocedure) is distinct from 'cb277b97be1169fe702d1de9a8e91c39' then
    raise exception 's2273 pre-flight: public.svc_ondemand_crawl_page_v1 is not the live definition this change edits'; end if;
end $pre$;

do $edit$
declare d text := pg_get_functiondef('public.svc_ondemand_crawl_page_v1(text,text,text,text)'::regprocedure); a text; b text;
begin
  a := $a$||'/'||lower(p_sha256)||'.pdf.gz'
       then 'application/pdf' else 'text/html' end,$a$;
  b := $b$||'/'||lower(p_sha256)||'.pdf.gz'
       then 'application/pdf'
       -- s2273: a spreadsheet stored by an original_file capture, at exactly the path the capture writes
       when r.page_format = 'original_file' and p_storage_path = 'layer2/AU/ondemand-crawl/' || r.provider_id || '/' || r.id || '/' || lower(p_sha256) || '.xlsx.gz'
       then 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' else 'text/html' end,$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2273: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$    if r.page_format = 'original_file' and v_ev is not null then$a$;
  b := $b$    if r.page_format = 'original_file' and v_ev is not null and p_storage_path not like '%.xlsx.gz' then  -- s2273: a spreadsheet has no page text; its source's mapping reads it$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2273: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_ondemand_crawl_page_v1(text,text,text,text)'::regprocedure) is distinct from 'cf65ebab1aa4c8a8e0bfc2bca48c064d' then
    raise exception 's2273 read-back: public.svc_ondemand_crawl_page_v1 is not the definition of this change'; end if;
end $post$;
