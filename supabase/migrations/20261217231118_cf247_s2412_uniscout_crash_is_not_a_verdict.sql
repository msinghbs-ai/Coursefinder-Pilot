-- CF-247 s2412 UniScout-CrashIsNotAVerdict (approved by name by the Platform Admin, PA-2027-01-02-2216; DELIVERY-CONTRACT.md section 5, engine test 2; found by S2-FieldConfig, 2 January 2027 16:56; author lane S2-Build). Database only.
-- Generic engine: no university, country or address is written here.
--   UniScout tries a view of a university's pages once in uniscout.profile_max_age_days. A profile left open by a run that ended is closed as failed (s2148), and that counted as the view's failure too, although no page had
--   been judged. An old fault of our own stopped most runs before their verdict, so the plain page is skipped at more than a thousand institutions, and their next run ends with NO_DECLARED_VIEW.
--   Now a view has failed only where a profile holds a verdict on its probe (probe.passed is there and false). A profile closed without one is no answer of the university's page, and the view is tried again.
--   The reverse was missing as well: a verdict was stored without the view it was given on, so a view that was judged and failed never counted. The verdict now keeps its candidate (probe.candidate).
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job. No setting, profile or value changes. Spend: none by this file; an institution's next run may make its probe (uniscout.probe_pages pages).
-- Replaces: security.uniscout_view_candidate_v1, whole (md5 checked): one condition more; security.uniscout_stage_v1, by one exact replacement
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2412-uniscout-crash-is-not-a-verdict-contract.spec.mjs; rolled-back database test supabase/tests/s2412_uniscout_crash_is_not_a_verdict.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if md5(pg_get_functiondef('security.uniscout_view_candidate_v1(uuid)'::regprocedure)) <> '06852d9eafb1040bb5e1b1600dfa5f5c' then raise exception 's2412 pre-flight: security.uniscout_view_candidate_v1 is not the version this file stands on'; end if;
  if md5(pg_get_functiondef('security.uniscout_stage_v1(uuid,text,jsonb)'::regprocedure)) <> '4aca017d84a13d902a767246d445b33b' then raise exception 's2412 pre-flight: security.uniscout_stage_v1 is not the version this file stands on'; end if;
end $pre$;

create or replace function security.uniscout_view_candidate_v1(p_provider uuid)
returns jsonb
language sql stable security definer set search_path to 'pg_catalog', 'public'
as $function$
  -- CF-247 s1921: the first candidate view (uniscout.view_candidates) that the capture route can build, is a plain-page or query view, and has not
  -- failed a UniScout profile of this university inside uniscout.profile_max_age_days
  -- CF-247 s2412: failed = its probe was judged and did not pass; a profile closed because its run ended holds no verdict and does not count
  select c.v from jsonb_array_elements(case when jsonb_typeof(security.toolset_setting('pipeline', 'uniscout.view_candidates')) = 'array'
                                            then security.toolset_setting('pipeline', 'uniscout.view_candidates') else '[]'::jsonb end) with ordinality c(v, o)
   where jsonb_typeof(c.v) = 'object' and c.v->>'type' in ('none', 'query') and security.page_view_buildable_v1(c.v)
     and not exists (select 1 from pipeline.university_profiles u
                      where u.provider_id = p_provider and u.state = 'failed' and u.profile #> '{probe,candidate}' = c.v
                        and jsonb_typeof(u.profile #> '{probe,passed}') = 'boolean'  -- CF-247 s2412
                        and u.created_at >= now() - make_interval(days => security.pipeline_num_v1('uniscout.profile_max_age_days', 30)::int))
   order by c.o limit 1
$function$;

do $edit$
declare d text := pg_get_functiondef('security.uniscout_stage_v1(uuid,text,jsonb)'::regprocedure); a constant text := $a$'probe', jsonb_build_object('pages', v_results, 'passed', v_all,$a$;
begin
  if (length(d) - length(replace(d, a, ''))) / length(a) <> 1 then raise exception 's2412: the verdict is not found exactly once'; end if;
  execute replace(d, a, $b$'probe', jsonb_build_object('candidate', v_cand, 'pages', v_results, 'passed', v_all,$b$);  -- CF-247 s2412: the verdict names its view
end $edit$;

revoke all on function security.uniscout_view_candidate_v1(uuid) from public, anon, authenticated;

do $post$
begin
  if has_function_privilege('anon', 'security.uniscout_view_candidate_v1(uuid)', 'execute') or has_function_privilege('authenticated', 'security.uniscout_view_candidate_v1(uuid)', 'execute') then raise exception 's2412 read-back: open to a signed-in caller'; end if;
end $post$;
