-- CF-247 s1550 (S1-Build, 3 Dec 2026; intakes go-ahead, Platform Admin 06:31: calendar holds are engineering, not Platform Admin decisions).
-- Replaces: public.svc_provider_facts_search_next (live md5 d933b4bc8aa2ee29a34191a6c460d11c), public.svc_provider_facts_search_record
--           (live md5 3b1965bd89b126128109fcc2bb3dda8d) and security.intake_rule_b_qualify_v1 (live md5 7576ee51e1b7168fde4ab62b51ad8fa6), each an in-place edit.
-- Retires: the Platform Admin approval step for a Rule B university that passes its qualification test unchanged (the person's approval
--          function admin_intake_rule_b_approve_v1 stays, for universities a person lists by hand).
--
-- Found (rolled-back probes, 3 Dec 2026 06:40 to 07:00 AEDT):
--   * 507 universities in the calendar countries have intake rows without a date; 426 have no usable (approved, main-teaching, current) calendar.
--   * The calendar search of the provider-facts lane only searches a university with a course link recipe (its search domain), so a university
--     without one is never searched; 10 searches ended "none" and 140 "done", none since. The query names no year.
--   * Held calendars by reason: excluded_by_calendar_scope 37, blocked_word 18, platform_admin_rejected_address 17, no_dated_starts 15,
--     adds_no_new_value 14, edition_not_current 10, too_few_starts 5, not_a_calendar_page 5, host_not_provider_website 4, others.
--   * Rule B: 3 universities qualified (Southern Cross 99 rows, Conestoga 11, Otago Polytechnic 5) wait for a person's approval; 69 held; the
--     qualification job tries one university a run.
-- Fix (go-ahead 3 Dec 2026 06:45, s1-build-intakes-go-ahead-2026-12-03.md):
--   1. Calendar search: a university without a course link recipe is searched on its own website host, and the query names the next
--      Melbourne year ("academic calendar key dates <year>"). The found addresses are kept only on that host (at most 3 a search, as today).
--   2. Recovery queue: every university with intake rows without a date and no usable calendar, and every university whose calendar is held
--      for a recoverable reason, is queued for a calendar search now. Terminal holds (adds_no_new_value) and conflicts with a person's
--      decision (contradicts_approved_calendar, contradicts_hand_set_calendar, rejected_or_withdrawn_value) are not queued; a rejected address
--      is never read again (the qualifier keeps refusing it), another address of the university can be.
--   3. Seed: official calendar pages found by S1-Build on the universities' own sites (VU, UQ, KPU) are added as found sources, so the
--      first cohort is read at once through the existing provider-facts lane, reader, qualifier (approval by rule, already on) and planner.
--   4. Rule B by rule: a university whose qualification test passes unchanged (status qualified: no wording, level, calendar or two-date
--      failure, and at least intake_dates.rule_b_qualify_min_rows dates) is listed by the job itself while intake_dates.rule_b_auto_list is 1
--      (new setting, 1). Every listing is logged as a machine decision; a failed later check still takes it off (unchanged). Universities with
--      a usable calendar are asked for a fresh test now. intake_dates.month_unique_match stays 0.
-- No canonical change. Locks, G3 75/48 and the cron row count are checked; nothing is dropped or deleted.
set local lock_timeout = '5s';  -- fixed: lock wait for the function edits

create temp table s1550_before on commit drop as
select (select count(*) from pipeline.manual_locks) locks, (select count(*) from cron.job) cron_rows,
       (select count(*) from catalogue.course_intakes) intake_rows, (select count(*) from catalogue.course_intakes where start_date is not null) intake_dated;

