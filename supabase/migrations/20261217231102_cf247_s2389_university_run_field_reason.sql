-- CF-247 s2389 UniversityRun-FieldReason (named by COORD-S1, release 693, 1 Jan 2027 20:16, under the Platform Admin's answer of 26 Dec 2026, item 2; fault U2 of rehearsal 2; author lane S2-Build).
-- Generic engine: no university, country, address, amount or year.
--   A run that did not read fees or starts, because their settings are not proved on the confirmed reader build, ended with zeros and no number beside "not read": in the report it looked like a pass.
--   (1) The unit's count now holds the reason the run itself gave (for example NOT_READ_NOT_BOUND_TO_BUILD) with the number of courses it stands for. A reason without a number gets that number too, so the
--       report of a whole university shows it. The run's own words are kept in the unit's detail.
--   (2) The whole-university call names such fields beforehand, in the preview and in the answer: not_ready, field and why. It still asks for them: what it asks and writes does not change.
-- Consumer API: untouched (G3). Nothing dropped or deleted. No job, setting, rule or value. Spend: none.
-- Replaces: security.admit_now_read_v1 (md5 0e60277a) and public.svc_admit_now_university_v1 (md5 f16fe806), by exact replacements, each found once in the live definition
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2389-university-run-field-reason-contract.spec.mjs; rolled-back database test supabase/tests/s2389_university_run_field_reason.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definitions

do $edit$
declare
  x record; d text; n text; i integer;
begin
  for x in select * from (values
    ('security.admit_now_read_v1(uuid)', '0e60277aff7b1e6b4f394c6c387c545f', array[
       $a$v_chg bigint; v_chg_read bigint;
begin$a$,
       $a$    -- read: the items of this field's (or both fields') container jobs that came back with a result$a$,
       $a$'read_closed_at', q.closed_at, 'intake_rows', to_jsonb(v_rows)));$a$],
     array[
       $b$v_chg bigint; v_chg_read bigint; v_why text; v_all bigint;  -- CF-247 s2389
begin$b$,
       $b$    -- CF-247 s2389: a field the run did not read says why, in the run's own words, and for how many courses; no reason stands without a number
    v_why := (select r.stage_state->'skipped'->>f from pipeline.university_runs r where r.id = v_run);
    v_all := (select count(*) from catalogue.courses c where c.provider_id = u.provider_id and c.lifecycle_status = 'active' and (u.course_ids is null or c.id = any (u.course_ids)));
    if v_why is not null then o := o || jsonb_build_object('held_by_reason', jsonb_build_object('NOT_READ_' || btrim(split_part(v_why, ':', 1)), v_all));
    elsif jsonb_typeof(o->'held_by_reason') = 'object' then
      o := o || jsonb_build_object('held_by_reason', coalesce((select jsonb_object_agg(h.key, case when jsonb_typeof(h.value) = 'null' then to_jsonb(v_all) else h.value end) from jsonb_each(o->'held_by_reason') h), '{}'::jsonb));
    end if;
    -- read: the items of this field's (or both fields') container jobs that came back with a result$b$,
       $b$'read_closed_at', q.closed_at, 'intake_rows', to_jsonb(v_rows),
                            'read_skipped', (select r.stage_state->'skipped' from pipeline.university_runs r where r.id = v_run)));  -- CF-247 s2389$b$]),
    ('public.svc_admit_now_university_v1(text,uuid,boolean)', 'f16fe806ecc790d6cdc305b21b162a41', array[
       $a$v_bundle uuid; v_out jsonb := '[]'::jsonb;
begin$a$,
       $a$  if p_preview then$a$,
       $a$                              'courses', jsonb_array_length(v_courses), 'skipped', v_skipped);$a$,
       $a$                            'named_course_fields', to_jsonb(v_ask_named), 'courses', jsonb_array_length(v_courses), 'skipped', v_skipped);$a$],
     array[
       $b$v_bundle uuid; v_out jsonb := '[]'::jsonb; v_not_ready jsonb;  -- CF-247 s2389
begin$b$,
       $b$  -- CF-247 s2389: the asked fields a run would not read today, with the run's own reason; they are asked all the same and come back as not read
  select coalesce(jsonb_agg(jsonb_build_object('field', k.key, 'why', k.value) order by k.key), '[]'::jsonb) into v_not_ready
    from jsonb_each_text(coalesce(security.mdg_cycle_module_plan_v1(p_provider, security.reader_build_intended_v1()->>'build')->'skipped', '{}'::jsonb)) k where k.key = any (v_ask_uni || v_ask_named);
  if p_preview then$b$,
       $b$                              'courses', jsonb_array_length(v_courses), 'skipped', v_skipped, 'not_ready', v_not_ready);$b$,
       $b$                            'named_course_fields', to_jsonb(v_ask_named), 'courses', jsonb_array_length(v_courses), 'skipped', v_skipped, 'not_ready', v_not_ready);$b$])
    ) v(f, md5, a, b) loop
    d := pg_get_functiondef(x.f::regprocedure);
    if md5(d) is distinct from x.md5 then raise exception 's2389 pre-flight: % is not the live definition this change reads', x.f; end if;
    n := d;
    for i in 1 .. cardinality(x.a) loop
      if (length(n) - length(replace(n, x.a[i], ''))) / length(x.a[i]) <> 1 then raise exception 's2389: place % of % is not found exactly once', i, x.f; end if;
      n := replace(n, x.a[i], x.b[i]);
    end loop;
    execute n;
    n := pg_get_functiondef(x.f::regprocedure);
    for i in reverse cardinality(x.a) .. 1 loop n := replace(n, x.b[i], x.a[i]); end loop;
    if n is distinct from d then raise exception 's2389 read-back: more than the named places changed in %', x.f; end if;
    if has_function_privilege('anon', x.f, 'execute') or has_function_privilege('authenticated', x.f, 'execute') then raise exception 's2389 read-back: % is open to a caller it should not be', x.f; end if;
  end loop;
end $edit$;
