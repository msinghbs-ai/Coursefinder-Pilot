-- CF-247 s1658 executed cases. Runs only inside a rolled-back rehearsal after 20261213102000. Every save, activation and run here rolls back.
create temp table s1658_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare mon uuid := '543b87b8-f0dd-4bc7-80d6-76252cfaabec'; ade uuid := 'de2201a1-69ee-40ff-b6aa-0e54e535e6c0'; r jsonb; q0 jsonb; v_ver int; v_fl uuid; ok boolean;
begin
  -- 1 sample_only (C81) on Monash's v5 job: a checked sample of every 2027 intake row on at least 20 pages; fees not judged
  select max(version) into v_ver from pipeline.uni_adapter_mapping_versions where provider_id = mon;
  r := security.uni_adapter_mapping_qualify_v2(mon, v_ver, '6a7ba7b0-e57f-4b47-ac9b-b452d2b81417', 's1658 rolled-back test', 'sample_only');
  insert into s1658_t values (1, 'sample_only: sampled pages, rows with verdicts, intake coverage; fees not passed; passed = intakes pass',
    r->>'baseline' = 'sample_only' and (r->>'sample_pages')::int <= 20 and jsonb_typeof(r->'sample') = 'array' and not (r->'modules_passed' ? 'fees')
    and (r->>'passed')::boolean = ((r->>'sample_rows')::int > 0 and (r->>'sample_ok')::int = (r->>'sample_rows')::int
                                   and (r->>'intake_pages_with_rows')::numeric / greatest((r->>'intake_pages_read')::numeric, 1) >= 0.9),
    r - 'sample' || jsonb_build_object('verdicts', (select jsonb_object_agg(v, n) from (select s->>'verdict' v, count(*) n from jsonb_array_elements(r->'sample') s group by 1) z)));
  -- 2 the qualification page list holds stored HTML only (Flinders had 245 markdown schedule items)
  select id into v_fl from catalogue.providers where display_name ilike 'Flinders%' limit 1;
  r := security.mapping_qualify_pages_v1(v_fl);
  insert into s1658_t values (2, 'qualification pages are stored HTML only',
    not exists (select 1 from jsonb_array_elements_text(r->'pages') p join pipeline.evidence_artifacts e on e.id = p::uuid where e.mime_type is distinct from 'text/html'),
    jsonb_build_object('count', r->'count'));
  -- 3 the service caps coverage at 1 (fee_agree above fee_pilot_read, as Deakin v8 showed) and reads a sample_only result
  select qualification into q0 from pipeline.uni_adapter_mapping_versions where provider_id = ade and version = 6;
  update pipeline.uni_adapter_mapping_versions set qualification = q0 || jsonb_build_object('against_admitted', jsonb_build_object('baseline', 'sample_only', 'job', 'x',
           'intake_pages_read', 40, 'intake_pages_with_rows', 38, 'sample_rows', 20, 'sample_ok', 20, 'sample', '[{"verdict":"ok"},{"verdict":"no_page_text"}]'::jsonb, 'modules_passed', '["intakes"]'::jsonb))
   where provider_id = ade and version = 6;
  r := security.mapping_module_activate_service_v1(ade, 'intakes', 6, 's1658 rolled-back test');
  ok := r->>'refused' = 'SAMPLE_PENDING' and (r->>'agreement')::numeric = 1 and (r->>'coverage')::numeric = 0.95;
  update pipeline.uni_adapter_mapping_versions set qualification = q0 || jsonb_build_object('against_admitted', jsonb_build_object('baseline', 'admitted', 'job', 'x',
           'fee_agree', 36, 'fee_disagree', 0, 'fee_period_disagree', 0, 'fee_pilot_read', 35))
   where provider_id = ade and version = 6;
  r := security.mapping_module_activate_service_v1(ade, 'fees', 6, 's1658 rolled-back test');
  insert into s1658_t values (3, 'service: sample_only read (agreement 1, coverage 0.95, SAMPLE_PENDING); fee coverage capped at 1', ok and (r->>'coverage')::numeric = 1, r);
  -- 4 a new run supersedes an open run that fetched nothing (Monash ec0eb37f, set back to 'planned' inside this rolled-back case)
  update pipeline.university_runs set state = 'planned', ended_at = null where id::text like 'ec0eb37f%';
  r := security.university_run_start_v1(mon, 's1658 rolled-back test');
  insert into s1658_t values (4, 'a new run supersedes the open planned run',
    (select state from pipeline.university_runs where id::text like 'ec0eb37f%') = 'failed'
    and (select report->>'stop' from pipeline.university_runs where id::text like 'ec0eb37f%') = 'SUPERSEDED by run ' || (r->>'run'), r - 'modules');
  insert into s1658_t values (5, 'md5s', true, jsonb_build_object(
    'qualify_v2', md5(pg_get_functiondef('security.uni_adapter_mapping_qualify_v2(uuid,integer,uuid,text,text)'::regprocedure)),
    'service', md5(pg_get_functiondef('security.mapping_module_activate_service_v1(uuid,text,integer,text)'::regprocedure)),
    'pages', md5(pg_get_functiondef('security.mapping_qualify_pages_v1(uuid)'::regprocedure)),
    'run_start', md5(pg_get_functiondef('security.university_run_start_v1(uuid,text)'::regprocedure))));
end $t$;
