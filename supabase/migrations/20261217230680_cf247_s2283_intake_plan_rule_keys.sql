-- CF-247 s2283 IntakePlan-RuleKeysWakeRows (approved by COORD-S1, release 464 §1; author lane S1-Build-3; S1-Build numbers, merges and deploys).
-- Generic engine: no country, university, address, word or date.
--   The calendar planner sets a refused start aside until one of its inputs changes; the inputs are one fingerprint (calendar, copy, course link, settings, wording). The fill gate reads two
--   rule keys that were not in it, intakes.companion_pages and intakes.year_context_words. When a university's missing key was set, the rows the gate had refused stayed asleep.
--   Now the values of these two keys, as the university resolves them, are part of the fingerprint. Only a university that has a value gets a new one. A row that holds its start already is not
--   looked at again for them. The gate is unchanged: a woken row is judged again by every rule.
-- Consumer API: untouched (G3). No table, job, schedule or setting. Nothing dropped or deleted. No temporary objects. Spend: none. No live row is changed by this migration.
-- Replaces: security.intake_dates_plan_v3 (five places edited in place; every other line is the live definition)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2283-intake-plan-rule-keys-contract.spec.mjs; rolled-back database test supabase/tests/s2283_intake_plan_rule_keys.sql
set local lock_timeout = '5s';  -- fixed: lock wait for the function definition

do $pre$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_dates_plan_v3(uuid[],integer)'::regprocedure) is distinct from 'ebfbf7bf8e7c6a91aba91f04eab09559' then
    raise exception 's2283 pre-flight: security.intake_dates_plan_v3 is not the live definition this change edits'; end if;
end $pre$;

do $edit$
declare d text := pg_get_functiondef('security.intake_dates_plan_v3(uuid[],integer)'::regprocedure); a text; b text;
begin
  a := $a$security.provider_in_focus_country_v1(prov.provider_id) focus_cc from prov)$a$;
  b := $b$security.provider_in_focus_country_v1(prov.provider_id) focus_cc,
                                 -- CF-247 s2283: the values, as the university resolves them, of the rule keys the fill gate reads and nothing else here names (security.intake_fill_gate_v2):
                                 -- when one is set or changed, a row the gate refused is looked at once more. No value: nothing is added and the fingerprint is byte for byte as before
                                 (select coalesce(string_agg(';' || q.k || '=' || md5(x.v::text), '' order by q.k), '') from (values ('companion_pages'), ('year_context_words')) q(k)
                                    cross join lateral (select security.reader_rule_v1(prov.provider_id, 'intakes', q.k, null) v) x
                                   where jsonb_typeof(x.v) = 'array' and x.v <> '[]'::jsonb) rkeys from prov)$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2283: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$q.course_url, q.cal_set, q.fp, q.pdready, q.pdsfx from ($a$;
  b := $b$q.course_url, q.cal_set, q.fp, q.pdready, q.pdsfx, q.rkeys from ($b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2283: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$(sets.served is null or sets.served < sets.approved_at) fresh, sets.focus_cc
$a$;
  b := $b$(sets.served is null or sets.served < sets.approved_at) fresh, sets.focus_cc, sets.rkeys
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2283: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$and d.inputs_fp is not distinct from security.intake_inputs_fp_v1(sets.s, i.evidence_id, c.course_url, v_settings || case when c.provider_id = any (v_near) then ';near=' || v_near_days else '' end || case when c.provider_id = any (v_next) then ';nextcycle=1' else '' end || case when c.provider_id = any (v_resc) then ';rescue=1' else '' end || ';wording=' || security.intake_wording_fp_v1(i.course_id, i.evidence_id) || case when pd.sfx then ';pagedate=1' else '' end)
$a$;
  b := $b$and (d.inputs_fp is not distinct from security.intake_inputs_fp_v1(sets.s, i.evidence_id, c.course_url, v_settings || case when c.provider_id = any (v_near) then ';near=' || v_near_days else '' end || case when c.provider_id = any (v_next) then ';nextcycle=1' else '' end || case when c.provider_id = any (v_resc) then ';rescue=1' else '' end || ';wording=' || security.intake_wording_fp_v1(i.course_id, i.evidence_id) || case when pd.sfx then ';pagedate=1' else '' end || sets.rkeys)
                               -- s2283: a row that holds its start already is not looked at again for these keys: they only decide whether a start may be written
                               or sets.rkeys <> '' and i.start_date is not null and d.inputs_fp is not distinct from security.intake_inputs_fp_v1(sets.s, i.evidence_id, c.course_url, v_settings || case when c.provider_id = any (v_near) then ';near=' || v_near_days else '' end || case when c.provider_id = any (v_next) then ';nextcycle=1' else '' end || case when c.provider_id = any (v_resc) then ';rescue=1' else '' end || ';wording=' || security.intake_wording_fp_v1(i.course_id, i.evidence_id) || case when pd.sfx then ';pagedate=1' else '' end))
$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2283: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  a := $a$|| ';wording=' || security.intake_wording_fp_v1(r.course_id, r.evidence_id) || case when r.pdsfx then ';pagedate=1' else '' end);$a$;
  b := $b$|| ';wording=' || security.intake_wording_fp_v1(r.course_id, r.evidence_id) || case when r.pdsfx then ';pagedate=1' else '' end || case when r.start_date is null then r.rkeys else '' end);$b$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2283: a statement to change is not found exactly once'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

do $post$
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.intake_dates_plan_v3(uuid[],integer)'::regprocedure) is distinct from 'ff6e4d399b98250e3c363281b6ebe389' then
    raise exception 's2283 read-back: security.intake_dates_plan_v3 is not the definition of this change'; end if;
end $post$;
