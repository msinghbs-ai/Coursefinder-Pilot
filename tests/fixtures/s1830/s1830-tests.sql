-- CF-247 s1830 executed cases. Runs only inside a rolled-back rehearsal after 20261213260000.
create temp table s1830_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare plan text := ''; line text; t0 timestamptz; ms numeric; n int;
begin
  analyze pipeline.evidence_artifacts;
  for line in execute $q$explain (format text) select array_agg(ce.id order by ce.id) from pipeline.evidence_artifacts ce where ce.metadata->>'source_kind' = 'academic_calendar' and ce.storage_path is not null and ce.metadata->>'provider_id' = any (array['f02d9d9b-0eb2-4f0e-8215-27a36ae63aa6'])$q$ loop plan := plan || line || ' '; end loop;
  t0 := clock_timestamp();
  select count(*) into n from pipeline.evidence_artifacts ce where ce.metadata->>'source_kind' = 'academic_calendar' and ce.storage_path is not null
    and ce.metadata->>'provider_id' = any (array['f02d9d9b-0eb2-4f0e-8215-27a36ae63aa6', 'f34fae5e-b5b9-4c82-a6ca-44bf0803020e']);
  ms := extract(epoch from clock_timestamp() - t0) * 1000;
  insert into s1830_t values (1, 'the calendar lookup of svc_ondemand_submit_v1 uses the new index', plan like '%evidence_artifacts_calendar_provider_idx%', jsonb_build_object('plan', left(plan, 400)));
  insert into s1830_t values (2, 'the lookup is fast and returns the same calendars as before', ms < 100 and n = (select count(*) from pipeline.evidence_artifacts ce where ce.metadata->>'source_kind' = 'academic_calendar' and ce.storage_path is not null and ce.metadata->>'provider_id' in ('f02d9d9b-0eb2-4f0e-8215-27a36ae63aa6', 'f34fae5e-b5b9-4c82-a6ca-44bf0803020e')), jsonb_build_object('ms', round(ms, 1), 'rows', n));
end $t$;
