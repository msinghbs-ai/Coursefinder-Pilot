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
--       - security.intakes_audience_neutral_v1(provider): the university's switched-on intakes version declares page_view type none and no fees or
--         English module is switched on (its start dates are the same for every student; release 113 addendum §3, as s2124);
--       - admit_now_intakes_v1, for a chosen course with no active intake row: the newest successful fields_v1 result of the bound page's own
--         bytes (reader_job_results, evidence_sha256 = content hash) must be fenced by the job that stored it, its intakes read, its printed code
--         the course's own, its international_view JSON true (or the university audience-neutral), and security.read_due_v1 must not find it
--         stale (build_unconfirmed, build_superseded, module_switched_on, rules_changed); otherwise nothing is written and the course stays held
--         NO_INTAKE_ROW until a current read succeeds;
--       - reader_job_admit_intakes_v1, month-only entries: the read's international_view must be JSON true (or the university audience-neutral),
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

create or replace function security.intakes_audience_neutral_v1(p_provider uuid)
returns boolean
language sql
stable security definer
set search_path to ''
as $function$
  -- CF-247 s2126 (release 113 addendum §3): start dates the same for every student: the switched-on intakes version declares page_view type none
  -- (or no type), and no fees or English module of the university is switched on
  select exists (select 1 from pipeline.mapping_module_state s join pipeline.uni_adapter_mapping_versions v on v.provider_id = s.provider_id and v.version = s.active_version
                  where s.provider_id = p_provider and s.module = 'intakes' and s.active_version is not null
                    and jsonb_typeof(v.mapping -> 'page_view') = 'object' and coalesce(v.mapping -> 'page_view' ->> 'type', 'none') = 'none')
     and not exists (select 1 from pipeline.mapping_module_state s where s.provider_id = p_provider and s.active_version is not null and s.module in ('fees', 'english'))
$function$;
revoke all on function security.intakes_audience_neutral_v1(uuid) from public, anon, authenticated;
comment on function security.intakes_audience_neutral_v1(uuid) is
  'CF-247 s2126: true when the university''s switched-on intakes version declares page_view type none and no fees or English module is switched on (audience-neutral start dates, release 113 addendum §3).';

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
$nb$    -- CF-247 s2126 (QA HOLDs #2461 18:27; release 97 §1): a month-only row stands on the read's international view (or an audience-neutral
    -- university) and on the entry's own signed quote or period printing the month followed by exactly the target year, no other year
    elsif r.d is null and r.y is not null and v_mon is not null
          and r.iv is distinct from 'true'::jsonb and not security.intakes_audience_neutral_v1(r.provider_id) then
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
        -- (security.read_due_v1 finds no newer build, configuration or rule), and international (JSON true) unless the university is audience-neutral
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
         and (z.output->'international_view' = 'true'::jsonb or security.intakes_audience_neutral_v1(z.provider_id))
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
