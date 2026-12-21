-- CF-247 s2148 UniScout's probe verdict runs again and profiles of ended runs are closed (COORD-S1 release 126 item 1, P0), rolled back.
--   (1) a university's newest profile left probing by a run held STAGE_ERROR "x is ambiguous", whose probe captures have all finished: the stage
--       run again on that run reaches its verdict without an error and the profile is passed or failed (Western Sydney's 5beb681b has this shape);
--   (2) the closure preview counts open profiles of ended runs; apply closes them (state failed, finished, a RUN_ENDED reason in profile.closed)
--       and at least 20 move on; a profile of a run still open is untouched;
--   (3) the stage closes a university's older open profiles itself when a new run starts it.
-- A missing prerequisite fails the test (s2148-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare pf record; r jsonb; v_state text; n_prev int; n int; open_run uuid; open_prof uuid; v_err text;
begin
  -- (1)
  select u.id, u.run_id, u.provider_id into pf from pipeline.university_profiles u join pipeline.university_runs ru on ru.id = u.run_id
   where u.state = 'probing' and u.version = (select max(u2.version) from pipeline.university_profiles u2 where u2.provider_id = u.provider_id)
     and ru.report::text like '%is ambiguous%'
     and jsonb_array_length(coalesce(u.profile #> '{probe,pages}', '[]'::jsonb)) > 0
     and not exists (select 1 from jsonb_array_elements(u.profile #> '{probe,pages}') pg join pipeline.ondemand_crawls oc on oc.id::text = pg ->> 'crawl_id'
                      where oc.state not in ('done', 'failed', 'refused'))
   order by u.updated_at desc limit 1;
  if pf.id is null then raise exception 's2148-setup: no newest profile left probing by a STAGE_ERROR ambiguous run with finished captures'; end if;
  begin
    r := security.uniscout_stage_v1(pf.run_id, 'uniscout', '{}'::jsonb);
  exception when others then v_err := sqlerrm; end;
  if v_err is not null then raise exception '(1) the probe verdict still raises: %', v_err; end if;
  select state into v_state from pipeline.university_profiles where id = pf.id;
  if v_state not in ('passed', 'failed') then raise exception '(1) the profile did not reach a verdict: % (stage answer %)', v_state, left(r::text, 300); end if;

  -- (2)
  r := security.uniscout_profile_close_ended_v1(null, false);
  n_prev := (r ->> 'profiles')::int;
  if n_prev < 20 then raise exception '(2) the preview counts only % open profiles of ended runs', n_prev; end if;
  select u.id into open_prof from pipeline.university_profiles u join pipeline.university_runs ru on ru.id = u.run_id
   where u.state in ('mapping', 'sampling', 'probing') and ru.state not in ('done', 'failed', 'refused') limit 1;
  r := security.uniscout_profile_close_ended_v1(null, true);
  if (r ->> 'closed')::int <> n_prev then raise exception '(2) closed % of % previewed', r ->> 'closed', n_prev; end if;
  select count(*) into n from pipeline.university_profiles u join pipeline.university_runs ru on ru.id = u.run_id
   where u.state = 'failed' and u.profile #>> '{closed,reason}' like 'RUN_ENDED: the workflow run ended %' and u.finished_at >= now() - interval '1 minute';
  if n < 20 or n < n_prev then raise exception '(2) % profiles carry the closure reason (% closed)', n, n_prev; end if;
  if open_prof is not null and (select state from pipeline.university_profiles where id = open_prof) not in ('mapping', 'sampling', 'probing') then
    raise exception '(2) a profile of a run still open was closed'; end if;

  -- (3) a profile left open by an ended run, then the stage started on a new run of the same university
  update pipeline.university_profiles set state = 'probing', profile = profile - 'closed', finished_at = null, updated_at = now() where id = pf.id;
  insert into pipeline.university_runs (provider_id, trigger, reason, state, sandbox) values (pf.provider_id, 'on_demand', 's2148 test run', 'planned', true)
    returning id into open_run;
  begin
    r := security.uniscout_stage_v1(open_run, 'uniscout', '{}'::jsonb);
  exception when others then v_err := sqlerrm; end;
  if (select state from pipeline.university_profiles where id = pf.id) is distinct from 'failed'
     or (select profile #>> '{closed,reason}' from pipeline.university_profiles where id = pf.id) is null then
    raise exception '(3) the older open profile was not closed when a new run started (stage error %)', v_err; end if;
  raise exception 'CF-DBTEST-PASSED s2148 (profile %: %; % closed)', pf.id, v_state, n_prev;
end $t$;