do $pre$
declare v jsonb := security.consumer_api_check_v1();
begin
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then
    raise exception 's1550 pre-check: consumer API baseline is not 75/48 without drift: %', v;
  end if;
  if md5(pg_get_functiondef('public.svc_provider_facts_search_next(integer)'::regprocedure)) <> 'd933b4bc8aa2ee29a34191a6c460d11c'
     or md5(pg_get_functiondef('public.svc_provider_facts_search_record(uuid,text,integer,jsonb,text)'::regprocedure)) <> '3b1965bd89b126128109fcc2bb3dda8d'
     or md5(pg_get_functiondef('security.intake_rule_b_qualify_v1()'::regprocedure)) <> '7576ee51e1b7168fde4ab62b51ad8fa6' then
    raise exception 's1550 pre-check: a function is not the expected live definition';
  end if;
  if security.pipeline_num_v1('intake_dates.month_unique_match', 0) <> 0 then raise exception 's1550 pre-check: month_unique_match is not 0'; end if;
end $pre$;

create function pg_temp.s1550_edit(p_def text, p_old text[], p_new text[]) returns text language plpgsql as $f$
declare i int; v text := p_def;
begin
  for i in 1 .. cardinality(p_old) loop
    if (length(v) - length(replace(v, p_old[i], ''))) / length(p_old[i]) <> 1 then
      raise exception 's1550: fragment % does not occur exactly once', i;
    end if;
    v := replace(v, p_old[i], p_new[i]);
  end loop;
  return v;
end $f$;

-- 1. calendar search on the university's own host, naming the next year
do $e1$
begin
  execute pg_temp.s1550_edit(pg_get_functiondef('public.svc_provider_facts_search_next(integer)'::regprocedure), array[
$o1$case when s.kind = 'english_policy' and security.pipeline_num_v1('central.english_search_non_university', 0) = 1$o1$,
$o2$else 'academic calendar key dates intakes site:' || p.search_domain end$o2$],
  array[
$n1$case when s.kind = 'intake_calendar' or (s.kind = 'english_policy' and security.pipeline_num_v1('central.english_search_non_university', 0) = 1)$n1$,
$n2$else 'academic calendar key dates ' || (extract(year from (now() at time zone 'Australia/Melbourne'))::int + 1)::text || ' site:' || p.search_domain end  -- s1550: the next Melbourne year$n2$]);
  execute pg_temp.s1550_edit(pg_get_functiondef('public.svc_provider_facts_search_record(uuid,text,integer,jsonb,text)'::regprocedure), array[
$o3$select r.search_domain into v_dom from pipeline.course_link_recipes r where r.provider_id = p_provider_id;$o3$],
  array[
$n3$select r.search_domain into v_dom from pipeline.course_link_recipes r where r.provider_id = p_provider_id;
  -- s1550: a university without a course link recipe keeps calendar addresses on its own website host (the host it was searched on)
  if v_dom is null and p_kind = 'intake_calendar' then
    select nullif(regexp_replace(regexp_replace(coalesce(btrim(pr.website), ''), '^https?://(www\.)?', '', 'i'), '[/?#].*$', ''), '') into v_dom
      from catalogue.providers pr where pr.id = p_provider_id;
  end if;$n3$]);
end $e1$;

-- 4a. Rule B listing by rule
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'intake_dates.rule_b_auto_list', 'Rule B: list a university that passes its test',
   '1: a university whose Rule B qualification test passes unchanged is listed by the job (a machine decision, logged); 0: it waits for a Platform Admin approval.',
   'number', to_jsonb(1), 0, 1, 'switch', 3450, 'Intake dates', 'security.intake_rule_b_qualify_v1 (s1550)',
   'CF-247 s1550: Platform Admin go-ahead 3 Dec 2026 06:31 (intakes): Rule B is admitted for universities that pass the test unchanged')
on conflict do nothing;

