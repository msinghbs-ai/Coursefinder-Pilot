-- CF-247 s2000 fee integrity: three packages approved by name by the Platform Admin, 17 Dec 2026 23:13 AEDT, released together to save CI cycles.
--
-- A. Engine-FeeFirstYearBasisIntegrity ("Correct first-year tuition classification across official and companion pages. Never classify explicitly
--    stated first-year tuition as annual.")
--    Fault: 15 Melbourne 2027 fees are live as annual although the amount's own quote reads "Indicative first year fee" (written 11 Dec); the
--    container proves such an amount as a year (basis_proved) and the official-page path admits it as annual.
--    1. Reader rule key fees.first_year_patterns (regex_list; provider rows beside the platform's global rows): wording that states a first-year fee.
--    2. security.d74_fee_first_year_v1(provider, quote): the quote matches the university's or the platform's first-year wording (or s1997's companion
--       wording).
--    3. security.d74_fee_proofs_from_candidates_v1 (guarded replacement): any row whose quote states a first-year fee is proved first_year by that
--       wording and never annual; companion rows keep s1997's rule (first-year wording or held). Other rows are judged as before.
--    4. security.d74_fee_proofs_pick_v1 (guarded edit): the database proof paths (stored chunks and D74's own proof) never hand a first-year quote to
--       the writer as a year: a verified row's period becomes first_year.
--    5. security.fee_first_year_correct_v1(provider, year, limit, reason): a bounded, receipt-backed correction of live rows written as annual whose own
--       proved quote states a first-year fee and the same amount. Through the canonical writer (security.native_fee_admit_v1: gates, locks, fence,
--       publication, read-back): the first-year row is admitted under its own key, then the annual row is superseded, recorded in
--       pipeline.field_supersessions; if either step fails both roll back. Manual locks hold. Nothing is annualised; the amount is unchanged.
-- B. Engine-FeeScheduleCohortCopyParity
--    Fault: security.brain_fee_schedule_cohort_v1 marks a schedule by the newest copy tagged to the university, while the step (s1993) prefers the
--    registration's own form and accepts an untagged own-host copy; the cohort never opens a gap for the genuine PDF (Melbourne c929065c).
--    6. The cohort chooses its copy exactly as the step does (own form first, untagged own-host copies included) and pins it in the gap's evidence
--       (sha256), so the step reads the same copy. A registration whose chosen copy changes opens one new gap (its marker changes); nothing else.
-- C. Engine-FeeScheduleHeadingRules
--    Fault: fee-schedule-etl proves a schedule's year and audience only from one heading of up to three lines holding the year, "international", a fee
--    word and the period; a table whose audience is stated only by the document's own title (Melbourne Table 6) can never be proved.
--    7. Reader rule key fees.schedule_document_audience_patterns (regex_list, per university): wording in the document's opening section (the rows
--       before its first table row) that proves the audience. The year (only the target year), fee word and period stay in the table's own heading.
--       (Edge function fee-schedule-etl, same release.)
-- No catalogue value in code: wording is configuration. No job, schedule or spend. Admission stays through the existing routes.
-- Replaces: security.d74_fee_proofs_from_candidates_v1(uuid, uuid, integer) (d80ceed2e757167477c125352acdccb8, guarded replacement);
--   security.d74_fee_proofs_pick_v1(uuid, uuid, integer) (3f418c79bd86863f6a8a54f10b32f6b9, two guarded edits);
--   security.brain_fee_schedule_cohort_v1() (28822fbd6bdf1eec98567f8c0ac232d1, two guarded edits)
-- Retires: nothing
insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('fees', 'first_year_patterns', 'First-year fee wording',
   'Wording that states an amount is the first year''s fee. Such an amount is written first-year, never annual. Platform rows apply to every university beside its own.',
   'regex_list', null, 1, 'patterns', 'security.d74_fee_first_year_v1 (s2000)', true, 42, 'CF-247 s2000'),
  ('fees', 'schedule_document_audience_patterns', 'Fee schedule: audience stated by the document''s title',
   'Per university: wording in a fee schedule''s opening section (before its first table row) that proves the whole document is for international students, when a table''s own heading does not repeat it. The year, fee word and period are still proved by the table''s own heading.',
   'regex_list', null, 1, 'patterns', 'fee-schedule-etl retainedScheduleYearContext (s2000)', true, 43, 'CF-247 s2000')
on conflict (field, rule_key) do nothing;

create or replace function security.d74_fee_first_year_v1(p_provider uuid, p_quote text)
returns boolean language plpgsql stable security definer set search_path = '' as $f$
-- CF-247 s2000: the quote states a first-year fee: the university's or the platform's fees.first_year_patterns, or (s1997) the university's companion
-- first-year wording. A pattern that does not compile proves nothing.
declare x text; v_text text := security.d74_plain_marks_v1(coalesce(p_quote, ''));
begin
  if btrim(v_text) = '' then return false; end if;
  for x in select e from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'first_year_patterns', null)) = 'array'
                                                        then security.reader_rule_v1(p_provider, 'fees', 'first_year_patterns', null) else '[]'::jsonb end) e
           union
           select e from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_v1(null, 'fees', 'first_year_patterns', null)) = 'array'
                                                        then security.reader_rule_v1(null, 'fees', 'first_year_patterns', null) else '[]'::jsonb end) e loop
    if btrim(x) = '' then continue; end if;
    begin
      if v_text ~* ('\m(' || x || ')\M') then return true; end if;
    exception when invalid_regular_expression then continue;
    end;
  end loop;
  return security.d74_fee_companion_first_year_v1(p_provider, p_quote);
