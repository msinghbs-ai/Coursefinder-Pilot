-- CF-247 s2273 Capture-SpreadsheetAndChoice (named and approved by COORD-S1 under item 2 of 26 Dec 2026, release 441 section 2; author lane S1-Build-3;
-- S1-Build numbers, merges and deploys). Generic engine: no country, university, address or file name.
--   (a) A capture with read original_file stored a PDF or a web page and refused a spreadsheet, although the file had been read. The edge function ondemand-crawl
--   (v1.15.0) now stores a spreadsheet as the file itself, known by its own bytes, under the same size limit (entry.pdf_max_bytes), own-site and robots checks.
--   This migration: public.svc_ondemand_crawl_page_v1 records such a file with its own type, and queues no page text read for it (it is read by its source's
--   mapping, shape json_rows, s2272). Pages and PDFs are recorded as before.
--   (b) A declared page view may choose one option of a list box, beside click, wait and scroll: step type choose with selector and value, both from
--   configuration, followed by a wait. security.page_view_actions_check_v1 accepts that step. The edge function sends its own fixed script and stores nothing
--   unless the choice reports back. Nothing is typed, pressed or submitted; robots.txt is read first, as for every capture.
-- Consumer API: untouched (G3): the function is a service-role writer. No table, job, schedule or setting. Nothing dropped or deleted. No temporary objects.
-- Replaces: public.svc_ondemand_crawl_page_v1, security.page_view_actions_check_v1 (two places each, edited in place; every other line is the live definition)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2273-capture-spreadsheet-contract.spec.mjs; rolled-back database test supabase/tests/s2273_capture_spreadsheet.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_ondemand_crawl_page_v1(text,text,text,text)'::regprocedure) is distinct from 'cb277b97be1169fe702d1de9a8e91c39' then
    raise exception 's2273 pre-flight: public.svc_ondemand_crawl_page_v1 is not the live definition this change edits'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.page_view_actions_check_v1(jsonb)'::regprocedure) is distinct from '05bae3d7a756cf557b49a5a1b0ae88c5' then
    raise exception 's2273 pre-flight: security.page_view_actions_check_v1 is not the live definition this change edits'; end if;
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
  d := pg_get_functiondef('security.page_view_actions_check_v1(jsonb)'::regprocedure);
  a := $a$    else
      return 'page_view.actions: only click, wait and scroll steps (nothing is typed, pressed or submitted)';$a$;
  b := $b$    elsif a->>'type' = 'choose' then  -- s2273: one option of one list box, by its own value
      if exists (select 1 from jsonb_object_keys(a) k where k not in ('type', 'selector', 'value')) or coalesce(a->>'selector', '') !~ v_sel
         or jsonb_typeof(a->'value') is distinct from 'string' or a->>'value' !~ '^[^[:cntrl:]<>]{1,120}$' then
        return 'page_view.actions: a choice names one CSS selector (the list box) and the value of one option';
      end if;
    else
      return 'page_view.actions: only click, wait, scroll and choose steps (nothing is typed, pressed or submitted)';$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2273: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$  end loop;
  return null;$a$;
  b := $b$  end loop;
  if exists (select 1 from jsonb_array_elements(p_actions) with ordinality x(s, n) where x.s->>'type' = 'choose' and p_actions->(x.n::int)->>'type' is distinct from 'wait') then
    return 'page_view.actions: a wait follows each choice, so the page has redrawn before it is read';
  end if;
  return null;$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2273: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'public.svc_ondemand_crawl_page_v1(text,text,text,text)'::regprocedure) is distinct from 'cf65ebab1aa4c8a8e0bfc2bca48c064d' then
    raise exception 's2273 read-back: public.svc_ondemand_crawl_page_v1 is not the definition of this change'; end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.page_view_actions_check_v1(jsonb)'::regprocedure) is distinct from '04c5dbca0b35f94309cbc9002e29dc5a' then
    raise exception 's2273 read-back: security.page_view_actions_check_v1 is not the definition of this change'; end if;
end $post$;
