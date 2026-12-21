-- CF-247 s2148 UniScout's probe verdict runs again and profiles of ended runs are closed (COORD-S1 release 126 item 1, P0), rolled back.
--   (1) a university's newest profile left probing by a run held STAGE_ERROR "x is ambiguous", whose probe captures have all finished: the stage
--       run again on that run reaches its verdict without an error and the profile is passed or failed (Western Sydney's 5beb681b has this shape);
--   (2) the closure preview counts open profiles of ended runs; apply closes them (state failed, finished, a RUN_ENDED reason in profile.closed)
--       and at least 20 move on; a profile of a run still open is untouched;
--   (3) the stage closes a university's older open profiles itself when a new run starts it.
-- Control: the same test without the migration fails at (1) with the production error (run 50879034560, 22 Dec 2026).
-- A missing prerequisite fails the test (s2148-setup). Ends with CF-DBTEST-PASSED. Everything is rolled back.
set local statement_timeout = '95s';  -- fixed: below the Management API's 100-second answer limit
do $t$
declare pf record; found_pf boolean; r jsonb; v_state text; n_prev int; n int; open_run uuid; open_prof uuid; v_err text;
begin
  -- (1)
  -- the newest probing profiles first (a bounded, fixed sample), each checked in turn: the university's newest version, its run held on the
  -- ambiguous column, every probe capture finished
  for pf in select u.id, u.run_id, u.provider_id, u.version, u.profile from pipeline.university_profiles u
             where u.state = 'probing' and jsonb_typeof(u.profile #> '{probe,pages}') = 'array'
             order by u.updated_at desc limit 300  -- fixed: test sample size
  loop
    continue when exists (select 1 from pipeline.university_profiles u2 where u2.provider_id = pf.provider_id and u2.version > pf.version);
    continue when not exists (select 1 from pipeline.university_runs ru where ru.id = pf.run_id and strpos(ru.report::text, 'is ambiguous') > 0);
    continue when jsonb_array_length(pf.profile #> '{probe,pages}') = 0;
    continue when exists (select 1 from jsonb_array_elements(pf.profile #> '{probe,pages}') pg join pipeline.ondemand_crawls oc
                            on oc.id = case when pg ->> 'crawl_id' ~ '^[0-9a-f-]{36}$' then (pg ->> 'crawl_id')::uuid end
                           where oc.state not in ('done', 'failed', 'refused'));
    found_pf := true;
    exit;
  end loop;
  if not coalesce(found_pf, false) then raise exception 's2148-setup: no newest profile left probing by a STAGE_ERROR ambiguous run with finished captures'; end if;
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
