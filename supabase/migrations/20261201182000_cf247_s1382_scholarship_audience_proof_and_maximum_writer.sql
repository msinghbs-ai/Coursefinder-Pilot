-- CF-247 s1382 (S2-Build reader change, integrated by S1-Build with the writer; Platform Admin 29 Nov 2026 14:51 AEDT: "Integrate s1382 including
-- maximum-value writer and criterion propagation"; DW-16, DW-29).
-- The worker (coverage-sweep v1.0.71, sch-audience.ts) now never proves "international" or "both" from a quote that names international students only to exclude
-- them ("Not valid for International students", Kangan Mick Young), and records checks.value_is_maximum when the proven value quote prints the amount or
-- percentage as a ceiling ("up to the value of $500"). The criterion already follows the proof: security.scholarship_ai_facts_v1 writes the student_type
-- criterion only from a proven audience. Two gaps remained in security.scholarship_ai_apply_v1, fixed here by anchored edits:
--   (1) the audience column was written from the raw answer even when the checks did not prove it; now an unproven audience is never written;
--   (2) nothing wrote award_value_is_maximum on the AI path; now, for the scholarship this answer admitted or re-applied, a proven ceiling sets it true
--       (fixed amount or percentage only; never when the value is locked by a person). Only future AI applies change; no existing row is corrected here.
-- G3: not the consumer API (75/48 asserted). Manual locks and the active cron count are asserted unchanged.
-- Replaces: the raw-answer audience write in security.scholarship_ai_apply_v1 (an unproven audience was written).
-- Retires: nothing.
set local lock_timeout = '5s';  -- fixed: lock wait for the function edit

do $t$
declare v_def text; v_n int; r record; v jsonb;
  v_locks bigint := (select count(*) from pipeline.manual_locks); v_jobs bigint := (select count(*) from cron.job where active);
begin
  for r in select * from (values
    (1, $o1$declare e pipeline.scholarship_ai_extractions%rowtype; v_facts jsonb; v_rule jsonb; r jsonb; v_sid uuid; v_aud text;
$o1$,
        $n1$declare e pipeline.scholarship_ai_extractions%rowtype; v_facts jsonb; v_rule jsonb; r jsonb; v_sid uuid; v_aud text;
        v_target uuid; v_max_n int := 0;  -- s1382: the scholarship this answer admitted or re-applied; ceilings recorded
$n1$),
    (2, $o2$  v_aud := case e.answer->>'audience' when 'international' then 'international' when 'both' then 'international_and_domestic' when 'domestic' then 'domestic' else null end;
$o2$,
        $n2$  v_aud := case e.answer->>'audience' when 'international' then 'international' when 'both' then 'international_and_domestic' when 'domestic' then 'domestic' else null end;
  -- s1382: an audience the checks did not prove (a quote that only excludes international students proves nothing) is never written
  if not coalesce((e.checks->>'audience')::boolean, false) then v_aud := null; end if;
$n2$),
    (3, $o3$      v_sid := (r->>'scholarship_id')::uuid;
$o3$,
        $n3$      v_sid := (r->>'scholarship_id')::uuid;
      if coalesce((r->>'admitted')::boolean, false) then v_target := v_sid; end if;  -- s1382
$n3$),
    (4, $o4$      r := security.scholarship_sweep_apply_v1(e.scholarship_id);
$o4$,
        $n4$      r := security.scholarship_sweep_apply_v1(e.scholarship_id);
      v_target := e.scholarship_id;  -- s1382
$n4$),
    (5, $o5$  update pipeline.scholarship_ai_extractions set applied = coalesce(r, '{}'::jsonb) || jsonb_build_object('at', now()) where id = e.id;
$o5$,
        $n5$  -- s1382: a value the checks prove is printed as a ceiling is recorded as a maximum, never inferred; a value a person locked is left alone
  if v_target is not null and coalesce((e.checks->>'value_is_maximum')::boolean, false) then
    update scholarship.scholarships s set award_value_is_maximum = true, updated_at = now()
     where s.id = v_target and s.lifecycle_status = 'active' and s.award_value_type in ('fixed_amount', 'percentage') and s.award_value_is_maximum is distinct from true
       and not exists (select 1 from pipeline.manual_locks k where k.entity = 'scholarship' and k.entity_id = s.id and k.field in ('award_amount', 'award_percentage', 'award_value_type'));
    get diagnostics v_max_n = row_count;
    r := coalesce(r, '{}'::jsonb) || jsonb_build_object('value_is_maximum_set', v_max_n > 0);
  end if;
  update pipeline.scholarship_ai_extractions set applied = coalesce(r, '{}'::jsonb) || jsonb_build_object('at', now()) where id = e.id;
$n5$)
  ) x(n, old, new) order by n loop
    v_def := pg_get_functiondef('security.scholarship_ai_apply_v1(bigint)'::regprocedure);
    if position(r.new in v_def) > 0 then raise notice 's1382 edit %: already applied', r.n; continue; end if;
    v_n := (length(v_def) - length(replace(v_def, r.old, ''))) / length(r.old);
    if v_n <> 1 then raise exception 'guard: fragment % of security.scholarship_ai_apply_v1 found % times', r.n, v_n; end if;
    execute replace(v_def, r.old, r.new);
  end loop;
  v := security.consumer_api_check_v1();
  if jsonb_array_length(coalesce(v->'drift', '[]'::jsonb)) <> 0 or (v->>'functions')::int <> 75 or (v->>'relations')::int <> 48 then
    raise exception 'post-check: the consumer API moved: %', v;
  end if;
  if (select count(*) from pipeline.manual_locks) <> v_locks then raise exception 'post-check: manual locks changed'; end if;
  if (select count(*) from cron.job where active) <> v_jobs then raise exception 'post-check: active job count changed'; end if;
end $t$;