create or replace function security.intake_rule_b_list_by_rule_v1(p_provider uuid, p_checks jsonb) returns boolean
language plpgsql security definer set search_path = '' as $$
declare v_before jsonb; v_after jsonb;
begin
  if security.pipeline_num_v1('intake_dates.rule_b_auto_list', 0) <> 1 then return false; end if;
  select s.value into v_before from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'intake_dates.nearest_start_providers' for update;
  if coalesce(v_before, '[]'::jsonb) ? p_provider::text then return false; end if;
  v_after := coalesce(v_before, '[]'::jsonb) || jsonb_build_array(p_provider::text);
  update pipeline.platform_toolset_settings set value = v_after, updated_at = now(),
         reason = left('Rule B qualification job (s1550): listed by rule after its test passed unchanged (' || coalesce(p_checks->>'rule_b_rows', '?') || ' dates)', 500)
   where toolset_key = 'pipeline' and key = 'intake_dates.nearest_start_providers';
  update pipeline.intake_rule_b_qualifications set status = 'listed', approved_at = now(), approved_by = null, updated_at = now() where provider_id = p_provider;
  insert into pipeline.admin_control_events(area, action, target, detail, actor)
  values ('toolsets', 'setting', 'pipeline.intake_dates.nearest_start_providers',
          jsonb_build_object('before', v_before, 'after', v_after, 'via', 'security.intake_rule_b_list_by_rule_v1', 'actor_kind', 'system', 'rule', 'intake-rule-b-qualify (s1550)',
                             'decision', 'Platform Admin go-ahead 3 Dec 2026 06:31: Rule B admitted for universities that pass the test unchanged', 'provider_id', p_provider,
                             'checks', p_checks - 'sample' - 'dates'), null);
  return true;
end $$;
revoke all on function security.intake_rule_b_list_by_rule_v1(uuid, jsonb) from public, anon, authenticated;
comment on function security.intake_rule_b_list_by_rule_v1(uuid, jsonb) is 'CF-247 s1550: list a university on intake_dates.nearest_start_providers when its Rule B test passed unchanged (machine decision, logged); off when intake_dates.rule_b_auto_list is 0.';

do $e2$
begin
  execute pg_temp.s1550_edit(pg_get_functiondef('security.intake_rule_b_qualify_v1()'::regprocedure), array[
$o4$paused_at = case when v_m->>'status' = 'paused' and v_pause then now() else q.paused_at end, updated_at = now()
       where q.provider_id = r.provider_id;$o4$],
  array[
$n4$paused_at = case when v_m->>'status' = 'paused' and v_pause then now() else q.paused_at end, updated_at = now()
       where q.provider_id = r.provider_id;
      -- s1550: a university whose test passed unchanged is listed by rule (intake_dates.rule_b_auto_list)
      if v_m->>'status' = 'qualified' and security.intake_rule_b_list_by_rule_v1(r.provider_id, v_m) then v_m := v_m || jsonb_build_object('status', 'listed_by_rule'); end if;$n4$]);
end $e2$;

-- 2. recovery queue for the calendar search
with target as (
  select r.provider_id from security.calendar_reread_relevant_v2() r
   where not exists (select 1 from security.calendar_sources_v1(r.provider_id) s where s.used)
  union
  select q.provider_id from pipeline.calendar_qualify_decisions q join pipeline.provider_policy_proposals x on x.id = q.proposal_id
   where x.status = 'proposed' and q.verdict = 'held'
     and q.reason not in ('adds_no_new_value', 'contradicts_approved_calendar', 'contradicts_hand_set_calendar', 'rejected_or_withdrawn_value', 'provider_locked_by_hand', 'blocked_word')
)
insert into pipeline.provider_fact_search (provider_id, kind, state, attempts, queued_at)
select t.provider_id, 'intake_calendar', 'queued', 0, now() from target t
 where not exists (select 1 from security.provider_hidden_v1 h where h.provider_id = t.provider_id)
on conflict (provider_id, kind) do update set state = 'queued', attempts = 0, queued_at = now(), sent_at = null, done_at = null
 where pipeline.provider_fact_search.state in ('done', 'none', 'error');

