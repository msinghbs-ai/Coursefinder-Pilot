-- CF-247 s1389 (30 Nov 2026, S1-Build; PC-20261130-0105-OUTCOME, DW-02/21 P0 regression): a course page search task (course_page_find) is credited
-- with movement only for the pages it found that are still the course's bound page and were read (identity checked), never from its own
-- "found" counter. Plans 0f1f7203 (Front-line Training Consultancy, task 337ac25c: counter 1, no found search row) and 6b11d84d (Academy of
-- Diving Trust, task 8f7e40c6: counter 4; two pages became identity mismatches and two location pages are bound by title search, unread) closed
-- as succeeded_with_result with identical field snapshots. With this rule both tasks count 0 retained pages and close as succeeded_no_movement.
-- security.job_movement_v1 had no checked-in definition (live only); it is written out whole here from the live definition, guarded on its md5.
-- Recorded outcomes are not rewritten; the rule applies to every task that closes from now on, and to the live reads of job movement.
-- Replaces: security.job_movement_v1 (the course_page_find branch)
-- Retires: nothing
-- Consumer API: no frozen object changes.

do $g$ begin
  if md5(pg_get_functiondef('security.job_movement_v1(uuid)'::regprocedure)) <> '945a51b0df8fbe319edb9bb287c0544c' then
    raise exception 'CF-247 s1389: security.job_movement_v1 is not the expected live definition (md5 945a51b0df8fbe319edb9bb287c0544c)';
  end if;
end $g$;

CREATE OR REPLACE FUNCTION security.job_movement_v1(p_job uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
-- CF-247 ops D (P0 mandate §7 "a successful job is not proof of enrichment"): the data a task actually moved, by kind, from the rows it
-- changed (items filled or sent to review, pages found, scholarships added or relinked, provider facts found), never from its progress
-- counter alone. basis 'progress' marks the kinds measured only by their own count of things done.
declare j pipeline.admin_jobs%rowtype; v_t0 timestamptz; v_t1 timestamptz; v_a int := 0; v_b int := 0; v_c int := 0; v_pid uuid;
begin
  select * into j from pipeline.admin_jobs x where x.id = p_job;
  if j.id is null then return null; end if;
  v_t0 := coalesce(j.started_at, j.created_at); v_t1 := coalesce(j.finished_at, now());
  if j.kind = 'enrich_fields' then
    select count(*) filter (where e.state = 'filled'), count(*) filter (where e.state = 'review') into v_a, v_b from pipeline.field_enrich_items e where e.job_id = p_job;
    return jsonb_build_object('moved', v_a + v_b > 0, 'basis', 'field_enrich_items', 'filled', v_a, 'review', v_b);
  elsif j.kind = 'course_page_find' then
    -- s1389: only retained pages count: a search row of the task's courses found or verified in its window whose page is still the course's
    -- bound page and was read (identity checked). A bound page not yet read is shown, not counted; the task's own counter is shown as claimed.
    select count(*) filter (where g.status = 'bound' and g.read_status = 'read'), count(*) filter (where g.status = 'bound' and g.read_status is distinct from 'read')
      into v_a, v_b
      from pipeline.course_link_search s
      join lateral (select g2.status, g2.read_status, g2.url from pipeline.coverage_course_pages g2 where g2.course_id = s.course_id
                     order by g2.bound_at desc nulls last limit 1) g on g.url = s.bound_url
     where s.course_id = any (array(select x::uuid from jsonb_array_elements_text(coalesce(j.args->'course_ids', '[]'::jsonb)) x))
       and s.state in ('found', 'verified') and s.done_at between v_t0 and v_t1;
    return jsonb_build_object('moved', v_a > 0, 'basis', 'course_link_search_retained', 'pages_found', v_a, 'bound_unread', v_b,
                              'claimed', j.result->'found', 'not_found', coalesce((j.result->>'not_found')::int, 0));
  elsif j.kind in ('scholarship_provider_scan', 'scholarship_course_check', 'scholarship_reread') then
    v_a := coalesce((j.result->>'new_scholarships')::int, 0); v_b := coalesce((j.result->>'became')::int, 0); v_c := coalesce((j.result->>'links_changed')::int, 0);
    return jsonb_build_object('moved', v_a + v_b + v_c > 0, 'basis', 'scholarships', 'new_scholarships', v_a, 'became', v_b, 'links_changed', v_c);
  elsif j.kind = 'provider_fill' then
    v_pid := nullif(j.args->>'provider_id', '')::uuid;
    select count(*) into v_a from pipeline.provider_contact_checks k where k.provider_id = v_pid and k.checked_at between v_t0 and v_t1 and k.outcome = 'found';
    select count(*) into v_b from pipeline.provider_central_search s where s.provider_id = v_pid and s.searched_at between v_t0 and v_t1 and coalesce(jsonb_array_length(s.found), 0) > 0;
    select count(*) into v_c from pipeline.coverage_provider_discovery d join catalogue.providers p on p.id = d.provider_id
     where d.provider_id = v_pid and d.site_searched_at between v_t0 and v_t1 and nullif(btrim(p.website), '') is not null;
    return jsonb_build_object('moved', v_a + v_b + v_c > 0, 'basis', 'provider_facts', 'contacts_found', v_a, 'central_found', v_b, 'website_found', v_c);
  elsif j.kind in ('scholarship_ai_qualify', 'scholarship_ai_backfill') then
    select count(*) filter (where coalesce((e.applied->>'admitted')::boolean, false)), count(*) filter (where e.verdict = 'scholarship') into v_a, v_b
      from pipeline.scholarship_ai_extractions e where e.job_id = p_job;
    return jsonb_build_object('moved', case when j.kind = 'scholarship_ai_backfill' then v_a > 0 else v_b > 0 end, 'basis', 'scholarship_ai_extractions', 'admitted', v_a, 'scholarships', v_b);
  elsif j.kind = 'qualify_adapters' then
    return jsonb_build_object('moved', coalesce((j.result->>'passing')::int, 0) > 0, 'basis', 'adapters', 'passing', coalesce((j.result->>'passing')::int, 0));
  end if;
  return jsonb_build_object('moved', coalesce((j.result->>'done')::numeric, 0) > 0 or (j.state = 'done' and not (j.result ? 'done')), 'basis', 'progress',
                            'done', j.result->'done', 'total', j.result->'total');
end $function$;

do $post$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) > 0 then raise exception 'post-check: the consumer API moved: %', v; end if;
  -- the two DW-02/21 regression tasks count no retained page
  if (security.job_movement_v1('337ac25c-4e87-4bfe-ba6c-9bd28082f304')->>'moved')::boolean or (security.job_movement_v1('8f7e40c6-43dc-415e-b2ac-1f6c75462d70')->>'moved')::boolean then
    raise exception 'post-check: a DW-02/21 regression task still counts movement';
  end if;
end $post$;