end $f$;
revoke all on function security.d74_fee_first_year_v1(uuid, text) from public, anon, authenticated;
comment on function security.d74_fee_first_year_v1(uuid, text) is 'CF-247 s2000 Engine-FeeFirstYearBasisIntegrity: the quote states a first-year fee (fees.first_year_patterns, university and platform; s1997 companion wording).';

do $e$
declare d text; a_old text; a_new text;
begin
  if md5(pg_get_functiondef('security.d74_fee_proofs_from_candidates_v1(uuid,uuid,integer)'::regprocedure)) <> 'd80ceed2e757167477c125352acdccb8' then
    raise exception 's2000: security.d74_fee_proofs_from_candidates_v1 is not the s1997 body'; end if;
  -- 4. the pick: the database proof paths never give the writer a first-year quote as a year
  if md5(pg_get_functiondef('security.d74_fee_proofs_pick_v1(uuid,uuid,integer)'::regprocedure)) <> '3f418c79bd86863f6a8a54f10b32f6b9' then
    raise exception 's2000: security.d74_fee_proofs_pick_v1 is not the expected body'; end if;
  d := replace(pg_get_functiondef('security.d74_fee_proofs_pick_v1(uuid,uuid,integer)'::regprocedure), chr(13), '');
  a_old := $o$    return query select v.* from security.d74_proof_rows_fees_v1(p_provider, p_job, p_year) v where not (v.evidence_id = any (cp));$o$;
  a_new := $n$    return query select v.evidence_id, v.row_number, v.course_id, v.amount, v.quote, v.sha256, v.reason,  -- s2000: a first-year quote is never a year
        case when v.reason in ('ROW_VERIFIED', 'ROW_SUPERSEDES') and coalesce(security.fee_basis_family_v1(nullif(v.period, '')), 'annual') = 'annual'
                  and security.d74_fee_first_year_v1(p_provider, v.quote) then 'first_year' else v.period end
      from security.d74_proof_rows_fees_v1(p_provider, p_job, p_year) v where not (v.evidence_id = any (cp));$n$;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's2000: pick anchor 1 not found once'; end if;
  d := replace(d, a_old, a_new);
  a_old := $o$    return query select v.* from security.d74_fee_proofs_v2(p_provider, p_job, p_year) v where not (v.evidence_id = any (cp));$o$;
  a_new := $n$    return query select v.evidence_id, v.row_number, v.course_id, v.amount, v.quote, v.sha256, v.reason,  -- s2000: a first-year quote is never a year
        case when v.reason in ('ROW_VERIFIED', 'ROW_SUPERSEDES') and coalesce(security.fee_basis_family_v1(nullif(v.period, '')), 'annual') = 'annual'
                  and security.d74_fee_first_year_v1(p_provider, v.quote) then 'first_year' else v.period end
      from security.d74_fee_proofs_v2(p_provider, p_job, p_year) v where not (v.evidence_id = any (cp));$n$;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's2000: pick anchor 2 not found once'; end if;
  execute replace(d, a_old, a_new);

  -- 6. the cohort's copy is the step's copy
  if md5(pg_get_functiondef('security.brain_fee_schedule_cohort_v1()'::regprocedure)) <> '28822fbd6bdf1eec98567f8c0ac232d1' then
    raise exception 's2000: security.brain_fee_schedule_cohort_v1 is not the expected body'; end if;
  d := replace(pg_get_functiondef('security.brain_fee_schedule_cohort_v1()'::regprocedure), chr(13), '');
  a_old := $o$      select e.content_hash from pipeline.evidence_artifacts e where e.source_url=reg.url and e.storage_path is not null
        and (e.entity_id=p.id or e.metadata->>'provider_id'=p.id::text)
      order by e.captured_at desc,e.id limit 1$o$;
  a_new := $n$      -- s2000 Engine-FeeScheduleCohortCopyParity: the copy the step reads (s1993): the registration's own form first, untagged own-host copies included
      select e.content_hash from pipeline.evidence_artifacts e where e.source_url=reg.url and e.storage_path is not null and e.content_hash ~ '^[0-9a-f]{64}$'
        and (e.entity_id=p.id or e.metadata->>'provider_id'=p.id::text
             or (e.entity_id is null and coalesce(e.metadata->>'provider_id','')='' and security.provider_page_host_v1(p.id,e.source_url)='own'))
      order by (case when coalesce(reg.format,'pdf')='html' then coalesce(e.mime_type,'') like 'text/html%'
                     else coalesce(e.mime_type,'')='application/pdf' end) desc,
               e.captured_at desc,e.id limit 1$n$;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's2000: cohort copy anchor not found once'; end if;
  d := replace(d, a_old, a_new);
  a_old := $o$      reg.schedule_key||':'||reg.updated_at::text||':'||coalesce(last_hash.content_hash,'') source_marker$o$;
  a_new := $n$      reg.schedule_key||':'||reg.updated_at::text||':'||coalesce(last_hash.content_hash,'') source_marker,last_hash.content_hash copy_sha$n$;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's2000: cohort marker anchor not found once'; end if;
  d := replace(d, a_old, a_new);
  a_old := $o$'fee_year',reporting_year,'lacking_fees',item.lacking,'older_fees',item.older,'registration_marker',item.source_marker);$o$;
  a_new := $n$'fee_year',reporting_year,'lacking_fees',item.lacking,'older_fees',item.older,'registration_marker',item.source_marker)
      ||case when item.copy_sha is not null then jsonb_build_object('sha256',item.copy_sha) else '{}'::jsonb end;  -- s2000: the step reads this copy$n$;
  if (length(d) - length(replace(d, a_old, ''))) / length(a_old) <> 1 then raise exception 's2000: cohort evidence anchor not found once'; end if;
  execute replace(d, a_old, a_new);
