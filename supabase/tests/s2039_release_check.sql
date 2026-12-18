-- CF-247 s2039: rolled back. The release check reports a phase, per-field equivalence for the candidate, active work only and failure causes.
do $t$
declare r jsonb; r0 jsonb; b text;
begin
  select j.reader_build into b from pipeline.reader_jobs j where j.state = 'done' and j.reader_build is not null order by coalesce(j.finished_at, j.created_at) desc limit 1;
  r := security.reader_build_release_check_v1(b);
  r0 := security.reader_build_release_check_v1('no-such-build');
  if r0->>'phase' <> 'pre_dispatch' or not exists (select from jsonb_array_elements(r0->'blockers') x where x->>'blocker' = 'candidate_not_yet_running') then raise exception 'pre-dispatch not named'; end if;
  if (select count(*) from jsonb_object_keys(r->'equivalence') k where k like '%@' || b) <> 5 then raise exception 'not every D74 field reported for the candidate: %', r->'equivalence'; end if;
  if exists (select from jsonb_object_keys(r->'in_flight') k where k like '%/done/%' or k like '%/failed/%' or k = 'refused') then raise exception 'terminal history counted as in flight'; end if;
  if b is null then raise exception 'CF-DBTEST-PASSED never'; end if;
  raise exception 'PROBE s2039 candidate % phase % blockers % failures %', b, r->>'phase', r->'blockers', r->'failed_by_route_cause';
end $t$;
