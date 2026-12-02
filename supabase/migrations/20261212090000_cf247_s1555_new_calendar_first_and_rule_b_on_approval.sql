-- CF-247 s1555 (S1-Build, 3 Dec 2026). A newly approved intake calendar is used straight away: Rule B qualification is asked in the same flow,
-- and the intake dates apply takes every newly approved university in its next run, focus countries (AU) first, with a per-university report.
-- Replaces: security.intake_dates_plan_v3 (in-place edit: a "new calendar first" bucket and focus-country order);
--           security.intake_rule_b_qualify_v1() (in-place edit: focus countries first in the queue);
--           security.intake_dates_apply_v1(integer, uuid[]) (in-place edit: per-university examined / produced / held by reason in the result);
--           the intake-dates-apply admission rule command (now one statement, so its result is kept as telemetry).
-- Retires: nothing.
--
-- Monitor FAIL MT-20261203-0840-calendar-recovery (S1-Monitor 09:40, Platform Admin 09:43): 16 calendars approved by rule since 07:18, but the 09:26
-- apply wrote 0 calendar-v3 dates.
--   Cause 1: a Rule B qualification row was only made once the apply had given a university calendar rows, and the queue then takes one university
--            every 10 minutes, so none of the 16 had Rule B on (7 pending, 1 held) and month-only intakes could not be dated.
--   Cause 2: the apply's 200 rows went to rows with a page date, the pilot universities' reserved share and focus-ranked universities first; seven newly
--            approved universities outside the focus list (Rhodes College, Loyalist, Ikon, Melbourne Institute of Technology, Edith Cowan College,
--            Gateway, Aesthetics House) were never examined.
-- Fix:
--   1. trigger on pipeline.provider_policy_proposals: when an intake calendar becomes approved (by rule, by checked AI or by a person), the university's
--      Rule B qualification is asked at once (intake_rule_b_qualifications.requested_at); no person step. Universities approved since their last check
--      are asked now (catch-up).
--   2. the Rule B queue takes asked universities first and, among them, universities in the focus countries (setting enrich.focus_countries, AU now).
--   3. the plan takes the first round (intake_dates.provider_share rows) of every university whose calendar was approved after it was last served before
--      anything else, focus countries first.
--   4. the apply reports, per university, rows examined, dates produced and rows held by reason (by_provider); the rule command is one statement so the
--      result is kept in admission_rule_runs.
-- Rule (Platform Admin 09:18): any function change goes repository first. No new cron, no new setting, no number in a command.

create or replace function security.provider_in_focus_country_v1(p_provider uuid) returns boolean
language sql stable security definer set search_path = '' as $fn$
  select coalesce((select k.iso_alpha2 = any (array(select jsonb_array_elements_text(case when jsonb_typeof(s.value) = 'array' then s.value else '[]'::jsonb end)
                                                    from pipeline.platform_toolset_settings s where s.toolset_key = 'pipeline' and s.key = 'enrich.focus_countries'))
                     from catalogue.providers p join ref.countries k on k.id = p.country_id where p.id = p_provider), false)
$fn$;
revoke all on function security.provider_in_focus_country_v1(uuid) from public, anon, authenticated;
comment on function security.provider_in_focus_country_v1(uuid) is 'CF-247 s1555: true when the provider''s country is in the setting enrich.focus_countries (AU first until the Platform Admin changes it).';

update pipeline.platform_toolset_settings
   set used_by = left(coalesce(used_by, '') || case when coalesce(used_by, '') like '%s1555%' then '' else '; intake dates plan and Rule B queue order (s1555)' end, 500), updated_at = now()
 where toolset_key = 'pipeline' and key = 'enrich.focus_countries';

-- 1. Rule B is asked in the same flow as the calendar approval
create or replace function security.intake_calendar_approved_rule_b_v1() returns trigger
language plpgsql security definer set search_path = '' as $fn$
begin
  if new.kind = 'intake_calendar' and new.status = 'approved' and (tg_op = 'INSERT' or old.status is distinct from 'approved') then
    insert into pipeline.intake_rule_b_qualifications(provider_id, requested_at) values (new.provider_id, now())
    on conflict (provider_id) do update set requested_at = now(), updated_at = now();
  end if;
  return null;
end $fn$;
revoke all on function security.intake_calendar_approved_rule_b_v1() from public, anon, authenticated;
comment on function security.intake_calendar_approved_rule_b_v1() is 'CF-247 s1555: an approved intake calendar asks for the university''s Rule B qualification at once (no person step); the qualification job takes asked universities first, focus countries first.';

create or replace trigger provider_policy_proposals_calendar_rule_b after insert or update of status on pipeline.provider_policy_proposals
  for each row execute function security.intake_calendar_approved_rule_b_v1();