end $e$;

-- 3. the container's fee rows: a first-year quote is first_year by its own wording, never a year
create or replace function security.d74_fee_proofs_from_candidates_v1(p_provider uuid, p_job uuid, p_year integer)
 returns table(evidence_id uuid, row_number bigint, course_id uuid, amount numeric, quote text, sha256 text, reason text, period text)
 language sql stable security definer set search_path to ''
as $function$
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'fees', 'on_filled', null) #>> '{}' on_filled
  ), fees0 as (
    select p.*, (p.cand).checks ck, (p.cand).quote quote,
      case when (p.cand).value->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then ((p.cand).value->>'amount')::numeric end amount,
      coalesce((p.cand).value->>'period', '') fee_period_read,
      -- CF-247 s1997: bound only through a configured fee companion page (not the official course page itself)
      p.bound and not exists (select from catalogue.course_links l where l.course_id = p.course_id and l.status = 'active'
                                and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(p_provider, l.url, p.source_url)) companion
    from security.d74_candidate_pages_v1(p_provider, p_job, 'fees', p_year) p
  ), fees as (
    -- CF-247 s2000: any quote that states a first-year fee is first_year (s1997: a companion row is first_year by that wording or held)
    select f0.*, security.d74_fee_first_year_v1(p_provider, f0.quote) first_year,
      case when security.d74_fee_first_year_v1(p_provider, f0.quote) then 'first_year' when f0.companion then '' else f0.fee_period_read end period_eff
    from fees0 f0
  )
  select f.evidence_id, 1::bigint, f.course_id, f.amount, f.quote, f.content_hash,
    case
      when f.storage_path is null or f.content_hash is null or f.evidence_sha256 is distinct from f.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when (f.ck->>'domestic_view')::boolean then 'DOMESTIC_VIEW_SELECTED'
      when f.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when (f.ck->>'international_view')::boolean is distinct from true then 'INTERNATIONAL_VIEW_UNPROVED'
      when (f.ck->>'target_year')::boolean is distinct from true
        or (not f.printed_exists and (f.cand).year_source in ('page_heading', 'mapping_year_context')) then 'TARGET_YEAR_UNPROVED'
      when (f.ck->>'year_disclaimer')::boolean then 'TARGET_YEAR_UNPROVED'
      when not f.printed_exists or (f.ck->>'quote_on_page')::boolean is distinct from true then 'QUOTE_NOT_ON_PAGE'
      when (f.ck->>'aud_value')::boolean is distinct from true then 'AUD_VALUE_NOT_IN_QUOTE'
      when f.companion and not f.first_year then 'FEE_BASIS_UNPROVED'  -- s1997: a companion amount is first-year by its own wording, or held
      -- s2000: a first-year amount is proved by its own wording; the container's year checks are for a year and do not apply to it
      when not f.first_year and (f.ck->>'period_allowed')::boolean is distinct from true then 'FEE_BASIS_UNPROVED'
      when not f.first_year and (f.ck->>'basis_proved')::boolean is distinct from true then 'FEE_BASIS_UNPROVED'
      when coalesce(cfg.on_filled, 'hold') = 'hold' and exists (select from catalogue.course_fees row where row.course_id = f.course_id and row.status = 'active'
        and row.fee_year = p_year and row.audience = 'international') then 'FIELD_ALREADY_FILLED'
      when cfg.on_filled = 'supersede_if_differs' and exists (select from catalogue.course_fees row where row.course_id = f.course_id and row.status = 'active'
        and row.fee_year = p_year and row.audience = 'international' and (row.fee_type <> 'provider_current_tuition' or row.amount = f.amount)) then 'FIELD_ALREADY_FILLED'
      when band.reason <> 'OK' then band.reason
      when cfg.on_filled = 'supersede_if_differs' and exists (select from catalogue.course_fees row where row.course_id = f.course_id and row.status = 'active'
        and row.fee_year = p_year and row.audience = 'international' and row.fee_type = 'provider_current_tuition'
        and security.fee_basis_family_v1(row.basis) is distinct from security.fee_basis_family_v1(f.period_eff)) then 'FEE_BASIS_CONFLICT'
      when cfg.on_filled = 'supersede_if_differs' and exists (select from catalogue.course_fees row where row.course_id = f.course_id and row.status = 'active'
        and row.fee_year = p_year and row.audience = 'international') then 'ROW_SUPERSEDES'
      else 'ROW_VERIFIED'
    end,
    f.period_eff
  from fees f cross join cfg cross join lateral (select security.d74_fee_level_reason_v2(f.course_id, f.amount, f.period_eff) reason) band
  order by f.evidence_id
