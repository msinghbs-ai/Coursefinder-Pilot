-- CF-247 s1592 (S1-Build, 4 Dec 2026; overnight brief WP2 and WP3; Platform Admin D26, D21, D27). Two read-only container routes on the common job
-- contract: page_meta_v1 (a stored page's title, h1, codes and same-host links with offsets; for greenfield course discovery, D26) and
-- description_v1 (the page's own overview passage word for word with offsets and an explicit status; SS-Pilot-Descriptions package, D21).
-- Neither writes anything: results land in pipeline.reader_job_results like every route. Admission of descriptions follows the D27 flow later, after
-- the summary model's own qualification record exists (P7, D20); nothing is admitted by this change.
-- Replaces: the route lists of security.reader_job_open_v2 (md5 8d2cef46…) and public.svc_ondemand_submit_v1 (md5 ad03621d…), in place;
--           svc_ondemand_submit_v1 also selects course pages for description_v1 as for fields_v1 and snapshots each item's context
--           (settings.ctx_by_evidence: the course title and code, or the provider's name forms; the first part of a register name split on ";").
--           WP1.4: a fault-test job (pilot tag "s1-fault…") may ask the gateway to discard its first answers (settings.test_fault, 1 to 5 items).
-- Retires: nothing.
-- No cron, job or switch. Nothing dropped or deleted.

do $pre$
begin
  if md5(pg_get_functiondef('security.reader_job_open_v2(uuid,text,integer,text,text,text,text)'::regprocedure)) <> '8d2cef46d3987ecb0904a864cc0b4bd8' then raise exception 's1592 pre-check: reader_job_open_v2'; end if;
  if md5(pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure)) <> 'ad03621d3070e0bfe80cb3bb3e464b76' then raise exception 's1592 pre-check: svc_ondemand_submit_v1'; end if;
end $pre$;

do $edit$
declare d text; o text; n text;
  procedure_fail text := 's1592: fragment does not occur exactly once: ';
begin
  d := pg_get_functiondef('security.reader_job_open_v2(uuid,text,integer,text,text,text,text)'::regprocedure);
  o := $o$p_route not in ('pdf_tables', 'fields_v1', 'calendar_v1', 'crawl_page', 'reparse', 'entry_tables_v1')$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception '%open route list', procedure_fail; end if;
  execute replace(d, o, $n$p_route not in ('pdf_tables', 'fields_v1', 'calendar_v1', 'crawl_page', 'reparse', 'entry_tables_v1', 'page_meta_v1', 'description_v1')$n$);

  d := pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure);
  o := $o$if p_route not in ('pdf_tables', 'fields_v1', 'calendar_v1', 'crawl_page', 'reparse')$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception '%submit route list', procedure_fail; end if;
  d := replace(d, o, $n$if p_route not in ('pdf_tables', 'fields_v1', 'calendar_v1', 'crawl_page', 'reparse', 'page_meta_v1', 'description_v1')$n$);
  o := $o$when p_route = 'fields_v1' then e.entity_id is not null and e.storage_path not like '%/schedules/%'$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception '%submit course pages', procedure_fail; end if;
  d := replace(d, o, $n$when p_route in ('fields_v1', 'description_v1') then e.entity_id is not null and e.storage_path not like '%/schedules/%'$n$);
  o := $o$  v_ver := coalesce(nullif(btrim(p_reader_version), ''), replace(p_route, '_', '-'))$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception '%submit label', procedure_fail; end if;
  d := replace(d, o, $n$  -- s1592 (D21): description_v1 carries each item's context: a course's title and code, or a provider's name forms
  if p_route = 'description_v1' then
    v_settings := v_settings || jsonb_build_object('ctx_by_evidence', (
      select coalesce(jsonb_object_agg(e.id::text, case when c.id is not null
               then jsonb_build_object('title', c.canonical_title, 'codes', to_jsonb(array_remove(array[c.course_code], null)))
               else jsonb_build_object('provider_names', to_jsonb(array_remove(array[btrim(split_part(p.canonical_name, ';', 1)), p.display_name, p.short_name], null))) end), '{}'::jsonb)
        from pipeline.evidence_artifacts e left join catalogue.courses c on c.id = e.entity_id
        left join catalogue.providers p on p.id = coalesce(c.provider_id, e.entity_id, case when e.metadata->>'provider_id' ~ '^[0-9a-f-]{36}$' then (e.metadata->>'provider_id')::uuid end)
       where e.id = any (v_ids)));
  end if;
$n$ || o);
  -- s1592 (WP1.4): an S1 fault-test job (pilot tag "s1-fault…") may carry mapping.test_fault.drop_first_acks (1 to 5): the gateway then discards its
  -- first answer for that many items, to prove a lost callback is retried and recorded once. No other job can carry it.
  o := $o$  -- s1592 (D21): description_v1 carries each item's context$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception '%submit fault', procedure_fail; end if;
  d := replace(d, o, $n$  if coalesce(p_pilot_tag, '') like 's1-fault%' and coalesce(p_mapping->'test_fault'->>'drop_first_acks', '') ~ '^[1-5]$' then
    v_settings := v_settings || jsonb_build_object('test_fault', jsonb_build_object('drop_first_acks', (p_mapping->'test_fault'->>'drop_first_acks')::int));
  end if;
$n$ || o);
  execute d;
end $edit$;

do $post$
begin
  if position('page_meta_v1' in pg_get_functiondef('security.reader_job_open_v2(uuid,text,integer,text,text,text,text)'::regprocedure)) = 0
     or position('ctx_by_evidence' in pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure)) = 0 then
    raise exception 's1592 post-check: a route change is missing'; end if;
end $post$;
