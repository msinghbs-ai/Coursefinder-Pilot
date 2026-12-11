-- CF-247 s1930 (part A, screenshots as evidence; Platform Admin 12 Dec 2026 07:38 and 07:59, by name).
-- Replaces: the fixed page-capture formats of the course page cycle (edge function ondemand-crawl v1.12.0 always asked for rawHtml and markdown)
-- Retires: nothing
--
-- A page capture now names its capture lane in the request it hands to ondemand-crawl: the lane a caller sets for this transaction
-- (cf.capture_lane), else capture_<via> (capture_course_cycle, capture_claude_session, ...). ondemand-crawl v1.13.0 asks Firecrawl for what that
-- lane's format profile says (Toolsets & limits › Firecrawl › Format profiles, settings scrape_profiles / scrape_profile_lanes, set through
-- public.admin_fc_profiles_set_v1); a lane with no profile sends the request it sends today, so nothing changes at release. A screenshot a profile
-- asks for is fetched at once (Firecrawl keeps it 24 hours) and stored beside the page in the evidence bucket, and the evidence row records the
-- files (svc_evidence_formats_attach_v1). It is evidence for a person and for qualification only: no reader takes a value from it (GOLD2).
-- The course page cycle names lane course_cycle_retry for the second capture of a page its vet failed (s1929), so the retry can carry a screenshot
-- while the plain cycle stays on its own request (no extra credits at scale).
-- No university, course, URL, word list, pattern, amount, date or period in code. Not a d74_ function: the D74 build key does not move.

do $$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.ondemand_page_capture_v2(uuid, text, text, text, text, text)'::regprocedure) <> '879574551be8849df462b1f3019ba1d3' then
    raise exception 's1930: security.ondemand_page_capture_v2 is not the version this change was written against';
  end if;
  if (select md5(prosrc) from pg_proc where oid = 'security.course_page_cycle_tick_v1()'::regprocedure) <> '4caae7fe376bfb34c04af702817c74e5' then
    raise exception 's1930: security.course_page_cycle_tick_v1 is not the version this change was written against';
  end if;
end $$;

do $$
declare v_def text;
  v_old text := $o$'hosts', to_jsonb(security.provider_hosts_v1(p_provider)))$o$;
  v_new text := $n$'hosts', to_jsonb(security.provider_hosts_v1(p_provider)),
                                                                               -- CF-247 s1930: the capture lane whose format profile ondemand-crawl uses
                                                                               'lane', coalesce(nullif(current_setting('cf.capture_lane', true), ''), 'capture_' || coalesce(nullif(p_via, ''), 'claude_session')))$n$;
begin
  v_def := pg_get_functiondef('security.ondemand_page_capture_v2(uuid, text, text, text, text, text)'::regprocedure);
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
    raise exception 's1930: the request of security.ondemand_page_capture_v2 was not found once';
  end if;
  execute replace(v_def, v_old, v_new);
end $$;

do $$
declare v_def text;
  v_call text := E'      begin\n        v_res := security.ondemand_page_capture_v3(c.provider_id, v_view->>''url'', v_reason || '': capture of course '' || c.course_id || '' through its declared view'',';
  v_end text := E'  -- CF-247 s1914: courses due for a capture now';
begin
  v_def := pg_get_functiondef('security.course_page_cycle_tick_v1()'::regprocedure);
  if (length(v_def) - length(replace(v_def, v_call, ''))) / length(v_call) <> 1 or (length(v_def) - length(replace(v_def, v_end, ''))) / length(v_end) <> 1 then
    raise exception 's1930: the capture call of security.course_page_cycle_tick_v1 was not found once';
  end if;
  v_def := replace(v_def, v_call,
    E'      -- CF-247 s1930: the second capture of a page the vet failed (s1929) goes through capture lane course_cycle_retry (its format profile may ask for a screenshot)\n'
    || E'      perform set_config(''cf.capture_lane'', case when coalesce((select s.vet_failures from pipeline.course_page_cycle_state s where s.course_id = c.course_id), 0) > 0\n'
    || E'                                                 then ''course_cycle_retry'' else '''' end, true);\n'
    || v_call);
  v_def := replace(v_def, v_end, E'  perform set_config(''cf.capture_lane'', '''', true);  -- CF-247 s1930: no later capture of this transaction inherits the lane\n' || v_end);
  execute v_def;
end $$;
