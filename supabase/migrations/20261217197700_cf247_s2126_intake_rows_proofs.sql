-- CF-247 s2126 Engine-ReaderGateMaintenance: the intake rows Admit now creates for a course with none (s2123) stand only on a signed, current,
-- international read, and a month-only row only on its printed year (S3-Build QA HOLDs on #2461, 21 Dec 2026 18:27, taken as real faults;
-- COORD-S1 release 113 §2; release 97 §1; release 113 addendum §3).
--   * Faults in s2123 (live since 18:38):
--       - reader signature: the standalone phase (security.admit_now_intakes_v1) picked the newest successful item of the bound page from
--         reader_job_item_results, which also returns reusing jobs and never checks the fence;
--       - configuration freshness: that read could come from an older build or configuration (a new version switched on, its read failed);
--       - audience: an absent or null international_view passed (only false was refused);
--       - commencement year: the writer's month-only branch (security.reader_job_admit_intakes_v1) accepted any year beside a month, so a year
--         taken from a fee heading could open a row for another year;
--       - receipt: a month-only row the cycle inserted first had no receipt (Admit now then saw an active row and skipped it).
--   * Fix:
--       - audience (release 115 §1(c), 116 §1(c)): JSON true only, on both paths; false, missing, null and the string "true" are refused
--         (no intakes-only neutral exemption);
--       - admit_now_intakes_v1, for a chosen course with no active intake row: the newest successful fields_v1 result of the bound page's own
--         bytes (reader_job_results, evidence_sha256 = content hash) must be fenced by the job that stored it, its intakes read, its printed code
--         the course's own, its international_view JSON true, and security.read_due_v1 must not find it
--         stale (build_unconfirmed, build_superseded, module_switched_on, rules_changed); otherwise nothing is written and the course stays held
--         NO_INTAKE_ROW until a current read succeeds;
--       - reader_job_admit_intakes_v1, month-only entries: the read's international_view must be JSON true,
--         and the entry's own signed quote or period must print the month followed by exactly the target year, with no other year for the term
--         (security.intake_commencement_year_proof_v1 holds TARGET_YEAR_NOT_COMMENCEMENT or TARGET_YEAR_AMBIGUOUS); otherwise held
--         month_only_audience_not_proved or month_only_year_not_proved. Every month-only row it inserts gets one reversible receipt
--         (admin_control_events intakes/month_only_insert) on that shared path, whichever caller ran it; Admit now no longer writes a second one.
--     Dated entries keep their existing writer checks (typed proofs, locks, fences, identity). No value is written by this migration.
-- G3 untouched. Nothing dropped or deleted. No catalogue value in code. No job, schedule or setting.
-- Replaces: s2123's unsigned, unchecked read selection in admit_now_intakes_v1 and its month-only acceptance in reader_job_admit_intakes_v1
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2126-intake-rows-proofs-contract.spec.mjs; rolled-back database tests supabase/tests/s2126_intake_rows_proofs.sql and supabase/tests/s2123_admit_now_intake_rows.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2126 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2126 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- the governed intake writer: month-only rows on a proved audience and printed year, with their own receipt
select pg_temp.cf_edit_def('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure, 'b22a94f7d28fe64a3e56461a079426d3',
  array[
$oa$           nullif(btrim(x.v->>'campus'), '') campus, nullif(btrim(coalesce(x.v->>'period', '')), '') period, x.v->>'kind' kind, x.v->>'quote' quote,$oa$,
$ob$    elsif r.d is null and r.y is not null and v_mon is not null then$ob$,
$oc$          else v_res := jsonb_build_object('outcome', 'month_only', 'intake_id', v_id, 'month', v_mon, 'year', r.y); v_courses := v_courses || r.course_id; end if;$oc$],
  array[
$na$           nullif(btrim(x.v->>'campus'), '') campus, nullif(btrim(coalesce(x.v->>'period', '')), '') period, x.v->>'kind' kind, x.v->>'quote' quote,
           res.output->'intakes' facts, res.output->'international_view' iv,  -- CF-247 s2126$na$,
$nb$    -- CF-247 s2126 (QA HOLDs #2461 18:27; release 97 §1): a month-only row stands on the read's international view (JSON true) and on the entry's own signed quote or period printing the month followed by exactly the target year, no other year
    elsif r.d is null and r.y is not null and v_mon is not null
          and r.iv is distinct from 'true'::jsonb then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'month_only_audience_not_proved');
    elsif r.d is null and r.y is not null and v_mon is not null
          and (not (coalesce(r.quote, '') ~* ('\m' || to_char(make_date(2000, v_mon, 1), 'FMMonth') || '\M[[:space:],]{0,3}' || r.y::text || '\M')
                    or coalesce(r.period, '') ~* ('\m' || to_char(make_date(2000, v_mon, 1), 'FMMonth') || '\M[[:space:],]{0,3}' || r.y::text || '\M'))
               or security.intake_commencement_year_proof_v1(r.facts, r.quote, array[r.period], r.y) ? 'hold') then
      v_res := jsonb_build_object('outcome', 'held', 'reason', 'month_only_year_not_proved');
    elsif r.d is null and r.y is not null and v_mon is not null then$nb$,
$nc$          else v_res := jsonb_build_object('outcome', 'month_only', 'intake_id', v_id, 'month', v_mon, 'year', r.y); v_courses := v_courses || r.course_id;
            -- CF-247 s2126 (QA HOLD #2461 18:27): one reversible receipt for the row on the shared insert path, whichever caller ran the writer
            insert into pipeline.admin_control_events (area, action, target, detail)
            values ('intakes', 'month_only_insert', v_id::text,
                    jsonb_build_object('contract', 'pilot_write_v1', 'table', 'catalogue.course_intakes', 'field', 'intakes', 'write', 'insert', 'row_id', v_id,
                                       'course_id', r.course_id, 'provider_id', r.provider_id, 'job', p_job, 'evidence_id', r.evidence_id, 'month', v_mon, 'year', r.y,
                                       'period', r.period, 'quote', left(r.quote, 300), 'start_date', null, 'reversible', true,
                                       'reverse', jsonb_build_object('deactivate', v_id),
                                       'decision', 'COORD-S1 releases 111 §1(b) and 113 §2: a month-only entry is a month-only row, no day'));
          end if;$nc$]);

-- Admit now: the read a course with no row takes is signed by its own job, current, and international
select pg_temp.cf_edit_def('security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure, 'c405a7f8ad5a12d29f3ea9d6616cf2c7',
  array[
$od$        from (select distinct on (g.course_id) g.course_id, r.job_id, r.output, c.course_code
                from pipeline.coverage_course_pages g
                join catalogue.courses c on c.id = g.course_id
                join pipeline.reader_job_item_results r on r.evidence_id = g.evidence_id and r.route = 'fields_v1' and r.status = 'ok'
               where g.course_id = any (v_nr) and g.status = 'bound' and g.evidence_id is not null
               order by g.course_id, r.recorded_at desc) z
       where z.output->>'intake_status' = 'read' and upper(coalesce(z.output->>'cricos', '')) = upper(z.course_code)
         and z.output->>'international_view' is distinct from 'false'
       group by z.job_id$od$,
$oe$          if w->>'outcome' in ('admitted', 'month_only') then
            insert into$oe$],
  array[
$nd$        -- CF-247 s2126 (QA HOLDs #2461 18:27): the newest successful result of the bound page's own bytes, fenced by the job that stored it, current
        -- (security.read_due_v1 finds no newer build, configuration or rule), and international (JSON true)
        from (select distinct on (g.course_id) g.course_id, r.job_id, r.output, c.course_code, c.provider_id, g.evidence_id,
                     exists (select 1 from pipeline.reader_job_items i where i.job_id = r.job_id and i.evidence_id = r.evidence_id and i.route = r.route
                               and i.result_reader_version = r.reader_version and i.fenced) signed
                from pipeline.coverage_course_pages g
                join catalogue.courses c on c.id = g.course_id
                join pipeline.evidence_artifacts e on e.id = g.evidence_id
                join pipeline.reader_job_results r on r.evidence_id = g.evidence_id and r.route = 'fields_v1' and r.status = 'ok' and r.evidence_sha256 = e.content_hash
               where g.course_id = any (v_nr) and g.status = 'bound' and g.evidence_id is not null
               order by g.course_id, r.recorded_at desc) z
       where z.signed and z.output->>'intake_status' = 'read' and upper(coalesce(z.output->>'cricos', '')) = upper(z.course_code)
         and z.output->'international_view' = 'true'::jsonb
         and coalesce(security.read_due_v1(z.course_id, z.evidence_id, 'fields_v1', 'intakes') ->> 'why', '')
             not in ('build_unconfirmed', 'build_superseded', 'module_switched_on', 'rules_changed')
       group by z.job_id$nd$,
$ne$          if w->>'outcome' = 'month_only' then
            -- CF-247 s2126: the writer keeps the month-only row's receipt (one per row, whichever caller ran it)
            v_receipts := v_receipts + 1; v := security.admit_now_hold_v1(v, 'MONTH_ONLY_NO_DAY');
          elsif w->>'outcome' = 'admitted' then
            insert into$ne$]);

-- read-back
do $rb$
declare w text := pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure);
        a text := pg_get_functiondef('security.admit_now_intakes_v1(uuid,uuid[],uuid,uuid)'::regprocedure);
begin
  if strpos(w, 'month_only_year_not_proved') = 0 or strpos(w, 'month_only_audience_not_proved') = 0 or strpos(w, '''month_only_insert''') = 0 then
    raise exception 's2126 read-back: the writer does not prove a month-only row'; end if;
  if strpos(a, 'join pipeline.reader_job_results r on r.evidence_id = g.evidence_id') = 0 or strpos(a, 'where z.signed and') = 0
     or strpos(a, 'security.read_due_v1(z.course_id, z.evidence_id, ''fields_v1'', ''intakes'')') = 0 then
    raise exception 's2126 read-back: Admit now does not check the read it takes'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2126 read-back: build drift is not empty'; end if;
end $rb$;

-- CF-247 s2127 Engine-ReaderGateMaintenance: a calendar date is written only for a course whose level the calendar's declared scope holds, and a
-- governed, reversible correction for an intake row the page writer inserted on a calendar date outside that scope (COORD-S1 release 115 item 1(a)
-- and 1(b); S3-FIELDCONFIG-2 19:16, RMIT 119171D).
--   * Fault (live 21 Dec 19:26): the container gives a month-only entry ("July") the date of its official calendar's period (Rule B) and stamps the
--     scope the intakes configuration declares for that calendar (calendar.scope.levels). The governed writer (security.reader_job_admit_intakes_v1)
--     never checked that scope, so an Advanced Diploma page printing "July" took the higher-education calendar's day (row ea89484b, 2027-07-19),
--     and both consumers show it. No governed route could take it back: the intake-date withdraw routes only know rows the dates process filled.
--   * Fix:
--       - security.calendar_level_in_scope_v1(course, scope): null when the scope declares no levels or names the course's own study level code
--         (ref.study_levels.code, exactly); otherwise calendar_out_of_level_scope, or calendar_scope_level_unrecognised when the scope's levels hold
--         a word that is no study level code (the course cannot be proved inside it: a gap, not a guess; the configuration names the codes);
--       - security.intakes_calendar_scope_v1(provider): the switched-on intakes version's declared calendar scope;
--       - the writer: a calendar date (entry kind month or session, with a stamped calendar scope) for a course the scope does not prove is dropped
--         before any write: the entry is then a month-only entry (its month from the entry's own quote when the period names none) under s2126's
--         audience and printed-year proofs, or held with the scope reason; the row reports calendar_date_dropped;
--       - the calendar fill gate (security.intake_fill_gate_v2, used by the dates writer and Admit now's re-proof): held by the same reason when the
--         university's switched-on intakes scope does not prove the course's level;
--       - security.intake_row_correct_v1(intake, reason, lane): for one active dated row the page writer inserted (its own source and dated page
--         key, not a dates-process fill, no manual lock), when the newest signed read of the row's own evidence (result fenced by its own job, the
--         stored bytes) gives that date as a calendar date under a scope that does not prove the course's level: the row is withdrawn under a
--         write fence, one reversible receipt keeps the whole previous row (intakes/intake_row_correct, reverse: reactivate), the same signed read
--         is re-admitted through the governed writer for that course only (a proved month-only row, else held), both consumers are published and
--         read back. Any other case is refused with its reason and a refusal event; nothing changes.
--   * S3-Build QA HOLDs on #2464 at bd390ecc (21 Dec 2026 21:20), taken as real faults:
--       - levels of another shape (a scalar word, an object) are malformed configuration: unrecognised, never "no scope";
--       - one rule for the writer, the fill gate and the correction (security.intake_calendar_date_fault_v1): a calendar date (kinds month, session,
--         row, named: the container dates them only from the calendar) stands only when the stamped scope and the switched-on scope both prove the level;
--       - the correction takes the newest signed read first, then requires its printed code to be the course's own and exactly one entry of it to be
--         the row's own (date and campus as the writer keyed it); none is no_entry_for_row, several is ambiguous_entry;
--       - the read-back is ok only when both consumers answer with the course item and each shows the date exactly when another active row still
--         holds it (security.intake_correct_readback_v1).
--     Locks, fences, identity, typed proofs and Layer 4 are unchanged. No catalogue value in code: the levels are the configuration's own.
-- No value is written by this migration. G3 untouched (the read-back only reads the v3 copy, as security.intake_readback_v1). Nothing dropped or
-- deleted. No job, schedule or setting.
-- Replaces: the writer's and the calendar fill gate's acceptance of a calendar date with no level-scope check
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2127-calendar-level-scope-contract.spec.mjs; rolled-back database test supabase/tests/s2127_calendar_level_scope.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function security.calendar_level_in_scope_v1(p_course uuid, p_scope jsonb)
returns text
language sql
stable security definer
set search_path to ''
as $function$
  -- CF-247 s2127 (release 115 item 1(a)): null when the declared calendar scope names no levels or names the course's own study level code;
  -- otherwise the reason the calendar's date cannot be the course's. Omitted levels (no scope, no levels key, JSON null, an empty list) declare
  -- no level limit; a scope or levels value of any other shape (a scalar word, an object) is malformed configuration: unrecognised (QA HOLD
  -- #2464 21:20, release 116 §1(a))
  select case
    when p_scope is null or jsonb_typeof(p_scope) = 'null' then null
    when jsonb_typeof(p_scope) <> 'object' then 'calendar_scope_level_unrecognised'
    when coalesce(jsonb_typeof(p_scope -> 'levels'), 'null') = 'null' then null
    when jsonb_typeof(p_scope -> 'levels') <> 'array' then 'calendar_scope_level_unrecognised'
    when jsonb_array_length(p_scope -> 'levels') = 0 then null
    when exists (select 1 from catalogue.courses c join ref.study_levels sl on sl.id = c.study_level_id
                  where c.id = p_course and (p_scope -> 'levels') ? sl.code) then null
    when exists (select 1 from jsonb_array_elements(p_scope -> 'levels') l
                  where jsonb_typeof(l) <> 'string' or not exists (select 1 from ref.study_levels s where s.code = l #>> '{}')) then 'calendar_scope_level_unrecognised'
    else 'calendar_out_of_level_scope' end
$function$;
revoke all on function security.calendar_level_in_scope_v1(uuid, jsonb) from public, anon, authenticated;
comment on function security.calendar_level_in_scope_v1(uuid, jsonb) is
  'CF-247 s2127: null when a declared calendar scope proves the course''s study level (no levels declared, or its own ref.study_levels code listed); else calendar_out_of_level_scope or calendar_scope_level_unrecognised.';

create or replace function security.intakes_calendar_scope_v1(p_provider uuid)
returns jsonb
language sql
stable security definer
set search_path to ''
as $function$
  -- CF-247 s2127: the calendar scope the university's switched-on intakes version declares (null when none)
  select v.mapping -> 'calendar' -> 'scope'
    from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions v on v.provider_id = s.provider_id and v.version = s.active_version
   where s.provider_id = p_provider and s.module = 'intakes' and s.active_version is not null
$function$;
revoke all on function security.intakes_calendar_scope_v1(uuid) from public, anon, authenticated;
comment on function security.intakes_calendar_scope_v1(uuid) is
  'CF-247 s2127: the calendar scope (calendar.scope) declared by the university''s switched-on intakes version, or null.';

create or replace function security.intake_calendar_date_fault_v1(p_course uuid, p_provider uuid, p_entry jsonb)
returns text
language sql
stable security definer
set search_path to ''
as $function$
  -- CF-247 s2127 (QA HOLD #2464 21:20): one rule for the writer and the correction. An entry the container dated from the official calendar
  -- (Rule B: kinds month, session, row and named take a date only from the calendar) stands only when both the scope stamped on the entry and
  -- the scope the university's switched-on intakes version declares prove the course's level (the fill gate reads the switched-on scope too)
  select case
    when nullif(btrim(coalesce(p_entry ->> 'date', '')), '') is null or coalesce(p_entry ->> 'kind', '') not in ('month', 'session', 'row', 'named') then null
    else coalesce(security.calendar_level_in_scope_v1(p_course, p_entry -> 'calendar_scope'),
                  security.calendar_level_in_scope_v1(p_course, security.intakes_calendar_scope_v1(p_provider))) end
$function$;
revoke all on function security.intake_calendar_date_fault_v1(uuid, uuid, jsonb) from public, anon, authenticated;
comment on function security.intake_calendar_date_fault_v1(uuid, uuid, jsonb) is
  'CF-247 s2127: for an intake entry dated from the official calendar, the scope reason (stamped scope, then the switched-on scope) why that date cannot be the course''s; null when both prove its level or the entry is not a calendar date.';

create or replace function security.intake_correct_readback_v1(p_date date, p_still boolean, p_web jsonb, p_zoho jsonb)
returns jsonb
language sql
immutable
set search_path to ''
as $function$
  -- CF-247 s2127 (QA HOLD #2464 21:20): the correction's both-consumer read-back. Each consumer must answer with its course item; the date must
  -- show exactly when another active row of the course still holds it. A failed or missing answer is never ok.
  with a as (
    select jsonb_typeof(p_web -> 'item') = 'object' and not (p_web ? 'error') web_ok,
           jsonb_typeof(p_zoho -> 'item') = 'object' and not (p_zoho ? 'error') zoho_ok,
           exists (select 1 from jsonb_array_elements(case when jsonb_typeof(p_web #> '{item,intakes}') = 'array' then p_web #> '{item,intakes}' else '[]'::jsonb end) t
                    where t ->> 'start_date' = p_date::text) web_shows,
           exists (select 1 from jsonb_array_elements(case when jsonb_typeof(p_zoho #> '{item,intakes}') = 'array' then p_zoho #> '{item,intakes}' else '[]'::jsonb end) t
                    where t ->> 'start_date' = p_date::text) zoho_shows)
  select jsonb_build_object('another_active_row_holds_date', coalesce(p_still, false),
                            'website_answered', coalesce(web_ok, false), 'zoho_answered', coalesce(zoho_ok, false),
                            'website_shows_date', web_shows, 'zoho_shows_date', zoho_shows,
                            'ok', coalesce(web_ok, false) and coalesce(zoho_ok, false) and p_still is not null
                                  and web_shows = p_still and zoho_shows = p_still)
    from a
$function$;
revoke all on function security.intake_correct_readback_v1(date, boolean, jsonb, jsonb) from public, anon, authenticated;
comment on function security.intake_correct_readback_v1(date, boolean, jsonb, jsonb) is
  'CF-247 s2127: the intake correction''s both-consumer read-back verdict: ok only when Website and Zoho both answer with the course item and each shows the date exactly when another active row still holds it.';

create or replace function pg_temp.cf_edit_def(p_sig regprocedure, p_md5 text, p_old text[], p_new text[])
returns void language plpgsql as $f$
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2127 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> 1 then raise exception 's2127 pre-check: %: fragment % must occur exactly once (found %)', p_sig, i, v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  execute v_def;
end $f$;

-- (a) the governed intake writer: a calendar date outside the declared level scope is dropped before any write (after s2126)
select pg_temp.cf_edit_def('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure, '92cd64f5fdf36d2a7024efeab2d8dda9',
  array[
$oa$v_mon int;  -- CF-247 s2123$oa$,
$ob$res.output->'international_view' iv,  -- CF-247 s2126$ob$,
$oc$    if not r.active then v_res := jsonb_build_object('outcome', 'held', 'reason', 'module_not_active');$oc$,
$od$    v_out := v_out || jsonb_build_array(jsonb_build_object('course_id', r.course_id, 'date', r.d, 'campus', r.campus) || v_res);$od$],
  array[
$na$v_mon int;  -- CF-247 s2123
        v_cs text;  -- CF-247 s2127$na$,
$nb$res.output->'international_view' iv,  -- CF-247 s2126
           x.v->'calendar_scope' cscope,  -- CF-247 s2127$nb$,
$nc$    -- CF-247 s2127 (release 115 item 1(a)): a calendar date (a month or session entry dated from the official calendar, carrying the scope its
    -- configuration declares) stands only for a course whose study level that scope names; otherwise the date is dropped before any write and the
    -- entry is a month-only entry (its month from its own quote when the period names none) under the month-only proofs, or held by the reason.
    -- The stamped scope and the switched-on scope must both prove the level, the same rule as the fill gate (QA HOLD #2464 21:20)
    v_cs := case when r.d is not null
                 then security.intake_calendar_date_fault_v1(r.course_id, r.provider_id,
                        jsonb_build_object('date', r.d, 'kind', r.kind, 'calendar_scope', r.cscope)) end;
    if v_cs is not null then
      r.d := null;
      v_mon := coalesce(v_mon, (select min(m) from generate_series(1, 12) m
                                 where lower(coalesce(r.quote, '')) ~ ('\m' || lower(to_char(make_date(2000, m, 1), 'FMMonth')) || '\M') having count(*) = 1));
    end if;
    if not r.active then v_res := jsonb_build_object('outcome', 'held', 'reason', 'module_not_active');
    elsif v_cs is not null and (r.y is null or v_mon is null) then v_res := jsonb_build_object('outcome', 'held', 'reason', v_cs);$nc$,
$nd$    v_out := v_out || jsonb_build_array(jsonb_build_object('course_id', r.course_id, 'date', r.d, 'campus', r.campus) || v_res
                                        || case when v_cs is not null then jsonb_build_object('calendar_date_dropped', v_cs) else '{}'::jsonb end);  -- CF-247 s2127$nd$]);

-- (a) the calendar fill gate: the same scope, from the university's switched-on intakes version
select pg_temp.cf_edit_def('security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)'::regprocedure, '457f5adddde1158dfcab2884839931ab',
  array[
$oe$  if i.course_id is null then return jsonb_build_object('hold', 'INTAKE_ROW_NOT_FOUND'); end if;$oe$],
  array[
$ne$  if i.course_id is null then return jsonb_build_object('hold', 'INTAKE_ROW_NOT_FOUND'); end if;
  -- CF-247 s2127 (release 115 item 1(a)): a calendar date only for a course whose study level the declared calendar scope names
  if security.calendar_level_in_scope_v1(i.course_id, security.intakes_calendar_scope_v1(i.provider_id)) is not null then
    return jsonb_build_object('hold', upper(security.calendar_level_in_scope_v1(i.course_id, security.intakes_calendar_scope_v1(i.provider_id))));
  end if;$ne$]);

-- (b) the governed, reversible correction of a page-writer row dated from a calendar outside its scope
create or replace function security.intake_row_correct_v1(p_intake uuid, p_reason text, p_lane text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- CF-247 s2127 (release 115 item 1(b)): withdraw one active dated row the page writer inserted when the signed read it came from proves its date is
-- a calendar date outside the declared level scope; keep the whole previous row in one reversible receipt; re-admit the same signed read for that
-- course through the governed writer (a proved month-only row, else held); publish and read both consumers back. Anything else is refused.
declare i catalogue.course_intakes; c catalogue.courses; v_why text; v_job uuid; v_out jsonb; v_ent jsonb; v_fault text; v_f jsonb; v_event bigint;
        v_w jsonb; v_pub jsonb; w jsonb; z jsonb; v_still boolean; v_n int; v_ent_t text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501';
  end if;
  if nullif(btrim(p_reason), '') is null or nullif(btrim(p_lane), '') is null then
    raise exception 'INVALID_INPUT: a reason and the lane are required' using errcode = '22023';
  end if;
  loop  -- one pass; each check leaves with its reason
    select * into i from catalogue.course_intakes where id = p_intake for update;
    if i.id is null then v_why := 'unknown_row'; exit; end if;
    if i.status is distinct from 'active' then v_why := 'not_active'; exit; end if;
    if i.start_date is null then v_why := 'no_date'; exit; end if;
    select * into c from catalogue.courses where id = i.course_id;
    -- only a row the page writer inserted (its own source and dated page key); the dates process's fills have their own withdraw routes
    if i.source_id is distinct from security.coverage_sweep_source(c.provider_id)
       or strpos(coalesce(i.source_intake_key, ''), ':page:' || i.start_date::text || ':') = 0 then v_why := 'not_a_page_writer_row'; exit; end if;
    if exists (select 1 from pipeline.course_intake_dates d where d.intake_id = i.id) then v_why := 'use_intake_date_withdraw'; exit; end if;
    if exists (select 1 from pipeline.manual_locks m where m.entity = 'course' and m.entity_id = i.course_id and m.field in ('intakes', 'all')) then
      v_why := 'locked'; exit; end if;
    -- the fault, proved from the read the row came from (QA HOLDs #2464 21:20): first the newest successful fields_v1 result of the row's own
    -- stored bytes, fenced by its own job (an older read that still holds the date never authorises a correction the newest one does not);
    select r.job_id, r.output into v_job, v_out
      from pipeline.reader_job_results r join pipeline.evidence_artifacts e on e.id = r.evidence_id and r.evidence_sha256 = e.content_hash
     where r.evidence_id = i.evidence_id and r.route = 'fields_v1' and r.status = 'ok'
       and exists (select 1 from pipeline.reader_job_items it where it.job_id = r.job_id and it.evidence_id = r.evidence_id and it.route = r.route
                     and it.result_reader_version = r.reader_version and it.fenced)
     order by r.recorded_at desc limit 1;
    if v_job is null then v_why := 'no_signed_read'; exit; end if;
    -- then that read prints the course's own code (a shared page's entry for another course never withdraws this row);
    if upper(coalesce(v_out->>'cricos', '')) <> upper(coalesce(c.course_code, ''))
       and not exists (select 1 from jsonb_array_elements_text(case when jsonb_typeof(v_out->'cricos_codes') = 'array' then v_out->'cricos_codes' else '[]'::jsonb end) cc
                        where upper(cc) = upper(c.course_code)) then
      v_why := 'identity_not_proved'; exit;
    end if;
    -- then exactly one entry of that read is the row's own: its date and its campus as the writer keyed it (no campus: 'all'); none or several
    -- (another campus's entry, an ambiguous pair) is refused
    select count(*), min(x::text) into v_n, v_ent_t
      from jsonb_array_elements(case when jsonb_typeof(v_out->'intakes') = 'array' then v_out->'intakes' else '[]'::jsonb end) x
      left join lateral (select cp.id from catalogue.campuses cp
                          where cp.provider_id = c.provider_id and cp.status = 'active' and lower(cp.name) = lower(nullif(btrim(x->>'campus'), '')) limit 1) cp on true
     where x->>'date' = i.start_date::text and coalesce(cp.id::text, 'all') = coalesce(i.campus_id::text, 'all');
    if v_n = 0 then v_why := 'no_entry_for_row'; exit; end if;
    if v_n > 1 then v_why := 'ambiguous_entry'; exit; end if;
    v_ent := v_ent_t::jsonb;
    -- and that entry is a calendar date the stamped or the switched-on scope does not prove for the course's level (the writer's own rule)
    v_fault := security.intake_calendar_date_fault_v1(i.course_id, c.provider_id, v_ent);
    if v_fault is null then v_why := 'no_fault_proved'; exit; end if;
    -- the write, under the course's intakes fence
    v_f := security.mdg_governed_begin_v1('intake_correct:' || i.id, array[i.course_id], array['intakes'], null);
    if not (coalesce(v_f->'claimed', '[]'::jsonb) ? i.course_id::text) then
      perform security.mdg_governed_end_v1(v_f, 'intake_correct_fenced'); v_why := 'fenced'; exit;
    end if;
    perform security.mdg_present_v1(v_f);
    update catalogue.course_intakes set status = 'withdrawn' where id = i.id;
    insert into pipeline.admin_control_events (area, action, target, detail)
    values ('intakes', 'intake_row_correct', i.id::text,
            jsonb_build_object('contract', 'pilot_write_v1', 'by', p_lane, 'reason', p_reason, 'table', 'catalogue.course_intakes', 'field', 'intakes',
                               'write', 'withdraw', 'row_id', i.id, 'course_id', i.course_id, 'provider_id', c.provider_id, 'fault', v_fault,
                               'job', v_job, 'evidence_id', i.evidence_id, 'entry', v_ent, 'before', to_jsonb(i), 'after', jsonb_build_object('status', 'withdrawn'),
                               'reversible', true, 'reverse', jsonb_build_object('reactivate', i.id),
                               'decision', 'COORD-S1 release 115 item 1(b): a calendar date outside the declared level scope is withdrawn through a governed route'))
    returning id into v_event;
    -- the same signed read, re-admitted for this course only: the out-of-scope date is now dropped (a proved month-only row, else held)
    v_w := security.reader_job_admit_intakes_v1(v_job, v_f || jsonb_build_object('scope_courses', jsonb_build_array(i.course_id)));
    perform security.mdg_governed_end_v1(v_f, 'intake_correct');
    v_pub := security.gdam_publish_v1(array[i.course_id], 'courses', 'intakes');
    -- both consumers: the withdrawn date no longer shows unless another active row of the course holds it
    v_still := exists (select 1 from catalogue.course_intakes o where o.course_id = i.course_id and o.status = 'active' and o.start_date = i.start_date);
    begin w := public.website_v3_course(c.course_code, 'IN'); exception when others then w := null; end;
    begin z := public.zoho_v3_course(c.course_code); exception when others then z := null; end;
    -- QA HOLD #2464 21:20: ok only when both consumers answer and each shows the date exactly when another active row still holds it
    return jsonb_build_object('corrected', true, 'intake_id', i.id, 'course_id', i.course_id, 'fault', v_fault, 'receipt', v_event, 'job', v_job,
                              'previous', to_jsonb(i), 'rewrite', coalesce(v_w->'rows', '[]'::jsonb), 'publish', v_pub,
                              'consumers', security.intake_correct_readback_v1(i.start_date, v_still, w, z)
                                           || jsonb_build_object('publisher', v_pub->>'publisher'));
  end loop;
  insert into pipeline.admin_control_events (area, action, target, detail)
  values ('intakes', 'intake_row_correct_refused', p_intake::text, jsonb_build_object('reason', v_why, 'lane', p_lane, 'note', p_reason, 'fault', v_fault));
  return jsonb_build_object('corrected', false, 'intake_id', p_intake, 'refused', v_why);
end $function$;
revoke all on function security.intake_row_correct_v1(uuid, text, text) from public, anon, authenticated;
comment on function security.intake_row_correct_v1(uuid, text, text) is
  'CF-247 s2127 (release 115 item 1(b)): withdraw one page-writer intake row whose calendar date its own signed read places outside the declared level scope; one reversible receipt (intakes/intake_row_correct), re-admit through the governed writer, publish, both-consumer read-back.';

-- read-back
do $rb$
declare w text := pg_get_functiondef('security.reader_job_admit_intakes_v1(uuid,jsonb)'::regprocedure);
        g text := pg_get_functiondef('security.intake_fill_gate_v2(uuid,text[],text,text,boolean,text[],integer)'::regprocedure);
begin
  if strpos(w, 'security.intake_calendar_date_fault_v1(r.course_id, r.provider_id,') = 0 or strpos(w, 'calendar_date_dropped') = 0
     or strpos(w, 'month_only_year_not_proved') = 0 then
    raise exception 's2127 read-back: the writer does not check the calendar level scope'; end if;
  if strpos(w, 'security.intake_calendar_date_fault_v1(r.course_id, r.provider_id,') > strpos(w, 'if not r.active then') then
    raise exception 's2127 read-back: the scope check does not come before the writer''s outcomes'; end if;
  if strpos(g, 'security.intakes_calendar_scope_v1(i.provider_id)') = 0 then raise exception 's2127 read-back: the fill gate does not check the scope'; end if;
  if to_regprocedure('security.intake_row_correct_v1(uuid,text,text)') is null then raise exception 's2127 read-back: no correction route'; end if;
  -- QA HOLDs #2464 21:20: malformed levels are unrecognised; the read-back verdict needs both consumers
  if security.calendar_level_in_scope_v1(null, '{"levels": "s2127"}'::jsonb) is distinct from 'calendar_scope_level_unrecognised'
     or security.calendar_level_in_scope_v1(null, '{"levels": {"s2127": true}}'::jsonb) is distinct from 'calendar_scope_level_unrecognised'
     or security.calendar_level_in_scope_v1(null, '{}'::jsonb) is not null then
    raise exception 's2127 read-back: the level-scope helper does not tell omitted from malformed levels'; end if;
  if (security.intake_correct_readback_v1(current_date, true, null, '{"item": {"intakes": []}}'::jsonb) ->> 'ok')::boolean
     or (security.intake_correct_readback_v1(current_date, false, '{"item": {"intakes": []}}'::jsonb, null) ->> 'ok')::boolean
     or not (security.intake_correct_readback_v1(current_date, false, '{"item": {"intakes": []}}'::jsonb, '{"item": {"intakes": []}}'::jsonb) ->> 'ok')::boolean then
    raise exception 's2127 read-back: the consumer read-back verdict is wrong'; end if;
  if exists (select from security.d74_build_drift_v1()) then raise exception 's2127 read-back: build drift is not empty'; end if;
end $rb$;