-- 3. seed: official calendar pages on the universities' own sites (found 3 Dec 2026 06:50 AEDT by S1-Build)
insert into pipeline.provider_fact_sources (provider_id, kind, url, title, rank, found_via, status)
select x.provider_id, 'intake_calendar', s.url, 'Official academic calendar found by S1-Build (s1550 calendar recovery)', 1, 'search', 'found'
  from (values ('vu.edu.au', 'https://www.vu.edu.au/student-experience/academic-calendar'),
               ('uq.edu.au', 'https://about.uq.edu.au/academic-calendar'),
               ('kpu.ca', 'https://calendar.kpu.ca/academic-schedule/academic-schedule.pdf')) s(host, url)
  join lateral (select distinct q.provider_id from pipeline.calendar_qualify_decisions q join catalogue.providers pr on pr.id = q.provider_id
                 where q.verdict = 'held' and regexp_replace(lower(coalesce(pr.website, '')), '^https?://(www\.)?|/.*$', '', 'g') = s.host) x on true
on conflict (provider_id, kind, url) do update set status = 'found', attempts = 0, rank = 1, updated_at = now()
 where pipeline.provider_fact_sources.status in ('failed', 'no_values', 'read');

-- 4b. a fresh Rule B test now for every university with a usable calendar (requested first by the job), and the qualified ones
insert into pipeline.intake_rule_b_qualifications (provider_id)
select distinct r.provider_id from security.calendar_reread_relevant_v2() r where exists (select 1 from security.calendar_sources_v1(r.provider_id) s where s.used)
on conflict (provider_id) do nothing;
update pipeline.intake_rule_b_qualifications q set requested_at = now(), requested_by = null, updated_at = now()
 where q.status in ('qualified', 'held') and q.requested_at is null
   and (q.status = 'qualified' or exists (select 1 from security.calendar_sources_v1(q.provider_id) s where s.used));

-- 5. post-check
do $post$
declare b record; v jsonb := security.consumer_api_check_v1(); v_q int; v_seed int; v_rb int;
begin
  select * into b from s1550_before;
  if (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 or jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 then raise exception 's1550 post-check: consumer API changed'; end if;
  if (select count(*) from pipeline.manual_locks) < b.locks then raise exception 's1550 post-check: a manual lock was lost'; end if;
  if (select count(*) from cron.job) <> b.cron_rows then raise exception 's1550 post-check: a cron job row was added or removed'; end if;
  if (select count(*) from catalogue.course_intakes) <> b.intake_rows or (select count(*) from catalogue.course_intakes where start_date is not null) <> b.intake_dated then
    raise exception 's1550 post-check: an intake row changed';
  end if;
  if security.pipeline_num_v1('intake_dates.month_unique_match', 0) <> 0 then raise exception 's1550 post-check: month_unique_match changed'; end if;
  if position('s1550: the next Melbourne year' in pg_get_functiondef('public.svc_provider_facts_search_next(integer)'::regprocedure)) = 0
     or position('s1550: a university without a course link recipe' in pg_get_functiondef('public.svc_provider_facts_search_record(uuid,text,integer,jsonb,text)'::regprocedure)) = 0
     or position('intake_rule_b_list_by_rule_v1' in pg_get_functiondef('security.intake_rule_b_qualify_v1()'::regprocedure)) = 0 then
    raise exception 's1550 post-check: a function was not edited as intended';
  end if;
  select count(*) into v_q from pipeline.provider_fact_search where kind = 'intake_calendar' and state = 'queued';
  select count(*) into v_seed from pipeline.provider_fact_sources where kind = 'intake_calendar' and title like '%s1550 calendar recovery%' and status = 'found';
  select count(*) into v_rb from pipeline.intake_rule_b_qualifications where requested_at is not null;
  if v_q < 1 or v_seed < 1 then raise exception 's1550 post-check: nothing queued (% searches, % seeds)', v_q, v_seed; end if;
  raise notice 's1550: calendar searches queued %, seeded sources %, Rule B tests requested %', v_q, v_seed, v_rb;
end $post$;
