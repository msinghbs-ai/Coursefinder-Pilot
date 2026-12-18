-- CF-247 s2029 UniAdmit tick: selection time no longer consumes the batch budget (Engine-ReaderGateMaintenance: bounded continuation; PC-V743-AU53-17 #3626)
-- First failed transition after s2027 (ANU scope 6, 18 Dec 14:41 AEDT): the deadline/duration tick computes its candidate list (now about
-- 30 s across all universities) before its first batch, and its 15 s work cut-off had already passed, so it exited with no batch.
-- 1. The tick's 15 s work cut-off now starts when the first candidate is taken (the candidate list is not batch work), and the read-back
--    phase keeps its own cut-off as before. 2. The scoped part of the selector reads only universities that hold an active deadline scope.
-- No limit, schedule or provider value change.
-- Replaces: nothing
-- Retires: nothing
do $g$
declare d text; md text;
  t_old constant text := $o$  for work in select * from security.d74_extra_candidates_v1(reporting_year, security.pipeline_num_v1('d74.extra_jobs_per_tick', 2)::integer) loop
    exit when clock_timestamp() >= cutoff;$o$;
  t_new constant text := $o$  for work in select * from security.d74_extra_candidates_v1(reporting_year, security.pipeline_num_v1('d74.extra_jobs_per_tick', 2)::integer) loop
    -- CF-247 s2029: the work cut-off starts with the first candidate (the candidate list is not batch work)
    if admissions = '[]'::jsonb then cutoff := clock_timestamp() + interval '15 seconds'; end if;  -- fixed: dispatcher time-out safety margin
    exit when clock_timestamp() >= cutoff;$o$;
  s_old constant text := $o$(select distinct open_pairs.provider_id from open_pairs where open_pairs.field = 'deadline') u  /* CF-247 s2027 */$o$;
  s_new constant text := $o$(select distinct s0.provider_id from pipeline.authorised_key_scopes s0 where s0.state = 'active' and s0.operation = 'd74' and s0.field = 'deadline' and s0.expires_at > now()) u  /* CF-247 s2029: universities holding a scope */$o$;
  e_old constant text := $o$     where e.field = 'deadline' and security.d74_job_mapping_qualified_v1(e.provider_id, e.job_id)$o$;
  e_new constant text := $o$     where e.field = 'deadline' and e.provider_id in (select scopes.provider_id from scopes) and security.d74_job_mapping_qualified_v1(e.provider_id, e.job_id)$o$;
begin
  d := pg_get_functiondef('security.d74_extra_fields_tick_v1()'::regprocedure);
  md := md5(d);
  if position('CF-247 s2029' in d) = 0 then
    if md <> 'd0f55a7d2f83e707aa2ee0af1c7062ea' then raise exception 's2029: tick is not the expected version (%)', md; end if;
    if (length(d) - length(replace(d, t_old, ''))) / length(t_old) <> 1 then raise exception 's2029: tick anchor'; end if;
    execute replace(d, t_old, t_new);
  end if;
  d := pg_get_functiondef('security.d74_extra_candidates_v1(integer,integer)'::regprocedure);
  md := md5(d);
  if position('CF-247 s2029' in d) = 0 then
    if md <> '4b18e8e5377a53108d0fbdb2268326b8' then raise exception 's2029: selector is not the expected version (%)', md; end if;
    if (length(d) - length(replace(d, s_old, ''))) / length(s_old) <> 1 or (length(d) - length(replace(d, e_old, ''))) / length(e_old) <> 1 then raise exception 's2029: selector anchors'; end if;
    execute replace(replace(d, s_old, s_new), e_old, e_new);
  end if;
end $g$;

do $rb$
begin
  if position('CF-247 s2029' in pg_get_functiondef('security.d74_extra_fields_tick_v1()'::regprocedure)) = 0
     or position('CF-247 s2029' in pg_get_functiondef('security.d74_extra_candidates_v1(integer,integer)'::regprocedure)) = 0 then raise exception 's2029 read-back'; end if;
end $rb$;
