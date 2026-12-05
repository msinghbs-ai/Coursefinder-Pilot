-- CF-247 s1645 (S2-Build, 5 Dec 2026; FIB-015, COORD-20261205-160 (4), C71 route 1): a draft mapping can qualify at any university with admitted values.
--   Issue: security.uni_adapter_mapping_qualify_v1 compares a fields_v1 reading only with the pilot harness's parsed reading (evidence metadata.parsed,
--   tag pilot), which exists for few universities; 44 of the 53 universities in the automation plan (D55) could never qualify.
--   (a) New security.uni_adapter_mapping_qualify_v2(p_provider, p_version, p_job, p_reason, p_baseline 'pilot' | 'admitted'). 'pilot' is v1 exactly.
--       'admitted' compares each page the job read with the course's admitted values written from that page, kept independent of the mapping under
--       test:
--       - the page belongs to exactly one course of the university through an active fee row written from it (evidence_id);
--       - fee: that course's active international provider tuition (fee_type provider_current_tuition, never the CRICOS registered total) written
--         from the page, created before the tested mapping version and outside any cycle that covered the university; latest year;
--       - intakes: the course's active dated intakes for the year (compared by start month, as for month-only pilot readings); intake rows carry no
--         write time, so for a university that has ever had a cycle admitted the intake baseline is off and only fees count.
--       Same comparison, thresholds and save as v1; a passing draft is saved qualified with its result under against_admitted.
--   (b) New security.mapping_qualify_pages_v1(p_provider): read-only; the pages usable as the admitted baseline (one course, an eligible fee), at
--       most mapping.qualify_pages_max, to submit as the fields_v1 qualification job.
--   (c) security.uni_adapter_mapping_qualify_v1 keeps its four arguments and becomes a wrapper: the same role check, then v2 with baseline 'pilot'.
-- Replaces: security.uni_adapter_mapping_qualify_v1 (md5 39c453a5020452180c86e0210f8445b2), in place: its body moves to v2 (built from the live definition
--           by exact replacements, each found once).
-- Retires: nothing (the pilot baseline stays).
-- New setting mapping.qualify_pages_max. No table, cron or edge function. Nothing dropped or deleted. Consumer APIs untouched.

do $pre$
begin
  if md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v1(uuid,integer,uuid,text)'::regprocedure)) <> '39c453a5020452180c86e0210f8445b2' then
    raise exception 's1645 pre-check: security.uni_adapter_mapping_qualify_v1 is not the expected definition'; end if;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason)
values ('pipeline', 'mapping.qualify_pages_max', 'Mapping qualification: most pages offered as the admitted baseline',
        'security.mapping_qualify_pages_v1 lists at most this many of a university''s pages with one course and an admitted fee, to read as the qualification job.',
        'number', to_jsonb(300), 10, 2000, 'pages', 3480, 'Job sizes', 'security.mapping_qualify_pages_v1 (s1645)', 'CF-247 s1645 (FIB-015)')
on conflict do nothing;

