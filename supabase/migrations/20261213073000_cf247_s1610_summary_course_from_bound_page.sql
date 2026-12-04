-- CF-247 s1610 (S1-Build, 4 Dec 2026; Platform Admin 4 Dec 18:40 (1)): description_summary_v1 finds the course of platform evidence.
--   svc_ondemand_submit_v1 built settings.summary_by_evidence with catalogue.courses c on c.id = e.entity_id. 1,128 of the 1,215 ready courses use
--   platform evidence whose entity_id is null (the course is bound only through pipeline.coverage_course_pages), so their items carried no course and
--   failed NO_PASSAGE (UNSW job b6cc0537, 20 of 20). Now, when e.entity_id is null, the course is the one course bound to that evidence in
--   pipeline.coverage_course_pages (status bound), only when exactly one course is bound; otherwise the item is refused with its reason
--   (COURSE_NOT_BOUND, BOUND_TO_SEVERAL_COURSES, COURSE_NOT_FOUND), which the reader gateway records as the item's failure. Each item says how its
--   course was found (bound_via: evidence or coverage_course_pages). Nothing else changes (the s1609 page settings stay).
-- Replaces: public.svc_ondemand_submit_v1 (md5 c22819c1…), in place: the summary_by_evidence select, found between two anchors that occur once each.
-- Retires: nothing.
-- No cron, job or switch. Nothing dropped or deleted. Consumer APIs untouched.

do $s1610$
declare d text; a1 text; a2 text; i1 int; i2 int;
begin
  d := pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure);
  if md5(d) <> 'c22819c12511d421b672d3b733d67753' then raise exception 's1610 pre-check: public.svc_ondemand_submit_v1'; end if;
  a1 := $o$select coalesce(jsonb_object_agg(e.id::text, jsonb_build_object('course_id', c.id, 'provider_id', c.provider_id,$o$;
  a2 := $o$from pipeline.evidence_artifacts e join catalogue.courses c on c.id = e.entity_id left join catalogue.providers p on p.id = c.provider_id
       where e.id = any (v_ids)));$o$;
  if (length(d) - length(replace(d, a1, ''))) / length(a1) <> 1 then raise exception 's1610: first anchor not found once'; end if;
  if (length(d) - length(replace(d, a2, ''))) / length(a2) <> 1 then raise exception 's1610: second anchor not found once'; end if;
  i1 := position(a1 in d); i2 := position(a2 in d) + length(a2);
  if i2 <= i1 then raise exception 's1610: anchors out of order'; end if;
  d := left(d, i1 - 1) || $n$select coalesce(jsonb_object_agg(e.id::text, case when c.id is null then jsonb_build_object('refused', coalesce(b.why, 'COURSE_NOT_FOUND'))
               else jsonb_build_object('course_id', c.id, 'provider_id', c.provider_id, 'title', c.canonical_title, 'code', c.course_code,
               'provider', coalesce(p.display_name, btrim(split_part(p.canonical_name, ';', 1))), 'source_url', e.source_url, 'bound_via', b.via,
               'passage', (select r.output->>'passage' from pipeline.reader_job_results r
                            where r.evidence_id = e.id and r.route = 'description_v1' and r.status = 'ok' and r.output->>'status' in ('read', 'read_meta')
                              and coalesce(r.output->>'passage', '') <> '' order by r.recorded_at desc limit 1)) end), '{}'::jsonb)
        from pipeline.evidence_artifacts e
        -- s1610: the evidence's own course, or else the one course bound to it in coverage_course_pages; otherwise a refusal with its reason
        cross join lateral (
          select case when e.entity_id is not null then e.entity_id when x.n = 1 then x.one end course_id,
                 case when e.entity_id is not null then 'evidence' when x.n = 1 then 'coverage_course_pages' end via,
                 case when e.entity_id is null and x.n = 0 then 'COURSE_NOT_BOUND' when e.entity_id is null and x.n > 1 then 'BOUND_TO_SEVERAL_COURSES' end why
            from (select count(distinct cp.course_id) n, min(cp.course_id::text)::uuid one
                    from pipeline.coverage_course_pages cp where cp.evidence_id = e.id and cp.status = 'bound') x) b
        left join catalogue.courses c on c.id = b.course_id left join catalogue.providers p on p.id = c.provider_id
       where e.id = any (v_ids)));$n$ || substr(d, i2);
  execute d;
end $s1610$;

do $chk$ begin
  if position('BOUND_TO_SEVERAL_COURSES' in pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure)) = 0 then
    raise exception 's1610: the submit does not resolve courses through coverage_course_pages';
  end if;
end $chk$;
