-- CF-247 s1605 (S1-Build, 4 Dec 2026; Platform Admin 4 Dec 16:02 P0): the course description summary route, description_summary_v1.
--   public.svc_ondemand_submit_v1 accepts the route. Each item carries its course (id, title, code, provider) and the course's latest
--   description_v1 passage (status read or read_meta) in settings.summary_by_evidence; the reader gateway calls the one pinned model
--   (qwen/qwen3-30b-a3b-instruct-2507) with the released prompt (cdesc-source-grounded-v4) through the model gateway Worker
--   (studysearch-model-gateway), which holds the key. The container holds no credential (DR-1). Nothing here writes a description: the readings
--   are written by S1-Pilot-descriptions under D40 through course_description_machine_check_v1 and _admit_v1 (unchanged).
--   pipeline.ai_route_qualifications: the course_description route on qwen3-30b is recorded on the released prompt cdesc-source-grounded-v4,
--   provisional, evidence "Platform Admin D40, 4 Dec 2026" (it named cdesc-source-grounded-v1). No other route changes.
--   The route list of pipeline.reader_jobs (reader_jobs_route_check) is widened by the Platform Admin's paste file
--   PASTE-20261204-s1605-description-summary-route.sql (admin docs/paste): an applied migration never drops a constraint.
-- Replaces: public.svc_ondemand_submit_v1 (md5 f194969d…), in place: the same text with the route added (three exact replacements, each checked).
-- Retires: nothing.
-- No cron, job or switch. Nothing dropped or deleted. Consumer APIs untouched.

do $s1605$
declare v_def text; v_new text;
begin
  v_def := pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure);
  if md5(v_def) <> 'f194969d7b761bb5be85da014f894cfe' then raise exception 's1605 pre-check: svc_ondemand_submit_v1'; end if;
  v_new := replace(v_def, $o1$'page_meta_v1', 'description_v1') then raise exception 'INVALID_INPUT: unknown route %'$o1$,
                          $n1$'page_meta_v1', 'description_v1', 'description_summary_v1') then raise exception 'INVALID_INPUT: unknown route %'$n1$);
  v_new := replace(v_new, $o2$when p_route in ('fields_v1', 'description_v1') then e.entity_id is not null$o2$,
                          $n2$when p_route in ('fields_v1', 'description_v1', 'description_summary_v1') then e.entity_id is not null$n2$);
  v_new := replace(v_new, $o3$  v_ver := coalesce(nullif(btrim(p_reader_version), ''), replace(p_route, '_', '-'))$o3$,
$n3$  -- s1605 (P0): description_summary_v1 carries each item's course and its latest description_v1 passage (read or read_meta)
  if p_route = 'description_summary_v1' then
    v_settings := v_settings || jsonb_build_object('summary_by_evidence', (
      select coalesce(jsonb_object_agg(e.id::text, jsonb_build_object('course_id', c.id, 'provider_id', c.provider_id, 'title', c.canonical_title, 'code', c.course_code,
               'provider', coalesce(p.display_name, btrim(split_part(p.canonical_name, ';', 1))), 'source_url', e.source_url,
               'passage', (select r.output->>'passage' from pipeline.reader_job_results r
                            where r.evidence_id = e.id and r.route = 'description_v1' and r.status = 'ok' and r.output->>'status' in ('read', 'read_meta')
                              and coalesce(r.output->>'passage', '') <> '' order by r.recorded_at desc limit 1))), '{}'::jsonb)
        from pipeline.evidence_artifacts e join catalogue.courses c on c.id = e.entity_id left join catalogue.providers p on p.id = c.provider_id
       where e.id = any (v_ids)));
  end if;
  v_ver := coalesce(nullif(btrim(p_reader_version), ''), replace(p_route, '_', '-'))$n3$);
  if (length(v_new) - length(replace(v_new, 'description_summary_v1', ''))) / length('description_summary_v1') <> 4 then
    raise exception 's1605: expected 4 mentions of the new route after the three replacements';
  end if;
  execute v_new;
end $s1605$;

-- the course_description route on qwen3-30b is bound to the released prompt (provisional); no other route changes
update pipeline.ai_route_qualifications
   set prompt_version = 'cdesc-source-grounded-v4', provisional = true, status = 'qualified', evidence = 'Platform Admin D40, 4 Dec 2026',
       evidence_detail = coalesce(evidence_detail, '{}'::jsonb) || jsonb_build_object('route', 'description_summary_v1', 'model', 'qwen/qwen3-30b-a3b-instruct-2507',
         'prompt_sha256', 'ae87713ca58e1ea0768bed6fad02483a554bbe1ab285e5b3e5c507637a88372a', 'previous_prompt_version', prompt_version,
         'gateway', 'studysearch-model-gateway', 'recorded_by', 'CF-247 s1605'),
       changed_at = now()
 where service_code = 'course_description' and model_code = 'qwen3-30b';
do $chk$ begin
  if not exists (select 1 from pipeline.ai_route_qualifications where service_code = 'course_description' and model_code = 'qwen3-30b' and prompt_version = 'cdesc-source-grounded-v4') then
    raise exception 's1605: the course_description qwen3-30b record was not found';
  end if;
end $chk$;
