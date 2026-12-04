-- CF-247 s1628 (S2-Build, 5 Dec 2026; COORD-20261205-067 (2a)): the page_text_v1 reader route, no AI.
--   For any stored evidence id, the reader container returns the prepared page text (ondemand.ts prepareText), the page title, the h1 to h3 headings,
--   every same-host link (address and anchor text) and the printed CRICOS course codes (supabase/functions/coverage-sweep/page-text.ts, route
--   /page-text-v1). Results land in pipeline.reader_job_results like every route and are read through pipeline.reader_job_item_results.
--   Why: S4-Scholarships cannot read its 290 stored pages (gzip in storage, no SQL path); Descriptions and English need passages; the link pass needs
--   the links on listing and search pages (it replaces the fields_v1 link-extraction ask, COORD-20261205-061 (4)).
--   (a) public.svc_ondemand_submit_v1 accepts the route for any stored evidence (no course needed) and puts the text options in the job's settings
--       (settings.page_text.max_chars from the new setting page_text.max_chars).
--   (b) security.reader_job_open_v2 accepts the route.
--   Not here: pipeline.reader_jobs.reader_jobs_route_check gains page_text_v1 through the Platform Admin's paste file
--   PASTE-20261205-s1628-page-text-route.sql (an applied migration never drops a constraint); the container route ships with the next reader
--   container build, whose deployment is a separate decision (PR-F, intended build). Until both, a page_text_v1 submission cannot run.
-- Replaces: public.svc_ondemand_submit_v1 (md5 24176f20…) and security.reader_job_open_v2 (md5 1d88ab2d…), in place: exact replacements, each found once.
-- Retires: no reader route for a stored page's text and links; the fields_v1 link-extraction option (never built).
-- No cron or job. One setting. Nothing dropped or deleted. Consumer APIs untouched.

do $pre$
begin
  if md5(pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure)) <> '24176f20a32fb39ab51cda9a8ddf788f' then
    raise exception 's1628 pre-check: public.svc_ondemand_submit_v1'; end if;
  if md5(pg_get_functiondef('security.reader_job_open_v2(uuid,text,integer,text,text,text,text)'::regprocedure)) <> '1d88ab2d781977470ed187129e23c460' then
    raise exception 's1628 pre-check: security.reader_job_open_v2'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'page_text.max_chars', 'Page text reader: characters returned a page', 'The page_text_v1 reader returns at most this many characters of a stored page''s prepared text (its full length is always reported).',
   'number', to_jsonb(100000), 1000, 500000, 'characters', 3490, 'Job sizes', 'public.svc_ondemand_submit_v1, route page_text_v1 (s1628)', 'CF-247 s1628 (COORD-20261205-067)')
on conflict do nothing;

do $s1628$
declare d text; o text;
begin
  -- (a) submit
  d := pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure);
  o := $o$'page_meta_v1', 'description_v1', 'description_summary_v1') then raise exception 'INVALID_INPUT: unknown route %'$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1628: submit route list not found once'; end if;
  d := replace(d, o, $n$'page_meta_v1', 'description_v1', 'description_summary_v1', 'page_text_v1') then raise exception 'INVALID_INPUT: unknown route %'$n$);
  o := $o$  -- s1592 (D21): description_v1 carries each item's context: a course's title and code, or a provider's name forms$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1628: submit settings anchor not found once'; end if;
  d := replace(d, o, $n$  -- s1628: page_text_v1 carries its text options (the characters returned a page)
  if p_route = 'page_text_v1' then
    v_settings := v_settings || jsonb_build_object('page_text', jsonb_build_object('max_chars', security.pipeline_num_v1('page_text.max_chars', 100000)::int));
  end if;
$n$ || o);
  execute d;
  -- (b) open
  d := pg_get_functiondef('security.reader_job_open_v2(uuid,text,integer,text,text,text,text)'::regprocedure);
  o := $o$'page_meta_v1', 'description_v1', 'description_summary_v1') then 'HELD:UNKNOWN_ROUTE'$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1628: open_v2 route list not found once'; end if;
  d := replace(d, o, $n$'page_meta_v1', 'description_v1', 'description_summary_v1', 'page_text_v1') then 'HELD:UNKNOWN_ROUTE'$n$);
  execute d;
end $s1628$;