-- catch-up: every university whose intake calendar was approved after its last Rule B check is asked now
insert into pipeline.intake_rule_b_qualifications as q(provider_id, requested_at)
select a.provider_id, now()
  from (select z.provider_id, max(z.decided_at) decided_at from pipeline.provider_policy_proposals z
         where z.kind = 'intake_calendar' and z.status = 'approved' group by 1) a
  left join pipeline.intake_rule_b_qualifications x on x.provider_id = a.provider_id
 where x.provider_id is null or x.checked_at is null or x.checked_at < a.decided_at
on conflict (provider_id) do update set requested_at = coalesce(q.requested_at, now()), updated_at = now();

-- 2 to 4. in-place edits behind md5 guards
create or replace function pg_temp.s1555_edit(p_fn regprocedure, p_md5 text, p_old text[], p_new text[]) returns void
language plpgsql as $fn$
declare d text := pg_get_functiondef(p_fn); i int;
begin
  if position('s1555' in d) > 0 then return; end if;  -- already the committed definition
  if md5(d) <> p_md5 then raise exception 's1555 pre-check: % is not the expected definition (md5 %)', p_fn, md5(d); end if;
  for i in 1 .. cardinality(p_old) loop
    if (length(d) - length(replace(d, p_old[i], ''))) / length(p_old[i]) <> 1 then
      raise exception 's1555: fragment % of % does not occur exactly once', i, p_fn;
    end if;
    d := replace(d, p_old[i], p_new[i]);
  end loop;
  execute d;
end $fn$;

select pg_temp.s1555_edit('security.intake_dates_plan_v3(uuid[], integer)'::regprocedure, 'd271939e92325dffebc5bb192d5b99bd',
  array[
    $o$(select max(d.applied_at) from pipeline.course_intake_dates d where d.provider_id = prov.provider_id) served from prov)$o$,
    $o$sets.served, f.rank frank, c.provider_id = any (v_pilot) pilot$o$,
    $o$order by case when q.pdready then 0 when q.pilot and q.pilot_seq <= v_pilot_rows then 1 when not q.pilot then 2 else 3 end,$o$
  ],
  array[
    $n$(select max(d.applied_at) from pipeline.course_intake_dates d where d.provider_id = prov.provider_id) served,
                                 -- s1555: when the university's intake calendar was last approved, and whether it is in a focus country (enrich.focus_countries)
                                 (select max(z.decided_at) from pipeline.provider_policy_proposals z where z.provider_id = prov.provider_id and z.kind = 'intake_calendar' and z.status = 'approved') approved_at,
                                 security.provider_in_focus_country_v1(prov.provider_id) focus_cc from prov)$n$,
    $n$sets.served, f.rank frank, c.provider_id = any (v_pilot) pilot,
           (sets.served is null or sets.served < sets.approved_at) fresh, sets.focus_cc$n$,
    $n$-- s1555 (Platform Admin 3 Dec 2026 09:43): a university whose calendar was approved after it was last served takes its first round before anything else, focus countries first
     order by case when q.fresh and q.rnd = 1 then 0 when q.pdready then 1 when q.pilot and q.pilot_seq <= v_pilot_rows then 2 when not q.pilot then 3 else 4 end,
              case when q.fresh and q.rnd = 1 and not q.focus_cc then 1 else 0 end,$n$
  ]);

select pg_temp.s1555_edit('security.intake_rule_b_qualify_v1()'::regprocedure, '4370ca67e72952aa7bc44eae6c0090f9',
  array[$o$order by (q.requested_at is null), q.requested_at, q.checked_at nulls first$o$],
  array[$n$order by (q.requested_at is null), not security.provider_in_focus_country_v1(q.provider_id), q.requested_at, q.checked_at nulls first  -- s1555: asked first, focus countries first$n$]);

