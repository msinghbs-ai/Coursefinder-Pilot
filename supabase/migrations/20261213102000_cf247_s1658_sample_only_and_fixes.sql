-- CF-247 s1658 (S2-Build, 6 Dec 2026; COORD-20261206-196 (a), (b), (c); ruling C81): first-write intake qualification on a sample; the qualification
--   page list leaves out evidence the reader cannot open; coverage never exceeds 1; a new run supersedes an open run that never fetched.
--   (a) security.uni_adapter_mapping_qualify_v2 accepts p_baseline 'sample_only' (C81: a university with no admitted 2027 intakes): at least
--       mapping.qualify_sample_pages pages of the job (all, if fewer, in a fixed order) are sampled; every dated 2027 intake row the mapping reads
--       on them is checked against the page's stored text (page_text_v1): ok (the quote names the day and the month), ok_calendar (the period's
--       date, or the printed month's date, is in the mapping's registered calendar: Rule B), quote_not_on_page, date_not_in_quote or no_page_text.
--       Intakes pass when every sampled row is ok or ok_calendar and the pages with a 2027 intake row are at least mapping.activate_min_coverage of
--       the pages read; fees are not judged on this baseline. A pass is saved under against_admitted with baseline 'sample_only' (the s1650 binding
--       reads that key). security.mapping_module_activate_service_v1 reads it: agreement = share of sampled rows ok or ok_calendar, coverage =
--       pages with rows ÷ pages read, and SAMPLE_PENDING or SAMPLE_CHECK_FAILED as for the subset baseline.
--   (b) security.mapping_qualify_pages_v1 lists only stored HTML pages (Flinders: 245 of 288 were pilot-au5/schedules markdown items).
--   (c) Coverage never exceeds 1: qualify_v2 counts fee_agree only for the target fee year (as fee_pilot_read does; Deakin v8 showed 1.0286),
--       and the service caps both coverages at 1.
--   (d) security.university_run_start_v1: a new run of a university supersedes an open run of it still 'mapping' or 'planned' (nothing fetched yet):
--       that run is failed with stop SUPERSEDED (COORD's re-drive of Monash after s1657).
-- Replaces: security.uni_adapter_mapping_qualify_v2 (md5 01848b21…), security.mapping_module_activate_service_v1 (md5 4aa7c4a2…),
--   security.mapping_qualify_pages_v1 (md5 b56b4f1f…), security.university_run_start_v1 (md5 d9555921…), in place: exact replacements, each once.
-- Retires: fee coverage above 1; markdown schedule items in the qualification page list; a stale open run blocking a new one.
-- One new setting (mapping.qualify_sample_pages). No table, cron or edge function. Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure)) not like '01848b21%' then raise exception 's1658 pre-check: qualify_v2'; end if;
  if md5(pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text)'::regprocedure)) not like '4aa7c4a2%' then raise exception 's1658 pre-check: service'; end if;
  if md5(pg_get_functiondef('security.mapping_qualify_pages_v1(uuid)'::regprocedure)) not like 'b56b4f1f%' then raise exception 's1658 pre-check: pages'; end if;
  if md5(pg_get_functiondef('security.university_run_start_v1(uuid,text)'::regprocedure)) not like 'd9555921%' then raise exception 's1658 pre-check: run start'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'mapping.qualify_sample_pages', 'Mapping qualification (sample only): pages sampled', 'A first-write intake qualification (C81) checks every 2027 intake row the mapping reads on at least this many pages of the job (all, if fewer).',
   'number', to_jsonb(20), 5, 300, 'pages', 3484, 'Job sizes', 'security.uni_adapter_mapping_qualify_v2 (s1658)', 'CF-247 s1658 (C81)')
on conflict do nothing;

