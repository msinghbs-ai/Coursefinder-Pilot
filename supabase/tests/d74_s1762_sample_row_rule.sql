-- CF-247 s1762 integration fixture (COORD-20261207-339, engine defect 5). Run by scripts/ci/db-test.sh inside one transaction that always ends in an
-- exception, so nothing is kept. It passes only when the last block raises CF-DBTEST-PASSED.
-- T1: WSU v7 intakes (job a41d6ea9): sample_only now passes intakes on its proven rows (at least mapping.qualify_min_ok_rows, none
--     contradicting); WSU's course pages print no fee, so fees do not pass.
-- T2: Bond v5 intakes (job 3ed5b1bc) passes intakes on its proven rows.
-- T3: a proven intake row whose bound course holds an admitted date in the same month, and not this date, contradicts and refuses intakes.
-- T4: fee rows are proven on the stored page (job 8960ac57): at least mapping.qualify_min_ok_rows proven, and passed agrees with the rule.
-- T5: the activation service reads the row figures for a sample_only qualification and no longer re-demands a 100% sample.
-- T6: the setting exists with its label, range, unit and used_by; the fingerprint includes the row rule.

do $t1$
declare v_wsu uuid := '1719c3ba-1ddf-483e-935e-c750124ba99c'; r jsonb;
begin
  r := security.uni_adapter_mapping_qualify_v2(v_wsu, 7, 'a41d6ea9-259f-4899-962c-1317afc75100', 'CF-247 s1762 integration test', 'sample_only');
  if r->>'baseline' is distinct from 'sample_only' then raise exception 'T1.0 baseline %', r->>'baseline'; end if;
  if not coalesce(r->'modules_passed' ? 'intakes', false) then raise exception 'T1.1 WSU v7 intakes did not pass: %', r->'row_rule'->'intakes'; end if;
  if (r #>> '{row_rule,intakes,ok}')::int < security.pipeline_num_v1('mapping.qualify_min_ok_rows', 5)
     or (r #>> '{row_rule,intakes,contradicting}')::int <> 0 then raise exception 'T1.2 WSU v7 row figures %', r->'row_rule'->'intakes'; end if;
  if (r #>> '{row_rule,intakes,ok}')::int >= (r->>'sample_rows')::int then raise exception 'T1.3 the WSU v7 fixture no longer has unproven rows (%)', r->'row_rule'->'intakes'; end if;
  if coalesce(r->'modules_passed' ? 'fees', false) or (r #>> '{row_rule,fees,rows}')::int <> 0 then raise exception 'T1.4 WSU fees %', r->'row_rule'->'fees'; end if;
  if r->'passed' is distinct from 'true'::jsonb then raise exception 'T1.5 WSU v7 not passed'; end if;
end $t1$;

do $t2$
declare r jsonb;
begin
  r := security.uni_adapter_mapping_qualify_v2('739948f6-6338-4ee9-8d0c-a8c8e953c29d', 5, '3ed5b1bc-91d0-441a-894b-1c1d6e4040cd', 'CF-247 s1762 integration test', 'sample_only');
  if not coalesce(r->'modules_passed' ? 'intakes', false) then raise exception 'T2.1 Bond v5 intakes did not pass: %', r->'row_rule'->'intakes'; end if;
  if (r #>> '{row_rule,intakes,contradicting}')::int <> 0 then raise exception 'T2.2 Bond v5 contradictions %', r->'row_rule'->'intakes'; end if;
end $t2$;

do $t3$
declare v_wsu uuid := '1719c3ba-1ddf-483e-935e-c750124ba99c'; v_job uuid := 'a41d6ea9-259f-4899-962c-1317afc75100'; x record; r jsonb;
begin
  select d.evidence_id, i.start_date into x
    from security.d74_course_pages_v1(v_wsu, v_job) d
    join catalogue.course_intakes i on i.course_id = d.course_id and i.status = 'active' and i.intake_year = 2027 and i.start_date is not null
   where d.bound
     and not exists (select from catalogue.course_intakes i2 where i2.course_id = d.course_id and i2.status = 'active' and i2.intake_year = 2027
                       and i2.start_date = case when extract(day from i.start_date) > 1 then i.start_date - 1 else i.start_date + 1 end)
   order by d.evidence_id, i.start_date limit 1;
  if x.evidence_id is null then raise exception 'T3.0 no bound WSU page with an admitted 2027 intake'; end if;
  r := security.mapping_sample_row_rule_v1(v_wsu, v_job, 2027,
         jsonb_build_array(jsonb_build_object('evidence_id', x.evidence_id, 'date', case when extract(day from x.start_date) > 1 then x.start_date - 1 else x.start_date + 1 end,
                                              'period', null, 'verdict', 'ok')),
         jsonb_build_array(x.evidence_id));
  if (r #>> '{intakes,contradicting}')::int <> 1 or (r #>> '{intakes,passed}')::boolean then raise exception 'T3.1 contradiction not caught: %', r->'intakes'; end if;
  r := security.mapping_sample_row_rule_v1(v_wsu, v_job, 2027,
         jsonb_build_array(jsonb_build_object('evidence_id', x.evidence_id, 'date', x.start_date, 'period', null, 'verdict', 'ok')), jsonb_build_array(x.evidence_id));
  if (r #>> '{intakes,contradicting}')::int <> 0 or (r #>> '{intakes,ok}')::int <> 1 then raise exception 'T3.2 the admitted date itself counted as a contradiction: %', r->'intakes'; end if;
  if (r #>> '{intakes,passed}')::boolean and security.pipeline_num_v1('mapping.qualify_min_ok_rows', 5) > 1 then raise exception 'T3.3 one proven row passed'; end if;
end $t3$;

do $t4$
declare v_job uuid := '8960ac57-94f7-48cd-8022-cb0aa3f8e30e'; v_prov uuid := 'e55396d2-869a-46ef-9d17-841c7eab1313'; v_pages jsonb; r jsonb;
begin
  select jsonb_agg(p.evidence_id) into v_pages
    from (select res.evidence_id from pipeline.reader_job_item_results res where res.job_id = v_job and res.status = 'ok' order by md5(res.evidence_id::text) limit 20) p;
  r := security.mapping_sample_row_rule_v1(v_prov, v_job, 2027, '[]'::jsonb, v_pages);
  if (r #>> '{fees,rows}')::int = 0 or (r #>> '{fees,ok}')::int < security.pipeline_num_v1('mapping.qualify_min_ok_rows', 5) then raise exception 'T4.1 fee rows %', r->'fees'; end if;
  if (r #>> '{fees,passed}')::boolean is distinct from ((r #>> '{fees,ok}')::int >= security.pipeline_num_v1('mapping.qualify_min_ok_rows', 5) and (r #>> '{fees,contradicting}')::int = 0) then
    raise exception 'T4.2 fee passed disagrees with the rule: %', r->'fees'; end if;
  if (r #>> '{intakes,rows}')::int <> 0 or (r #>> '{intakes,passed}')::boolean then raise exception 'T4.3 an empty intake sample passed'; end if;
end $t4$;

do $t5$
declare d text := pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text,text)'::regprocedure);
begin
  if strpos(d, $s$if r->>'baseline' = 'sample_only' and jsonb_typeof(r->'row_rule'->p_module) = 'object' then$s$) = 0 then raise exception 'T5.1 activation ignores the row rule'; end if;
  if (length(d) - length(replace(d, $s$jsonb_typeof(r->'row_rule'->'intakes') is distinct from 'object' and exists$s$, ''))) / length($s$jsonb_typeof(r->'row_rule'->'intakes') is distinct from 'object' and exists$s$) <> 2 then
    raise exception 'T5.2 the sample checks still apply to row-rule qualifications'; end if;
end $t5$;

do $t6$
begin
  if not exists (select from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'mapping.qualify_min_ok_rows'
                   and s.label is not null and s.unit = 'rows' and s.min_value is not null and s.max_value is not null and s.used_by ilike '%mapping_sample_row_rule_v1%') then
    raise exception 'T6.1 the setting mapping.qualify_min_ok_rows is missing or incomplete'; end if;
  if strpos(pg_get_functiondef('security.workflow_requalify_input_fingerprint_v1(uuid,text,jsonb,uuid[])'::regprocedure), 'security.mapping_sample_row_rule_v1(uuid,uuid,integer,jsonb,jsonb)') = 0 then
    raise exception 'T6.2 the fingerprint omits the row rule'; end if;
  if strpos(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure), '''row_rule'', security.mapping_sample_row_rule_v1(p_provider, p_job, v_year,') = 0 then
    raise exception 'T6.3 the sample_only branch does not use the row rule'; end if;
end $t6$;

do $done$ begin raise exception 'CF-DBTEST-PASSED s1762 (T1 WSU v7 intakes pass, fees not; T2 Bond v5; T3 contradiction refuses; T4 fee rows proven; T5 activation; T6 setting and fingerprint)'; end $done$;