select pg_temp.s1555_edit('security.intake_dates_apply_v1(integer, uuid[])'::regprocedure, 'f7878a421123db2d0f30477a836c8f0d',
  array[
    $o$v_prov int := 0; v_by jsonb := '{}'::jsonb;$o$,
    $o$    v_n := null;
  end loop;$o$,
  $o$  return jsonb_build_object('enabled', true, 'looked_at', v_seen,$o$,
    $o$'selected_courses', coalesce(cardinality(p_course_ids), 0), 'by_next_action', v_by);$o$
  ],
  array[
    $n$v_prov int := 0; v_by jsonb := '{}'::jsonb;
        v_rp uuid[] := '{}'; v_ro text[] := '{}'; v_pp jsonb;  -- s1555: per-university report$n$,
    $n$    -- s1555: each row's university and outcome, for the per-university report (examined, produced, held by reason)
    v_rp := v_rp || p.provider_id;
    v_ro := v_ro || case when p.outcome = 'filled' and v_n = 1 then 'produced' when p.outcome = 'filled' then 'human_decision_required' else coalesce(p.next_action, 'unclassified') end;
    v_n := null;
  end loop;$n$,
    $n$  v_pp := coalesce((select jsonb_agg(jsonb_build_object('provider', left(coalesce(pr.short_name, pr.canonical_name), 60), 'country', k.iso_alpha2, 'examined', s.examined,
                                                       'produced', s.produced, 'held_by_reason', s.held)
                                    order by security.provider_in_focus_country_v1(s.pid) desc, s.examined desc)
                       from (select x.pid, sum(x.n)::int examined, coalesce(sum(x.n) filter (where x.o = 'produced'), 0)::int produced,
                                    coalesce(jsonb_object_agg(x.o, x.n) filter (where x.o <> 'produced'), '{}'::jsonb) held
                               from (select u.pid, u.o, count(*) n from unnest(v_rp, v_ro) u(pid, o) group by 1, 2) x group by x.pid) s
                       join catalogue.providers pr on pr.id = s.pid left join ref.countries k on k.id = pr.country_id), '[]'::jsonb);
  return jsonb_build_object('enabled', true, 'looked_at', v_seen,$n$,
    $n$'selected_courses', coalesce(cardinality(p_course_ids), 0), 'by_next_action', v_by, 'by_provider', v_pp);$n$
  ]);

-- 4. the scheduled apply keeps its result: one statement that applies, then runs the publication read-back as before
create or replace function security.intake_dates_apply_run_v1(p_limit integer) returns jsonb
language plpgsql security definer set search_path = '' as $fn$
declare v jsonb;
begin
  v := security.intake_dates_apply_v1(p_limit);
  perform security.intake_publication_check_v1();
  return v;
end $fn$;
revoke all on function security.intake_dates_apply_run_v1(integer) from public, anon, authenticated;
comment on function security.intake_dates_apply_run_v1(integer) is 'CF-247 s1555: the intake-dates-apply rule as one statement (apply, then the publication read-back), so the apply result with its per-university report is kept in admission_rule_runs.';

update pipeline.admission_rules
   set call_sql = $c$select security.intake_dates_apply_run_v1(security.pipeline_num_v1('batch.intake_dates_apply', 200)::int)$c$
 where rule_code = 'intake-dates-apply'
   and call_sql = $c$select security.intake_dates_apply_v1(security.pipeline_num_v1('batch.intake_dates_apply', 200)::int); select security.intake_publication_check_v1()$c$;

do $post$
declare v_res jsonb;
begin
  if position('s1555' in pg_get_functiondef('security.intake_dates_plan_v3(uuid[], integer)'::regprocedure)) = 0
     or position('s1555' in pg_get_functiondef('security.intake_rule_b_qualify_v1()'::regprocedure)) = 0
     or position('by_provider' in pg_get_functiondef('security.intake_dates_apply_v1(integer, uuid[])'::regprocedure)) = 0 then
    raise exception 's1555 post-check: a function edit is missing';
  end if;
  if not exists (select 1 from pg_trigger where tgname = 'provider_policy_proposals_calendar_rule_b' and tgrelid = 'pipeline.provider_policy_proposals'::regclass) then
    raise exception 's1555 post-check: the approval trigger is missing';
  end if;
  if (select call_sql from pipeline.admission_rules where rule_code = 'intake-dates-apply') not like 'select security.intake_dates_apply_run_v1(%' then
    raise exception 's1555 post-check: the intake-dates-apply command was not updated';
  end if;
  -- the edited planner and apply run (plpgsql checks a query only when it runs): a bounded apply of a few rows of one newly approved university in a
  -- focus country, as Run now does; it returns the per-university report
  v_res := security.intake_dates_apply_v1(5, (select array_agg(c.id) from catalogue.courses c where c.lifecycle_status = 'active' and c.provider_id = (
             select z.provider_id from pipeline.provider_policy_proposals z
              where z.kind = 'intake_calendar' and z.status = 'approved' and security.provider_in_focus_country_v1(z.provider_id)
                and exists (select 1 from catalogue.course_intakes i join catalogue.courses c2 on c2.id = i.course_id where c2.provider_id = z.provider_id and i.status = 'active' and i.start_date is null)
              order by z.decided_at desc limit 1)));
  if coalesce((v_res->>'enabled')::boolean, false) and v_res->'by_provider' is null then raise exception 's1555 post-check: the apply result has no by_provider'; end if;
  raise notice 's1555 post-check: bounded apply %; plan md5 %, rule b md5 %, apply md5 %', v_res,
    md5(pg_get_functiondef('security.intake_dates_plan_v3(uuid[], integer)'::regprocedure)), md5(pg_get_functiondef('security.intake_rule_b_qualify_v1()'::regprocedure)),
    md5(pg_get_functiondef('security.intake_dates_apply_v1(integer, uuid[])'::regprocedure));
end $post$;