do $s1645$
declare d text; o text;
begin
  d := pg_get_functiondef('security.uni_adapter_mapping_qualify_v1(uuid,integer,uuid,text)'::regprocedure);
  -- the name and the baseline argument
  o := 'CREATE OR REPLACE FUNCTION security.uni_adapter_mapping_qualify_v1(p_provider uuid, p_version integer, p_job uuid, p_reason text)';
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1645: header not found once'; end if;
  d := replace(d, o, 'CREATE OR REPLACE FUNCTION security.uni_adapter_mapping_qualify_v2(p_provider uuid, p_version integer, p_job uuid, p_reason text, p_baseline text DEFAULT ''pilot''::text)');
  -- the baseline is checked first
  o := $o$  if v.provider_id is null or j.id is null then raise exception 'INVALID_INPUT: unknown mapping version or job' using errcode = '22023'; end if;$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1645: input check not found once'; end if;
  d := replace(d, o, $n$  if coalesce(p_baseline, '') not in ('pilot', 'admitted') then raise exception 'INVALID_INPUT: the baseline is pilot or admitted' using errcode = '22023'; end if;  -- s1645
$n$ || o);
  -- the pages compared: the pilot's parsed reading, or the course's admitted values written from the page (s1645)
  o := $o$  with x as (
    select res.evidence_id, res.output o, e.metadata->'parsed' pv
      from pipeline.reader_job_item_results res join pipeline.evidence_artifacts e on e.id = res.evidence_id
      join catalogue.courses c on c.id = e.entity_id
     where res.job_id = p_job and c.provider_id = p_provider and res.status = 'ok' and e.metadata ? 'pilot'),$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1645: pilot page set not found once'; end if;
  d := replace(d, o, $n$  with x as (
    select res.evidence_id, res.output o, e.metadata->'parsed' pv
      from pipeline.reader_job_item_results res join pipeline.evidence_artifacts e on e.id = res.evidence_id
      join catalogue.courses c on c.id = e.entity_id
     where p_baseline = 'pilot' and res.job_id = p_job and c.provider_id = p_provider and res.status = 'ok' and e.metadata ? 'pilot'
    union all
    -- s1645 (FIB-015): the course's admitted values written from this page, independent of the mapping under test (created before the version,
    -- outside any cycle of the university); intakes only while the university has never had a cycle admitted (intake rows carry no write time)
    select res.evidence_id, res.output o, b.pv
      from pipeline.reader_job_item_results res
      cross join lateral (select array_agg(distinct f.course_id) cs from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id
                           where f.evidence_id = res.evidence_id and c.provider_id = p_provider and f.status = 'active') k
      cross join lateral (select jsonb_build_object(
          'fee', (select jsonb_build_object('amount', f.amount, 'year', f.fee_year, 'basis', f.basis) from catalogue.course_fees f
                   where f.course_id = k.cs[1] and f.evidence_id = res.evidence_id and f.status = 'active' and f.audience = 'international'
                     and f.fee_type = 'provider_current_tuition' and f.basis is distinct from 'registered_total_course' and f.created_at < v.created_at
                     and not exists (select 1 from pipeline.mdg_cycles y where p_provider = any (y.provider_ids) and f.created_at >= y.started_at
                                       and f.created_at <= coalesce(y.ended_at, now()))
                   order by f.fee_year desc, f.created_at desc limit 1),
          'intakes', case when exists (select 1 from pipeline.mdg_cycles y where p_provider = any (y.provider_ids) and y.admitted_at is not null) then '[]'::jsonb
                          else (select coalesce(jsonb_agg(jsonb_build_object('month', extract(month from i.start_date)::int, 'label', i.intake_label)), '[]'::jsonb)
                                  from catalogue.course_intakes i where i.course_id = k.cs[1] and i.status = 'active' and i.intake_year = v_year
                                   and i.start_date is not null and i.evidence_id is not null) end) pv) b
     where p_baseline = 'admitted' and res.job_id = p_job and res.status = 'ok' and cardinality(k.cs) = 1),$n$);
  -- the result names its baseline
  o := $o$  r := r || jsonb_build_object('job', p_job, 'version_tested', p_version, 'passed', v_pass, 'thresholds', jsonb_build_object($o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1645: result line not found once'; end if;
  d := replace(d, o, $n$  r := r || jsonb_build_object('baseline', p_baseline, 'job', p_job, 'version_tested', p_version, 'passed', v_pass, 'thresholds', jsonb_build_object($n$);
  -- a passing draft is saved with its result under its baseline
  o := $o$jsonb_build_object('against_pilot', r), coalesce(nullif(btrim(p_reason), ''), 'qualified against the pilot''s parsed evidence'),$o$;
  if (length(d) - length(replace(d, o, ''))) / length(o) <> 1 then raise exception 's1645: save line not found once'; end if;
  d := replace(d, o, $n$jsonb_build_object(case when p_baseline = 'admitted' then 'against_admitted' else 'against_pilot' end, r),
                                                    coalesce(nullif(btrim(p_reason), ''), case when p_baseline = 'admitted' then 'qualified against the admitted values written from its pages' else 'qualified against the pilot''s parsed evidence' end),$n$);
  execute d;
end $s1645$;
comment on function security.uni_adapter_mapping_qualify_v2(uuid, integer, uuid, text, text) is
  'CF-247 s1645: qualifies a mapping version on a finished fields_v1 job against the pilot''s parsed reading (pilot, as v1) or the admitted values written from each page (admitted)';
revoke all on function security.uni_adapter_mapping_qualify_v2(uuid, integer, uuid, text, text) from public, anon, authenticated;

create or replace function security.uni_adapter_mapping_qualify_v1(p_provider uuid, p_version integer, p_job uuid, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  -- s1645: the four-argument qualification is v2 against the pilot's parsed reading
  return security.uni_adapter_mapping_qualify_v2(p_provider, p_version, p_job, p_reason, 'pilot');
end $function$;
revoke all on function security.uni_adapter_mapping_qualify_v1(uuid, integer, uuid, text) from public, anon, authenticated;

create or replace function security.mapping_qualify_pages_v1(p_provider uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  -- s1645: pages usable as the admitted baseline: one course of the university through an active fee row written from the page, with an eligible fee
  select jsonb_build_object('provider_id', p_provider, 'pages', coalesce(jsonb_agg(z.evidence_id), '[]'::jsonb), 'count', count(*),
                            'max', security.pipeline_num_v1('mapping.qualify_pages_max', 300)::int)
    from (select f.evidence_id from catalogue.course_fees f join catalogue.courses c on c.id = f.course_id
           join pipeline.evidence_artifacts e on e.id = f.evidence_id and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
          where c.provider_id = p_provider and c.lifecycle_status = 'active' and f.status = 'active' and f.audience = 'international'
            and f.fee_type = 'provider_current_tuition' and f.basis is distinct from 'registered_total_course'
          group by f.evidence_id having count(distinct f.course_id) = 1
          order by max(f.fee_year) desc, f.evidence_id limit security.pipeline_num_v1('mapping.qualify_pages_max', 300)::int) z
$function$;
comment on function security.mapping_qualify_pages_v1(uuid) is
  'CF-247 s1645: read-only; a university''s pages usable as the admitted qualification baseline (one course, an admitted international tuition written from the page)';
revoke all on function security.mapping_qualify_pages_v1(uuid) from public, anon, authenticated;
grant execute on function security.mapping_qualify_pages_v1(uuid) to service_role;
