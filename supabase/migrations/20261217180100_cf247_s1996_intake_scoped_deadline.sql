-- CF-247 s1996 Engine-IntakeScopedDeadline (Platform Admin approval by name, PC-MEL-DEADLINE-20261217, admin #3471, 17 Dec 2026 20:24 AEDT).
-- Fault: a page's one closing date was bound to the course's next start after it, so the February round's January deadline could land on a July intake
--   and a page with several rounds yielded one date. "Never select a deadline by nearest start alone."
-- Change (the container reads, D74 binds; the phrases are configuration):
--   1. Reader rule keys intakes.deadline_due_phrases and intakes.deadline_audience_markers (regex_list, set per university, no global value).
--   2. security.d74_proof_snapshot_v1 (guarded): a 'deadline' block with those rules, only for a university that sets due phrases. No rule: the snapshot,
--      its rules_sha and every field fingerprint stay byte for byte as they are.
--   3. security.d74_field_shas_v1 (guarded): the deadline fingerprint covers that block when present (unchanged otherwise).
--   4. Container (d74-proof.ts scopedDeadlineRows / deadlineProof): each clause "<label> (<intake month> [year] [word]) [qualifier] <due phrase> <date>"
--      is one row with its intake month and the one intake year printed before the label, between the label and the brackets or inside them; no year
--      or two years: not read; a qualifier (an audience) only when it matches the university's markers.
--   5. security.d74_candidate_capture_tg_v1 (guarded): each scoped row is stored as its own deadline candidate (ordinal 2 and on); the page's unscoped
--      date is stored as before (ordinal 1), unless the reading has none.
--   6. security.d74_deadline_proofs_from_candidates_v1 (guarded replacement): a scoped row binds only to the course's one active intake of that year
--      and month, before its start and within d74.deadline_max_days_before_start; none: DEADLINE_INTAKE_NOT_HELD; several: DEADLINE_INTAKE_AMBIGUOUS
--      (an unknown campus is never a wildcard); another year: DEADLINE_INTAKE_YEAR_NOT_TARGET; on or after the start: DEADLINE_NOT_BEFORE_START.
--      Where the university configures scoped deadlines, an unscoped date is held (DEADLINE_NOT_SCOPED_TO_INTAKE). Every other check is unchanged; an
--      unconfigured university is judged exactly as before. Scoped rows take row numbers ordinal*1000+n, so no row already disposed is renumbered.
-- Unchanged: the writer, the batch, locks, the existing interval setting, audience and binding checks, Layer 4, G1 to G4. No job, schedule or spend.
-- No catalogue value: the phrases and markers are reader rules.
-- Replaces: security.d74_proof_snapshot_v1(uuid, integer, jsonb) (8e25119b888858e31a733c75f5e7d5fb, one guarded edit);
--   security.d74_field_shas_v1(jsonb) (99fe6a0fd6c42cae3b6aa11a89c71dda, one guarded edit);
--   security.d74_candidate_capture_tg_v1() (cd6a7b1d7db70f498821e643d3278afc, two guarded edits);
--   security.d74_deadline_proofs_from_candidates_v1(uuid, uuid, integer) (ffbcb725f751638a228fe6d249773f6e, guarded replacement)
-- Retires: nothing
insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('intakes', 'deadline_due_phrases', 'Application-round phrases (intake-scoped deadlines)',
   'Per university: the phrases that introduce an application deadline for a named intake, as in "<label> (<month> <year> intake) <phrase> <date>". When set, each such clause is read with its own intake and a closing date is bound only to that intake. No row: closing dates are read as before.',
   'regex_list', null, 1, 'patterns', 'security.d74_proof_snapshot_v1 / d74-proof.ts scopedDeadlineRows (s1996)', true, 26, 'CF-247 s1996'),
  ('intakes', 'deadline_audience_markers', 'Accepted audience wording before a deadline phrase',
   'Per university: wording that may stand between the intake brackets and the deadline phrase and still mean the international round. Any other wording there (for example a domestic fee type) leaves the clause unread.',
   'regex_list', null, 1, 'patterns', 'd74-proof.ts scopedDeadlineRows (s1996)', true, 27, 'CF-247 s1996')
on conflict (field, rule_key) do nothing;

do $e$
declare d text; a_old text; a_new text;
begin
  -- 2. the snapshot
  if md5(pg_get_functiondef('security.d74_proof_snapshot_v1(uuid,integer,jsonb)'::regprocedure)) <> '8e25119b888858e31a733c75f5e7d5fb' then
    raise exception 's1996: security.d74_proof_snapshot_v1 is not the expected body'; end if;
  d := replace(pg_get_functiondef('security.d74_proof_snapshot_v1(uuid,integer,jsonb)'::regprocedure), chr(13), '');
  a_old := $o$  r := r || jsonb_build_object('rules_sha', encode(sha256(convert_to(r::text, 'UTF8')), 'hex'));$o$;
  a_new := $n$  -- CF-247 s1996: intake-scoped deadlines, only where the university sets its application-round phrases (else nothing is added)
  if jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'deadline_due_phrases', null)) = 'array'
     and jsonb_array_length(security.reader_rule_v1(p_provider, 'intakes', 'deadline_due_phrases', null)) > 0 then
    r := r || jsonb_build_object('deadline', jsonb_build_object(
      'due_phrases', security.reader_rule_v1(p_provider, 'intakes', 'deadline_due_phrases', null),
      'audience_markers', case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'deadline_audience_markers', null)) = 'array'
                               then security.reader_rule_v1(p_provider, 'intakes', 'deadline_audience_markers', null) else '[]'::jsonb end));
  end if;
  r := r || jsonb_build_object('rules_sha', encode(sha256(convert_to(r::text, 'UTF8')), 'hex'));$n$;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's1996: snapshot anchor not found once'; end if;
  execute replace(d, a_old, a_new);

  -- 3. the deadline fingerprint
  if md5(pg_get_functiondef('security.d74_field_shas_v1(jsonb)'::regprocedure)) <> '99fe6a0fd6c42cae3b6aa11a89c71dda' then
    raise exception 's1996: security.d74_field_shas_v1 is not the expected body'; end if;
  d := replace(pg_get_functiondef('security.d74_field_shas_v1(jsonb)'::regprocedure), chr(13), '');
  a_old := $o$    union all select 'deadline', jsonb_build_object('date_formats', p_snapshot->'intakes'->'date_formats'), '[]'::jsonb$o$;
  a_new := $n$    union all select 'deadline', jsonb_build_object('date_formats', p_snapshot->'intakes'->'date_formats')
                                 || case when p_snapshot ? 'deadline' then jsonb_build_object('scoped', p_snapshot->'deadline') else '{}'::jsonb end, '[]'::jsonb  -- s1996$n$;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's1996: fingerprint anchor not found once'; end if;
  execute replace(d, a_old, a_new);

  -- 5. the capture trigger
  if md5(pg_get_functiondef('security.d74_candidate_capture_tg_v1()'::regprocedure)) <> 'cd6a7b1d7db70f498821e643d3278afc' then
    raise exception 's1996: security.d74_candidate_capture_tg_v1 is not the expected body'; end if;
  d := replace(pg_get_functiondef('security.d74_candidate_capture_tg_v1()'::regprocedure), chr(13), '');
  a_old := $o$    elsif x ->> 'field' in ('deadline', 'duration') then
      insert into pipeline.d74_proved_rows$o$;
  a_new := $n$    elsif x ->> 'field' in ('deadline', 'duration') then
      -- CF-247 s1996: each intake-scoped deadline clause is its own candidate (ordinal 2 and on)
      for f in select e from jsonb_array_elements(case when x ->> 'field' = 'deadline' and jsonb_typeof(x -> 'rows') = 'array' then x -> 'rows' else '[]'::jsonb end) e
                where jsonb_typeof(e) = 'object' and coalesce(e ->> 'ordinal', '') ~ '^[0-9]{1,4}$' and (e ->> 'ordinal')::int >= 2 loop
        insert into pipeline.d74_proved_rows (evidence_id, route, reader_version, stored_by_job, provider_id, field, ordinal, reporting_year, evidence_sha256, portable, why,
                                              value, quote, checks, reader_build, rules_sha, proof_version)
        values (new.evidence_id, new.route, new.reader_version, new.job_id, v_prov, 'deadline', (f ->> 'ordinal')::int, v_year, new.evidence_sha256,
                coalesce((x ->> 'portable')::boolean, false), left(x ->> 'why', 300),  -- fixed: the stored reason's length
                coalesce(f -> 'fact', '{}'::jsonb), f -> 'fact' ->> 'quote', coalesce(x -> 'checks', '{}'::jsonb) || coalesce(f -> 'checks', '{}'::jsonb),
                new.reader_build, coalesce(p -> 'field_shas' ->> (x ->> 'field'), p ->> 'rules_sha'), p ->> 'version')
        on conflict do nothing;
      end loop;
      if coalesce(x ->> 'legacy', '') <> 'false' then  -- s1996: the page's own unscoped date, as before, unless the reading has none
      insert into pipeline.d74_proved_rows$n$;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's1996: capture anchor not found once'; end if;
  d := replace(d, a_old, a_new);
  a_old := $o$      on conflict do nothing;
    end if;
  end loop;
  return new;$o$;
  a_new := $n$      on conflict do nothing;
      end if;
    end if;
  end loop;
  return new;$n$;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's1996: capture tail anchor not found once'; end if;
  execute replace(d, a_old, a_new);

  -- 6. the deadline proof
  if md5(pg_get_functiondef('security.d74_deadline_proofs_from_candidates_v1(uuid,uuid,integer)'::regprocedure)) <> 'ffbcb725f751638a228fe6d249773f6e' then
    raise exception 's1996: security.d74_deadline_proofs_from_candidates_v1 is not the expected body'; end if;
