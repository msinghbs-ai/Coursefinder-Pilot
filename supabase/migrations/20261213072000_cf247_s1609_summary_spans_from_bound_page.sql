-- CF-247 s1609 (S1-Build, 4 Dec 2026; Platform Admin 4 Dec 18:16 (1)): description_summary_v1 cuts its spans from the whole bound stored page.
--   The legacy writer (1,739 admitted under cdesc-source-grounded-v4) cut the course's whole bound stored page (main text, enrich.page_chars) into
--   spans with cdescSpans (enrich.course_description_min_quote_chars). The route cut only the short description_v1 passage, so the model copied it.
--   svc_ondemand_submit_v1 now hands a description_summary_v1 job those two settings (settings.summary_page); the reader gateway reads each item's
--   bound stored page through its signed address and cuts the spans as the legacy writer did. The prompt, the model, the gateway and the checks are
--   unchanged. No number is written here: both values are the existing settings.
-- Replaces: public.svc_ondemand_submit_v1 (md5 315014a1…), in place: one exact replacement, checked.
-- Retires: nothing.
-- No cron, job or switch. Nothing dropped or deleted. Consumer APIs untouched.

do $s1609$
declare d text; o text;
begin
  d := pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure);
  if md5(d) <> '315014a1e963da8295d1b4f4d000bb72' then raise exception 's1609 pre-check: public.svc_ondemand_submit_v1'; end if;
  o := $o$v_settings := v_settings || jsonb_build_object('summary_by_evidence', ($o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1609: the summary settings line was not found once'; end if;
  execute replace(d, o, $n$v_settings := v_settings || jsonb_build_object(
      -- s1609: the bound stored page is cut into spans as the legacy writer did (the existing settings)
      'summary_page', jsonb_build_object('page_chars', security.pipeline_num_v1('enrich.page_chars', 24000),
                                         'min_quote_chars', security.pipeline_num_v1('enrich.course_description_min_quote_chars', 20)),
      'summary_by_evidence', ($n$);
end $s1609$;

update pipeline.platform_toolset_settings
   set used_by = used_by || '; reader route description_summary_v1 (s1609)'
 where toolset_key = 'pipeline' and key in ('enrich.page_chars', 'enrich.course_description_min_quote_chars')
   and position('description_summary_v1' in coalesce(used_by, '')) = 0;

do $chk$ begin
  if position('summary_page' in pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure)) = 0 then
    raise exception 's1609: the submit does not hand the page settings';
  end if;
end $chk$;
