-- CF-247 s2295 Intakes-FamiliesOfOwnCalendar (approved by COORD-S1, release 479 §1; author lane S1-Build-2; S1-Build numbers, merges and deploys).
-- Generic engine: no country, university, address, course, period name or date.
--   The start writer hands the gate the list of period family words, and the gate holds a row when its page names a family other than the planned one. The writer made that list from the
--   approved calendars of every university, so a plain word on one university's page could count as a family only because another university's calendar uses it as one, and the row was held.
--   The list is now made for each row from its own university's calendars in use, once a university a run. The gate does not change: a page that names another family of its own university's
--   calendars is held as before. The planned period's own family is always on the list, also where its calendar gives the period no number, so no row is held that was not held before.
--   Admit now's re-proof (security.admit_now_intakes_v1) already makes the list from its own university; it is checked here and not changed.
--   A row held for this reason is looked at again only when one of its inputs changes, and none does here; its revisit time is set to now, so that the next named run plans it once more.
--   No start is written by this migration, and no scheduled job writes one: a run that names the courses does.
-- Consumer API: untouched (G3). No table, job, schedule, setting or rule value. Nothing dropped or deleted. No temporary objects. Spend: none.
-- Replaces: security.intake_dates_apply_v1(integer, uuid[]) as s2100 and later releases leave it (three places edited in place; every other line is that definition)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2295-intake-families-own-calendar-contract.spec.mjs; rolled-back database test supabase/tests/s2295_intake_families_own_calendar.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_dates_apply_v1(integer,uuid[])'::regprocedure) is distinct from '9c66783034d0305b9389046079cce944' then
    raise exception 's2295 pre-flight: security.intake_dates_apply_v1 is not the definition this change edits'; end if;
  if (select strpos(prosrc, 'from security.calendar_dated_periods_v2(p_provider) s') from pg_proc where oid = 'security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure) = 0 then
    raise exception 's2295 pre-flight: security.admit_now_intakes_v1 does not make the families from its own university'; end if;
end $pre$;

do $edit$
declare d text := pg_get_functiondef('security.intake_dates_apply_v1(integer,uuid[])'::regprocedure); a text; b text;
begin
  a := $a$ v_fams text[]; v_gate jsonb;  -- s1555: per-university report
$a$;
  b := $b$ v_fams text[]; v_gate jsonb;  -- s1555: per-university report
        v_ownf jsonb := '{}'::jsonb;  -- CF-247 s2295: the period families of each university planned in this run
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2295: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$  -- CF-247 s2094: the period family words the approved calendars use (read from the calendars, never written in code)
  v_fams := array(select distinct regexp_replace(lower(s.period), '[ _-]*[0-9]+$', '')
                    from (select distinct z.provider_id from pipeline.provider_policy_proposals z where z.kind = 'intake_calendar' and z.status = 'approved') pp
                    cross join lateral security.calendar_dated_periods_v2(pp.provider_id) s
                   where s.kind = 'start' and s.period ~ '^[a-z][a-z _-]*[0-9]+$');
$a$;
  b := '';
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2295: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$      v_gate := security.intake_fill_gate_v2(p.intake_id, $a$;
  b := $b$      -- CF-247 s2094, s2295 (release 479 §1): the period family words of the row's own university's calendars in use (read from the calendars, never written in code)
      if not v_ownf ? p.provider_id::text then
        v_ownf := v_ownf || jsonb_build_object(p.provider_id::text, (select coalesce(jsonb_agg(distinct regexp_replace(lower(s.period), '[ _-]*[0-9]+$', '')), '[]'::jsonb)
                                                                       from security.calendar_dated_periods_v2(p.provider_id) s where s.kind = 'start' and s.period ~ '^[a-z][a-z _-]*[0-9]+$'));
      end if;
      v_fams := array(select jsonb_array_elements_text(v_ownf->(p.provider_id::text))
                      union select z.w from (select regexp_replace(lower(btrim(x)), '[ _-]*[0-9]+$', '') w from unnest(coalesce(p.periods, '{}'::text[])) x) z
                       where z.w ~ '^[a-z][a-z _-]*$');  -- the planned period's own, also when its calendar gives it no number; plain words only, as the gate reads the list as patterns
      v_gate := security.intake_fill_gate_v2(p.intake_id, $b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2295: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

-- the rows held for this reason: planned once more at the next named run (a timer only; no outcome, reason or value changes)
update pipeline.course_intake_dates d set next_revisit_at = now() where d.outcome = 'skipped' and d.next_action = 'term_family_not_bound' and d.next_revisit_at is null;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_dates_apply_v1(integer,uuid[])'::regprocedure) is distinct from 'a52eff34cebeb12a57dbbc36ca810401' then
    raise exception 's2295 read-back: security.intake_dates_apply_v1 is not the definition of this change'; end if;
end $post$;