end $e$;

create or replace function security.d74_deadline_proofs_from_candidates_v1(p_provider uuid, p_job uuid, p_year integer)
 returns table(evidence_id uuid, row_number bigint, course_id uuid, intake_id uuid, deadline date, quote text, sha256 text, reason text)
 language sql stable security definer set search_path to ''
as $function$
  with pages as (
    select p.*, (p.cand).quote quote, (p.cand).checks ck, (p.cand).ordinal ord0,
           case when pg_input_is_valid((p.cand).value->>'date', 'date') then ((p.cand).value->>'date')::date end read_date,
           -- CF-247 s1996: a clause read with its own intake month and year
           case when coalesce((p.cand).value->>'intake_month', '') ~ '^[0-9]{1,2}$' and coalesce((p.cand).value->>'intake_year', '') ~ '^[0-9]{4}$'
                then ((p.cand).value->>'intake_month')::int end scoped_month,
           case when coalesce((p.cand).value->>'intake_year', '') ~ '^[0-9]{4}$' then ((p.cand).value->>'intake_year')::int end scoped_year
      from security.d74_candidate_rows_pages_v1(p_provider, p_job, 'deadline', p_year) p
  ), target as (
    select pg.*, nxt.start_date next_start,
           (select array_agg(i.id order by i.id) from catalogue.course_intakes i
             where i.course_id = pg.course_id and i.status = 'active' and i.intake_year = p_year and i.start_date = nxt.start_date) intake_ids,
           exists (select from catalogue.course_intakes i where i.course_id = pg.course_id and i.status = 'active' and i.start_date is not null
                     and i.start_date > pg.read_date and i.start_date < nxt.start_date) earlier_start,
           sc.ids scoped_ids, sc.start_date scoped_start
      from pages pg
      left join lateral (select min(i.start_date) start_date from catalogue.course_intakes i
                          where i.course_id = pg.course_id and i.status = 'active' and i.intake_year = p_year and i.start_date > pg.read_date) nxt on true
      left join lateral (select array_agg(i.id order by i.id) ids, min(i.start_date) start_date from catalogue.course_intakes i
                          where pg.scoped_month is not null and i.course_id = pg.course_id and i.status = 'active' and i.intake_year = pg.scoped_year
                            and i.start_date is not null and extract(month from i.start_date)::int = pg.scoped_month) sc on true
  )
  select t.evidence_id, case when t.scoped_month is null then x.ord else t.ord0::bigint * 1000 + x.ord end, t.course_id, x.intake_id, t.read_date, t.quote, t.content_hash,
    case
      when t.storage_path is null or t.content_hash is null or t.evidence_sha256 is distinct from t.content_hash then 'RETAINED_HASH_MISMATCH'
      when (t.ck->>'domestic_view')::boolean then 'DOMESTIC_VIEW_SELECTED'
      when t.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when (t.ck->>'international_view')::boolean is distinct from true then 'INTERNATIONAL_VIEW_UNPROVED'
      when t.read_date is null then 'DEADLINE_DATE_INVALID'
      when not t.printed_exists or (t.ck->>'quote_on_page')::boolean is distinct from true then 'QUOTE_NOT_ON_PAGE'
      when (t.ck->>'date_in_quote')::boolean is distinct from true then 'DATE_NOT_IN_QUOTE'
      when exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = t.course_id
                     and l.field in ('intakes', 'deadline', 'application_deadline')) then 'MANUAL_LOCK'
      -- CF-247 s1996: a configured university's closing date is bound only to the intake its own clause names
      when t.scoped_month is null and coalesce((t.ck->>'scoped_config')::boolean, false) then 'DEADLINE_NOT_SCOPED_TO_INTAKE'
      when t.scoped_month is not null and t.scoped_year is distinct from p_year then 'DEADLINE_INTAKE_YEAR_NOT_TARGET'
      when t.scoped_month is not null and coalesce(cardinality(t.scoped_ids), 0) = 0 then 'DEADLINE_INTAKE_NOT_HELD'
      when t.scoped_month is not null and cardinality(t.scoped_ids) > 1 then 'DEADLINE_INTAKE_AMBIGUOUS'
      when t.scoped_month is not null and t.read_date >= t.scoped_start then 'DEADLINE_NOT_BEFORE_START'
      when t.scoped_month is not null and t.scoped_start - t.read_date > security.pipeline_num_v1('d74.deadline_max_days_before_start', 180) then 'DEADLINE_TOO_FAR_BEFORE_START'
      when t.scoped_month is null and t.next_start is null then 'NO_REPORTING_YEAR_INTAKE_AFTER_DEADLINE'
      when t.scoped_month is null and t.earlier_start then 'DEADLINE_FOR_EARLIER_INTAKE'
      when t.scoped_month is null and t.next_start - t.read_date > security.pipeline_num_v1('d74.deadline_max_days_before_start', 180) then 'DEADLINE_TOO_FAR_BEFORE_START'
      when x.deadline_now is not null and x.deadline_now = t.read_date then 'FIELD_ALREADY_FILLED'
      when x.deadline_now is not null then 'DEADLINE_CONFLICT'
      else 'ROW_VERIFIED' end
  from target t
  cross join lateral (select u.intake_id, u.ord, (select i.application_deadline from catalogue.course_intakes i where i.id = u.intake_id) deadline_now
                        from unnest(coalesce(case when t.scoped_month is null then t.intake_ids when cardinality(t.scoped_ids) = 1 then t.scoped_ids end,
                                             array[null::uuid])) with ordinality u(intake_id, ord)) x
  order by t.evidence_id, 2
$function$;

do $rb$
begin
  if pg_get_functiondef('security.d74_proof_snapshot_v1(uuid,integer,jsonb)'::regprocedure) !~ 'deadline_due_phrases' then raise exception 's1996 read-back: snapshot'; end if;
  if pg_get_functiondef('security.d74_field_shas_v1(jsonb)'::regprocedure) !~ 'jsonb_build_object\(''scoped''' then raise exception 's1996 read-back: fingerprint'; end if;
  if pg_get_functiondef('security.d74_candidate_capture_tg_v1()'::regprocedure) !~ 'coalesce\(x ->> ''legacy'', ''''\) <> ''false''' then raise exception 's1996 read-back: capture'; end if;
  if pg_get_functiondef('security.d74_deadline_proofs_from_candidates_v1(uuid,uuid,integer)'::regprocedure) !~ 'DEADLINE_NOT_SCOPED_TO_INTAKE' then raise exception 's1996 read-back: proof'; end if;
  if (select count(*) from pipeline.reader_rule_keys k where k.field = 'intakes' and k.rule_key in ('deadline_due_phrases', 'deadline_audience_markers')) <> 2 then
    raise exception 's1996 read-back: rule keys'; end if;
end $rb$;
