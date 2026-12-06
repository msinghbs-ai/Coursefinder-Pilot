-- CF-247 s1755 executed cases. Runs only inside a rolled-back rehearsal after 20261213164100.
create temp table s1755_t (n int, name text, pass boolean, detail jsonb);
do $t$
declare wsu_gap bigint; uq uuid := 'e55396d2-869a-46ef-9d17-841c7eab1313'; uq_job uuid := '01545296-081b-4fbe-840f-7f99a0239d15';
  res jsonb; pats jsonb; r jsonb;
begin
  select b.gap_id into wsu_gap from pipeline.mapping_builds b where b.provider_id = '1719c3ba-1ddf-483e-935e-c750124ba99c' order by b.created_at desc limit 1;
  res := security.mapping_build_derive_v1(wsu_gap, 'mine_patterns');
  select b.blocks#>'{patterns,intakes}' into pats from pipeline.mapping_builds b where b.gap_id = wsu_gap;
  insert into s1755_t values (1, 'WSU build mines the Next Start Date block: one dated pattern per position, each anchored on the label',
     jsonb_array_length(coalesce(pats, '[]')) = 2 and pats->0->>'kind' = 'dated' and pats->1->>'kind' = 'dated'
     and starts_with(pats->0->>'re', 'next start date[:\s]+(?<day>') and starts_with(pats->1->>'re', 'next start date[:\s]+(?:[0-9]{1,2} (?:January|')
     and strpos(pats->1->>'re', ') {year}\s+)(?<day>') > 0,
     jsonb_build_object('derive', res, 'patterns', pats));
  select jsonb_object_agg(reason, n) into r from (select v.reason, count(*) n from security.d74_intake_proofs_v1(uq, uq_job, 2027) v group by 1) x;
  insert into s1755_t values (2, 'UQ short month form ("22 Feb, 2027") is no longer DATE_NOT_IN_QUOTE',
     coalesce((r->>'DATE_NOT_IN_QUOTE')::int, 0) = 0 and coalesce((r->>'FIELD_ALREADY_FILLED')::int, 0) >= 480, r);
  insert into s1755_t values (3, 'a quote without the day, month and year still fails the date test',
     not (security.gdam_printed_v1('Semester 1 (Feb, 2027)', to_char(date '2027-02-22', 'FMDD Mon YYYY'))
          or security.gdam_printed_v1('Semester 1 (22 Mar, 2027)', to_char(date '2027-02-22', 'FMDD Mon YYYY'))), '{}'::jsonb);
  insert into s1755_t values (4, 'md5', true, jsonb_build_object(
     'derive', md5(pg_get_functiondef('security.mapping_build_derive_v1(bigint,text)'::regprocedure)),
     'intake_proofs', md5(pg_get_functiondef('security.d74_intake_proofs_v1(uuid,uuid,integer)'::regprocedure)),
     'setting', (select value from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'mapping.intake_block_max_dates')));
end $t$;