$function$;

-- 5. the bounded correction of live rows written as annual from a first-year quote
create or replace function security.fee_first_year_correct_v1(p_provider uuid, p_year integer, p_limit integer, p_reason text)
returns jsonb language plpgsql security definer set search_path = '' as $f$
-- CF-247 s2000 Engine-FeeFirstYearBasisIntegrity: a live international tuition row of the year written as annual whose own proved quote (the D74
-- candidate of the same evidence, the same amount, the copy's own hash) states a first-year fee is re-admitted as first_year through the canonical writer
-- under its own key, then the annual row is superseded and recorded (pipeline.field_supersessions); either both happen or neither. Manual locks hold.
declare v_limit int := greatest(0, least(coalesce(p_limit, 0), security.pipeline_num_v1('d74.field_rows_per_batch', 40)::int));
        r record; v_set jsonb; v_fence jsonb; v_courses uuid[]; v_one jsonb; v_before jsonb; v_out jsonb := '[]'::jsonb; v_ok int := 0;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' and coalesce(security.current_role_rank(), 0) < 5 then
    raise exception 'Platform Admin or the service required' using errcode = '42501'; end if;
  if coalesce(btrim(p_reason), '') = '' then raise exception 'INVALID_INPUT: a reason is required' using errcode = '22023'; end if;
  if not pg_try_advisory_xact_lock(security.course_fee_writer_key_v1(p_provider)) then return jsonb_build_object('state', 'busy'); end if;
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_set from (
    select f.id fee_id, f.course_id, f.amount, f.fee_year, f.source_id, f.evidence_id, f.source_fee_key, c.quote, co.course_code
      from catalogue.course_fees f
      join catalogue.courses co on co.id = f.course_id and co.provider_id = p_provider
      join pipeline.evidence_artifacts e on e.id = f.evidence_id
      cross join lateral (select c0.quote from pipeline.d74_proved_candidates c0
                           where c0.evidence_id = f.evidence_id and c0.field = 'fees' and c0.reporting_year = p_year and c0.evidence_sha256 = e.content_hash
                             and c0.value->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' and (c0.value->>'amount')::numeric = f.amount
                             and security.d74_fee_first_year_v1(p_provider, c0.quote)
                           order by c0.created_at desc limit 1) c
     where f.status = 'active' and f.audience = 'international' and f.fee_type = 'provider_current_tuition' and f.fee_year = p_year
       and security.fee_basis_family_v1(f.basis) = 'annual' and f.source_id is not null and f.source_fee_key is not null
       and not exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = f.course_id and l.field in ('fees', 'tuition', 'international_fee'))
     order by f.course_id limit v_limit) x;
  select array_agg(distinct (j->>'course_id')::uuid) into v_courses from jsonb_array_elements(v_set) j;
  if v_courses is null then return jsonb_build_object('state', 'done', 'corrected', 0); end if;
  v_fence := security.mdg_governed_begin_v1('s2000:' || p_provider || ':' || p_year, v_courses, array['fees'], null);
  for r in select (j->>'fee_id')::uuid fee_id, (j->>'course_id')::uuid course_id, (j->>'amount')::numeric amount, (j->>'fee_year')::int fee_year,
                  (j->>'source_id')::uuid source_id, (j->>'evidence_id')::uuid evidence_id, j->>'source_fee_key' source_fee_key, j->>'quote' quote
             from jsonb_array_elements(v_set) j loop
    begin
      select coalesce(jsonb_agg(to_jsonb(f) order by f.id), '[]'::jsonb) into v_before from catalogue.course_fees f where f.id = r.fee_id;
      v_one := security.native_fee_admit_v1(jsonb_build_array(jsonb_build_object('course_id', r.course_id, 'amount', r.amount, 'audience', 'international',
        'fee_type', 'provider_current_tuition', 'fee_year', r.fee_year, 'period', 'first_year', 'currency_code', 'AUD', 'source_id', r.source_id,
        'evidence_id', r.evidence_id, 'row_text', r.quote, 'source_fee_key', r.source_fee_key || ':fy',
        'notes', 'D74 quote-backed international first-year fee, as printed (basis corrected from annual, s2000)',
        'confidence', security.pipeline_num_v1('structured_intake.confidence_verified', 0.9))), v_fence, 's2000:' || r.fee_id)->'rows'->0;
      if v_one->>'outcome' = 'admitted' then
        -- the one-current trigger (security.course_fee_dedupe_v1) normally supersedes the annual row as the first-year row goes live; otherwise it is done here
        update catalogue.course_fees f set status = 'superseded', updated_at = now(),
               notes = left(coalesce(f.notes, '') || ' | superseded by first-year row ' || (v_one->>'fee_id') || ' (s2000 basis correction) ' || to_char(now(), 'YYYY-MM-DD'), 1000)
         where f.id = r.fee_id and f.status = 'active';
        if exists (select from catalogue.course_fees f where f.id = r.fee_id and f.status = 'active')
           or not exists (select from catalogue.course_fees f where f.id = (v_one->>'fee_id')::uuid and f.status = 'active' and f.basis = 'first_year' and f.amount = r.amount) then
          raise exception 's2000: the first-year row is not the one current row'; end if;
        insert into pipeline.field_supersessions(field, provider_id, course_id, batch_id, superseded_row_ids, new_row_id, mode, before, after_evidence_id, quote, change_ref)
          values ('fees', p_provider, r.course_id, null, array[r.fee_id], (v_one->>'fee_id')::uuid, 'new_row', v_before, r.evidence_id, r.quote, 'CF-247 s2000 first-year basis');
        v_ok := v_ok + 1;
      end if;
      v_out := v_out || jsonb_build_array(jsonb_build_object('course_id', r.course_id, 'old_fee_id', r.fee_id, 'amount', r.amount) || v_one);
    exception when others then
      v_out := v_out || jsonb_build_array(jsonb_build_object('course_id', r.course_id, 'old_fee_id', r.fee_id, 'outcome', 'held', 'reason', 'correction_rolled_back', 'detail', left(sqlerrm, 200)));
    end;
  end loop;
  perform security.mdg_governed_end_v1(v_fence, 'd74_fees');
  insert into pipeline.admin_control_events(area, action, target, detail)
  values ('fees', 'first_year_basis_correction', p_provider::text,
          jsonb_build_object('year', p_year, 'reason', btrim(p_reason), 'corrected', v_ok, 'rows', v_out, 'change_ref', 'CF-247 s2000',
                             'by', coalesce(nullif(current_setting('request.jwt.claim.email', true), ''), current_user)));
  return jsonb_build_object('state', 'done', 'corrected', v_ok, 'rows', v_out);