do $q$
declare d text := pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure); o text;
begin
  o := $o$not in ('pilot', 'admitted', 'admitted_subset') then raise exception 'INVALID_INPUT: the baseline is pilot, admitted or admitted_subset'$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1658: baseline check not found once'; end if;
  d := replace(d, o, $n$not in ('pilot', 'admitted', 'admitted_subset', 'sample_only') then raise exception 'INVALID_INPUT: the baseline is pilot, admitted, admitted_subset or sample_only'$n$);
  -- (c) fee_agree for the target fee year only
  o := $o$'fee_agree', (select count(*) from f where pa is not null and ca is not null and (pa = ca$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1658: fee_agree not found once'; end if;
  d := replace(d, o, $n$'fee_agree', (select count(*) from f where pa is not null and ca is not null and coalesce(py, v_year) = v_year and (pa = ca$n$);
  -- (a) sample_only: its own figures; the comparison against a baseline is skipped
  o := $o$
  with x as ($o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1658: main statement not found once'; end if;
  d := replace(d, o, $n$
  if p_baseline = 'sample_only' then  -- s1658 (C81): first-write intakes, judged on a checked sample alone
    with pg as (select res.evidence_id, res.output o from pipeline.reader_job_item_results res join pipeline.evidence_artifacts e on e.id = res.evidence_id
                  join catalogue.courses c on c.id = e.entity_id where res.job_id = p_job and res.status = 'ok' and c.provider_id = p_provider),
         sp as (select pg.* from pg order by md5(pg.evidence_id::text) limit security.pipeline_num_v1('mapping.qualify_sample_pages', 20)::int),
         m as (select sp.evidence_id, z->>'date' d, z->>'quote' q, z->>'period' p from sp cross join jsonb_array_elements(coalesce(sp.o->'intakes', '[]'::jsonb)) z
                where z->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and (z->>'year')::int = v_year),
         vd as (select m.*, case when t.t is null then 'no_page_text'
                     when coalesce(btrim(m.q), '') = '' or position(regexp_replace(lower(m.q), '\s+', ' ', 'g') in regexp_replace(lower(t.t), '\s+', ' ', 'g')) = 0 then 'quote_not_on_page'
                     when lower(m.q) ~ ('(^|[^0-9])0?' || to_char(m.d::date, 'FMDD') || '([^0-9]|$)')
                          and (position(lower(to_char(m.d::date, 'Mon')) in lower(m.q)) > 0
                               or lower(m.q) ~ ('(^|[^0-9])0?' || to_char(m.d::date, 'FMDD') || '[/.-]0?' || to_char(m.d::date, 'FMMM') || '([^0-9]|$)')) then 'ok'
                     when m.p is not null and v.mapping->'calendar'->'periods'->>m.p = m.d then 'ok_calendar'
                     when position(lower(to_char(m.d::date, 'Mon')) in lower(m.q)) > 0
                          and exists (select 1 from jsonb_each_text(coalesce(v.mapping->'calendar'->'periods', '{}'::jsonb)) cp where cp.value = m.d) then 'ok_calendar'
                     else 'date_not_in_quote' end verdict
                 from m left join lateral (select r2.output->>'text' t from pipeline.reader_job_item_results r2 join pipeline.reader_jobs j2 on j2.id = r2.job_id
                                            where j2.route = 'page_text_v1' and r2.evidence_id = m.evidence_id and r2.status = 'ok' and r2.output->>'text' is not null
                                            order by r2.recorded_at desc limit 1) t on true)
    select jsonb_build_object('pages', (select count(*) from pg), 'year', v_year,
             'intake_pages_read', (select count(*) from pg),
             'intake_pages_with_rows', (select count(*) from pg where exists (select 1 from jsonb_array_elements(coalesce(pg.o->'intakes', '[]'::jsonb)) z where (z->>'year')::int = v_year)),
             'sample_pages', (select count(*) from sp), 'sample_rows', (select count(*) from vd),
             'sample_ok', (select count(*) from vd where verdict in ('ok', 'ok_calendar')),
             'sample', (select coalesce(jsonb_agg(jsonb_build_object('evidence_id', vd.evidence_id, 'date', vd.d, 'period', vd.p, 'quote', vd.q, 'verdict', vd.verdict) order by vd.evidence_id, vd.d), '[]'::jsonb) from vd),
             'fee_pilot_read', 0, 'fee_mapping_read', 0, 'fee_agree', 0, 'fee_disagree', 0, 'fee_period_disagree', 0, 'intake_agree', 0, 'intake_compared', 0) into r;
    v_fee_pass := false;
    v_int_pass := (r->>'sample_rows')::int > 0 and (r->>'sample_ok')::int = (r->>'sample_rows')::int
                  and (r->>'intake_pages_with_rows')::numeric / greatest((r->>'intake_pages_read')::numeric, 1) >= security.pipeline_num_v1('mapping.activate_min_coverage', 0.9);
    v_pass := v_int_pass;
  else
  with x as ($n$);
  o := $o$  v_pass := coalesce(v_fee_pass, false) or coalesce(v_int_pass, false);$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1658: per-module pass not found once'; end if;
  d := replace(d, o, o || $n$
  end if;  -- s1658: sample_only$n$);
  o := $o$jsonb_build_object(case when p_baseline in ('admitted', 'admitted_subset') then 'against_admitted' else 'against_pilot' end, r)$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1658: save key not found once'; end if;
  d := replace(d, o, $n$jsonb_build_object(case when p_baseline in ('admitted', 'admitted_subset', 'sample_only') then 'against_admitted' else 'against_pilot' end, r)$n$);
  o := $o$coalesce(nullif(btrim(p_reason), ''), case when p_baseline in ('admitted', 'admitted_subset') then$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1658: save reason not found once'; end if;
  d := replace(d, o, $n$coalesce(nullif(btrim(p_reason), ''), case when p_baseline in ('admitted', 'admitted_subset', 'sample_only') then$n$);
  execute d;
end $q$;

do $a$
declare d text := pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text)'::regprocedure); o text;
begin
  o := $o$    v_cov := (r->>'fee_agree')::numeric / nullif((r->>'fee_pilot_read')::numeric, 0);$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1658: fee coverage not found once'; end if;
  d := replace(d, o, $n$    v_cov := least(1, (r->>'fee_agree')::numeric / nullif((r->>'fee_pilot_read')::numeric, 0));  -- s1658: never above 1$n$);
  o := $o$  elsif r->>'baseline' = 'admitted_subset' then  -- s1653 (C75): admitted ⊆ mapping$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1658: subset branch not found once'; end if;
  d := replace(d, o, $n$  elsif r->>'baseline' = 'sample_only' then  -- s1658 (C81): first-write intakes on a checked sample
    v_agree := (r->>'sample_ok')::numeric / nullif((r->>'sample_rows')::numeric, 0);
    v_cov := least(1, (r->>'intake_pages_with_rows')::numeric / nullif((r->>'intake_pages_read')::numeric, 0));
$n$ || o);
  o := $o$    v_cov := ((r->'subset'->>'pages_admitted')::numeric - coalesce((r->'subset'->>'pages_admitted_mapping_none')::numeric, 0)) / nullif((r->'subset'->>'pages_admitted')::numeric, 0);$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1658: subset coverage not found once'; end if;
  d := replace(d, o, $n$    v_cov := least(1, ((r->'subset'->>'pages_admitted')::numeric - coalesce((r->'subset'->>'pages_admitted_mapping_none')::numeric, 0)) / nullif((r->'subset'->>'pages_admitted')::numeric, 0));$n$);
  o := $o$    v_cov := ((r->>'intake_compared')::numeric - coalesce((r->>'intake_pilot_only')::numeric, 0)) / nullif((r->>'intake_compared')::numeric, 0);$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1658: intake coverage not found once'; end if;
  d := replace(d, o, $n$    v_cov := least(1, ((r->>'intake_compared')::numeric - coalesce((r->>'intake_pilot_only')::numeric, 0)) / nullif((r->>'intake_compared')::numeric, 0));$n$);
  o := $o$r->>'baseline' = 'admitted_subset' and exists$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 2 then raise exception 's1658: sample refusals not found twice'; end if;
  d := replace(d, o, $n$r->>'baseline' in ('admitted_subset', 'sample_only') and exists$n$);
  execute d;
end $a$;

do $p$
declare d text := pg_get_functiondef('security.mapping_qualify_pages_v1(uuid)'::regprocedure); o text;
begin
  o := $o$join pipeline.evidence_artifacts e on e.id = f.evidence_id and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1658: pages join not found once'; end if;
  d := replace(d, o, o || $n$
                 and e.mime_type = 'text/html'  -- s1658: only stored HTML pages the reader can open (no markdown schedule items)$n$);
  execute d;
end $p$;

do $r$
declare d text := pg_get_functiondef('security.university_run_start_v1(uuid,text)'::regprocedure); o text;
begin
  o := $o$  if exists (select 1 from pipeline.university_runs r where r.provider_id = p_provider and r.state in ('mapping', 'planned', 'fetching', 'reading', 'admitting')$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1658: open-run check not found once'; end if;
  d := replace(d, o, $n$  -- s1658: a new run supersedes an open run that has fetched nothing yet ('mapping' or 'planned')
  update pipeline.university_runs r set state = 'failed', ended_at = now(), report = r.report || jsonb_build_object('stop', 'SUPERSEDED by run ' || v_run)
   where r.provider_id = p_provider and r.state in ('mapping', 'planned');
  if exists (select 1 from pipeline.university_runs r where r.provider_id = p_provider and r.state in ('fetching', 'reading', 'admitting')$n$);
  execute d;
end $r$;