end $f$;
revoke all on function security.fee_first_year_correct_v1(uuid, integer, integer, text) from public, anon, authenticated;
comment on function security.fee_first_year_correct_v1(uuid, integer, integer, text) is
  'CF-247 s2000 Engine-FeeFirstYearBasisIntegrity: bounded correction of live annual rows whose own proved quote states a first-year fee; canonical writer, supersession record, receipts.';

do $rb$
begin
  if pg_get_functiondef('security.d74_fee_proofs_from_candidates_v1(uuid,uuid,integer)'::regprocedure) !~ 'security\.d74_fee_first_year_v1\(p_provider, f0\.quote\) first_year' then raise exception 's2000 read-back: proof'; end if;
  if (length(pg_get_functiondef('security.d74_fee_proofs_pick_v1(uuid,uuid,integer)'::regprocedure))
      - length(replace(pg_get_functiondef('security.d74_fee_proofs_pick_v1(uuid,uuid,integer)'::regprocedure), 'd74_fee_first_year_v1', ''))) / length('d74_fee_first_year_v1') <> 2 then
    raise exception 's2000 read-back: pick'; end if;
  if pg_get_functiondef('security.brain_fee_schedule_cohort_v1()'::regprocedure) !~ 'Engine-FeeScheduleCohortCopyParity' then raise exception 's2000 read-back: cohort'; end if;
  if (select count(*) from pipeline.reader_rule_keys k where k.field = 'fees' and k.rule_key in ('first_year_patterns', 'schedule_document_audience_patterns')) <> 2 then
    raise exception 's2000 read-back: rule keys'; end if;
end $rb$;
