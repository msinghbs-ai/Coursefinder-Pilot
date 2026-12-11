-- CF-247 s1906: the bulk admission route (item 1 of COORD-S1's 23:07 design brief, phase a).
-- APPROVED BY NAME, in writing, by the Platform Admin on 11 Dec 2026 at 23:06 and 23:07 AEDT (S1-Build-Admission chat): "build items 1 to 3 from
-- COORD-S1's 23:07 design brief, with the 23:10 container direction, in that order." Container direction (Platform Admin 23:07, relayed by COORD-S1
-- 23:10): "So uniscout, unifinder, gold1 and 2 prepare in container and make it ready for bulk import": the reader containers do the per-university
-- work and the GOLD1/GOLD2 checks and emit rows; the database does only the final set-based check and save. Design posted in the lane mailbox 23:18.
-- Generic engine work: no university, course, address, pattern, amount, date or period wording; required proof checks are configuration rows.
--
-- The containers already emit GOLD2-proven rows into pipeline.d74_proved_candidates (value, quote, identity by CRICOS, checks). This adds:
-- 1. security.bulk_admit_v1(rows, by): one set-based pass over rows {course_id, field, year, value, evidence_id, quote, checks, identity}:
--    the container's proof checks (pipeline.bulk_admit_proof_rules, one row per field and check), the field contract (CF-247 s1904), GOLD2 binding
--    (the page's identity names the course and the evidence is the course's bound, read official page), course active and open to international,
--    no manual lock, one value per course in the batch. Then: same value already active -> same; nothing active -> saved through the existing writers
--    (fees: security.native_fee_admit_v1 inside one governed fence, the D74 fee key; English: security.elr_det_record_v1 with its pilot_write_v1
--    receipt and publication); a different active value -> held BULK_DIFFERENT_VALUE for the serial D74 path, which keeps the supersede rules.
--    Every row gets a receipt (pipeline.bulk_admission_receipts) and its outcome in the field check ledger (source bulk_admit).
-- 2. security.bulk_admit_tick_v1: rollup target bulk-admit (group B, every minute) feeds the route from new container candidates of jobs whose
--    container proof D74 itself would use (security.d74_proof_source_v1 = 'candidates'), watermark by candidate id.
-- Phase b (the edge route admission-bulk-v1 with its own key, for containers to post directly) follows in its own change.
-- Replaces: nothing (the serial D74 batches stay; they find these values already filled)
-- Retires: nothing
-- G1: a rollup target, catalogued. G2: bulk_admit.enabled, bulk_admit.rows_per_tick. G3: no consumer object changed (the writers are the existing ones).
-- No AI. Nothing dropped or deleted. Functions are not named d74_*, so the D74 build and judgement keys are unchanged.

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values
 ('pipeline', 'bulk_admit.enabled', 'Bulk admission: on',
  '1: rollup target bulk-admit feeds container-proven rows to the bulk admission route each minute. 0: it does nothing (the route itself stays callable).',
  'number', to_jsonb(1), 0, 1, 'switch', 'Bulk admission', 'security.bulk_admit_tick_v1', 3940, 'CF-247 s1906 (Platform Admin approval 11 Dec 2026 23:06/23:07)'),
 ('pipeline', 'bulk_admit.rows_per_tick', 'Bulk admission: container rows a tick',
  'Container-proven candidate rows taken by one bulk-admit tick (in candidate order).',
  'number', to_jsonb(400), 1, 5000, 'rows', 'Bulk admission', 'security.bulk_admit_tick_v1', 3941, 'CF-247 s1906 (Platform Admin approval 11 Dec 2026 23:06/23:07)')
on conflict do nothing;

create table if not exists pipeline.bulk_admit_proof_rules (
  field text not null,
  check_key text not null,
  must_be boolean not null,
  alternative text,                     -- another check key that satisfies this one when true (for example a year not required)
  active boolean not null default true,
  primary key (field, check_key)
);
comment on table pipeline.bulk_admit_proof_rules is 'CF-247 s1906 (bulk admission): the container proof checks a row must carry, per field (check key from the container''s checks, the value it must have, an alternative key). Global rows only.';
alter table pipeline.bulk_admit_proof_rules enable row level security;
revoke all on pipeline.bulk_admit_proof_rules from anon, authenticated;
insert into pipeline.bulk_admit_proof_rules(field, check_key, must_be, alternative) values
  ('fees', 'quote_on_page', true, null), ('fees', 'international_view', true, null), ('fees', 'domestic_view', false, null),
  ('fees', 'target_year', true, null), ('fees', 'year_disclaimer', false, null), ('fees', 'basis_proved', true, null),
  ('fees', 'period_allowed', true, null), ('fees', 'aud_value', true, null),
  ('english', 'quote_on_page', true, null), ('english', 'international_view', true, null), ('english', 'domestic_view', false, null),
  ('english', 'excluded', false, null), ('english', 'overall_proved', true, null), ('english', 'minimum_proved', true, null),
  ('english', 'band_range', true, null), ('english', 'block_incomplete', false, null), ('english', 'bands_differ', false, null),
  ('english', 'reporting_year', true, 'year_not_required'), ('english', 'source_allowed', true, null)
on conflict (field, check_key) do nothing;

create table if not exists pipeline.bulk_admission_receipts (
  id bigserial primary key,
  received_at timestamptz not null default now(),
  batch_key text not null,
  by text,
  candidate_id bigint,
  provider_id uuid,
  course_id uuid,
  field text,
  reporting_year integer,
  evidence_id uuid,
  outcome text not null check (outcome in ('admitted', 'same', 'held', 'refused')),
  reasons text[] not null default '{}',
  value jsonb,
  detail jsonb not null default '{}'::jsonb
);
comment on table pipeline.bulk_admission_receipts is 'CF-247 s1906 (bulk admission): one receipt per row given to security.bulk_admit_v1: admitted, same, held or refused, with every reason and the writer''s result.';
create index if not exists bulk_admission_receipts_course_idx on pipeline.bulk_admission_receipts (course_id, field, received_at desc);
create index if not exists bulk_admission_receipts_received_idx on pipeline.bulk_admission_receipts (received_at desc);
alter table pipeline.bulk_admission_receipts enable row level security;
revoke all on pipeline.bulk_admission_receipts from anon, authenticated;

create table if not exists pipeline.bulk_admit_state (
  key text primary key,
  last_candidate_id bigint not null default 0,
  updated_at timestamptz not null default now()
);
comment on table pipeline.bulk_admit_state is 'CF-247 s1906 (bulk admission): the feeder''s watermark over pipeline.d74_proved_candidates.';
alter table pipeline.bulk_admit_state enable row level security;
revoke all on pipeline.bulk_admit_state from anon, authenticated;
insert into pipeline.bulk_admit_state(key, last_candidate_id)
select 'candidates', coalesce(max(c.id), 0) - 0 from pipeline.d74_proved_candidates c  -- starts at the latest candidate: older ones were judged by D74
on conflict (key) do nothing;

-- the route
create or replace function security.bulk_admit_v1(p_rows jsonb, p_by text default 'bulk_admit')
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare
  v_key text := 'bulk:' || gen_random_uuid();
  v_year integer := security.d74_reporting_year_v1();
  v_checked jsonb; r record; v_reqs jsonb := '[]'::jsonb; v_fee_courses uuid[] := '{}'; v_fence jsonb; v_fee_res jsonb; x jsonb;
  v_en jsonb := '[]'::jsonb; v_en_rows jsonb := '[]'::jsonb; v_en_res jsonb; v_prev text := coalesce(current_setting('cf.elr_extractor', true), '');
  v_test uuid; v_test_key text; v_row uuid; v_src uuid; v_admitted_en uuid[] := '{}'; v_out jsonb := '[]'::jsonb; v_ledger jsonb := '[]'::jsonb;
  v_conf numeric := security.pipeline_num_v1('structured_intake.confidence_verified', 0.9);
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' or jsonb_array_length(p_rows) = 0 then return jsonb_build_object('rows', 0); end if;
  v_test_key := lower(coalesce(security.toolset_setting('pipeline', 'field_contract.english_default_test') #>> '{}', ''));
  select t.id into v_test from ref.english_tests t where lower(t.code) = v_test_key;

  -- one set-based pass: every reason a row cannot be saved
  with r0 as (
    select jr.ord, x.candidate_id, x.course_id, x.field, coalesce(x.year, v_year) yr, x.value, x.evidence_id, x.quote,
           coalesce(x.checks, '{}'::jsonb) checks, x.identity, c.provider_id, c.lifecycle_status, c.open_to_international, c.course_code,
           c.duration_unit, c.duration_value, e.content_hash, e.source_url
      from jsonb_array_elements(p_rows) with ordinality jr(j, ord)
      cross join lateral jsonb_to_record(jr.j) x(candidate_id bigint, course_id uuid, field text, year integer, value jsonb, evidence_id uuid,
                                                quote text, checks jsonb, identity jsonb)
      left join catalogue.courses c on c.id = x.course_id
      left join pipeline.evidence_artifacts e on e.id = x.evidence_id
  ), mapped as (
    select r0.*,
           case r0.field
             when 'fees' then jsonb_build_object('amount', nullif(regexp_replace(coalesce(r0.value->>'amount', ''), '[^0-9.]', '', 'g'), '')::numeric,
                                                 'currency_code', coalesce(r0.value->>'currency_code',
                                                   (select rc.default_currency_code from catalogue.providers p join ref.countries rc on rc.id = p.country_id where p.id = r0.provider_id)),
                                                 'period', coalesce(r0.value->>'period', 'year'), 'fee_year', r0.yr)
             when 'english' then jsonb_build_object('overall_score', (r0.value->>'overall')::numeric,
                                                    'component_scores', coalesce(r0.value->'components', jsonb_build_object()),
                                                    'minimum_band', (r0.value->>'minimum_band')::numeric)
           end v
      from r0
  ), judged as (
    select m.*,
      array_remove(array[
        case when m.field not in ('fees', 'english') then 'BULK_FIELD_UNSUPPORTED' end,
        case when m.provider_id is null then 'BULK_COURSE_UNKNOWN' end,
        case when m.lifecycle_status is distinct from 'active' or not coalesce(m.open_to_international, false) then 'BULK_COURSE_NOT_ACTIVE_INTERNATIONAL' end,
        case when m.field = 'fees' and m.yr <> v_year then 'BULK_YEAR_NOT_REPORTING' end,
        case when m.content_hash is null then 'BULK_EVIDENCE_MISSING' end,
        case when not coalesce(m.identity->'course_ids' ? m.course_id::text, false) then 'BULK_IDENTITY_NOT_THIS_COURSE' end,
        case when not exists (select 1 from pipeline.coverage_course_pages b where b.course_id = m.course_id and b.status = 'bound' and b.read_status = 'read'
                                and b.url = m.source_url) then 'BULK_NOT_BOUND_OFFICIAL_PAGE' end,
        case when exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = m.course_id
                            and (l.field = 'all' or l.field = m.field or l.field like m.field || '%')) then 'BULK_MANUAL_LOCK' end
      ], null)
      || array(select 'BULK_PROOF_' || upper(pr.check_key) from pipeline.bulk_admit_proof_rules pr
                where pr.field = m.field and pr.active
                  and (m.checks->>pr.check_key)::boolean is distinct from pr.must_be
                  and not (pr.alternative is not null and coalesce((m.checks->>pr.alternative)::boolean, false)))
      || coalesce(security.field_contract_check_v1(m.field, m.v - 'period' - 'minimum_band', m.yr, null), '{}') reasons
      from mapped m
  ), vals as (
    select j.course_id, j.field, count(distinct j.v) n_values from judged j group by 1, 2
  ), dup as (
    select j.*, vl.n_values, row_number() over (partition by j.course_id, j.field order by j.ord) rn
      from judged j left join vals vl on vl.course_id is not distinct from j.course_id and vl.field is not distinct from j.field
  )
  select jsonb_agg(jsonb_build_object('candidate_id', d.candidate_id, 'course_id', d.course_id, 'provider_id', d.provider_id, 'field', d.field, 'year', d.yr,
           'evidence_id', d.evidence_id, 'sha256', d.content_hash, 'quote', d.quote, 'v', d.v, 'course_code', d.course_code,
           'course_years', case lower(d.duration_unit) when 'years' then d.duration_value when 'semesters' then d.duration_value / 2
                                                     when 'months' then d.duration_value / 12 when 'weeks' then d.duration_value / 52 end,
           'reasons', to_jsonb(d.reasons || case when d.n_values > 1 then array['BULK_CONFLICTING_VALUES'] else '{}'::text[] end
                                          || case when d.rn > 1 and d.n_values = 1 then array['BULK_DUPLICATE_ROW'] else '{}'::text[] end),
           'existing', case d.field
              when 'fees' then (select jsonb_agg(jsonb_build_object('amount', f.amount, 'source_fee_key', f.source_fee_key)) from catalogue.course_fees f
                                 where f.course_id = d.course_id and f.status = 'active' and f.audience = 'international' and f.fee_year = d.yr)
              when 'english' then (select jsonb_agg(jsonb_build_object('test', er.english_test_id, 'overall', er.overall_score, 'components', er.component_scores))
                                     from catalogue.course_english_requirements er where er.course_id = d.course_id and er.status = 'active') end)
         order by d.ord)
    into v_checked from dup d;

  for r in select * from jsonb_array_elements(v_checked) e(x) loop
    x := r.x;
    if jsonb_array_length(x->'reasons') > 0 then
      v_out := v_out || jsonb_build_array(x || jsonb_build_object('outcome', case when exists (select 1 from jsonb_array_elements_text(x->'reasons') k where k = 'BULK_DUPLICATE_ROW') then 'refused' else 'held' end));
    elsif jsonb_typeof(x->'existing') = 'array' and jsonb_array_length(x->'existing') > 0 then
      if x->>'field' = 'fees' and exists (select 1 from jsonb_array_elements(x->'existing') f where (f->>'amount')::numeric = (x->'v'->>'amount')::numeric) then
        v_out := v_out || jsonb_build_array(x || jsonb_build_object('outcome', 'same'));
      elsif x->>'field' = 'english' and exists (select 1 from jsonb_array_elements(x->'existing') f
                                                 where f->>'test' = v_test::text and (f->>'overall')::numeric = (x->'v'->>'overall_score')::numeric
                                                   and f->'components' = x->'v'->'component_scores') then
        v_out := v_out || jsonb_build_array(x || jsonb_build_object('outcome', 'same'));
      else
        v_out := v_out || jsonb_build_array(x || jsonb_build_object('outcome', 'held', 'reasons', jsonb_build_array('BULK_DIFFERENT_VALUE')));
      end if;
    elsif x->>'field' = 'fees' then
      v_src := security.coverage_sweep_source((x->>'provider_id')::uuid);
      if v_src is null or x->>'course_code' is null then
        v_out := v_out || jsonb_build_array(x || jsonb_build_object('outcome', 'held', 'reasons', jsonb_build_array('BULK_SOURCE_OR_CODE_MISSING')));
      else
        v_reqs := v_reqs || jsonb_build_array(jsonb_build_object('course_id', x->>'course_id', 'amount', x->'v'->'amount', 'audience', 'international',
          'fee_type', 'provider_current_tuition', 'fee_year', (x->>'year')::integer, 'period', x->'v'->>'period', 'currency_code', x->'v'->>'currency_code',
          'source_id', v_src, 'evidence_id', x->>'evidence_id', 'row_text', x->>'quote',
          'source_fee_key', upper(x->>'course_code') || ':d74:' || (x->>'year'),  -- the D74 fee key, so the serial path finds it filled
          'notes', 'Bulk admission (CF-247 s1906): container-proven international fee, as printed', 'confidence', v_conf, 'course_years', x->'course_years'));
        v_fee_courses := v_fee_courses || (x->>'course_id')::uuid;
        v_out := v_out || jsonb_build_array(x || jsonb_build_object('outcome', 'pending'));
      end if;
    elsif x->>'field' = 'english' then
      if v_test is null then
        v_out := v_out || jsonb_build_array(x || jsonb_build_object('outcome', 'held', 'reasons', jsonb_build_array('BULK_ENGLISH_TEST_SETTING_MISSING')));
      else
        v_en_rows := v_en_rows || jsonb_build_array(jsonb_build_object('course_id', x->>'course_id', 'evidence_id', x->>'evidence_id', 'sha256', x->>'sha256',
          'readings', jsonb_build_array(jsonb_build_object('key', v_test_key, 'quote', x->>'quote',
            'value', jsonb_build_object('overall', x->'v'->'overall_score', 'components', x->'v'->'component_scores'), 'strength', 'stated_minimum'))));
        v_out := v_out || jsonb_build_array(x || jsonb_build_object('outcome', 'pending'));
      end if;
    end if;
  end loop;

  -- fees: the existing set-based writer, inside one governed fence
  if jsonb_array_length(v_reqs) > 0 then
    begin
      v_fence := security.mdg_governed_begin_v1(v_key, v_fee_courses, array['fees'], null);
      v_fee_res := security.native_fee_admit_v1(v_reqs, v_fence, v_key);
      perform security.mdg_governed_end_v1(v_fence, 'bulk_fees');
    exception when others then
      v_fee_res := jsonb_build_object('failed', left(sqlerrm, 300));
    end;
  end if;
  -- English: the existing reading writer; each written row gets the same pilot_write_v1 receipt D74 gives
  if jsonb_array_length(v_en_rows) > 0 then
    begin
      perform set_config('cf.elr_extractor', 'bulk-admit:' || v_key, true);
      v_en_res := security.elr_det_record_v1(v_en_rows, v_key);
      perform set_config('cf.elr_extractor', v_prev, true);
    exception when others then
      perform set_config('cf.elr_extractor', v_prev, true);
      v_en_res := jsonb_build_object('failed', left(sqlerrm, 300));
    end;
  end if;

  -- each pending row's own outcome from what is now in the catalogue
  select jsonb_agg(case
      when o->>'outcome' <> 'pending' then o
      when o->>'field' = 'fees' then o || coalesce((select jsonb_build_object('outcome', case when f->>'outcome' = 'admitted' then 'admitted' when f->>'outcome' = 'unchanged' then 'same' else 'held' end,
                                                                              'reasons', case when f->>'outcome' in ('admitted', 'unchanged') then '[]'::jsonb
                                                                                              else jsonb_build_array('WRITER_' || upper(coalesce(f->>'outcome', 'none')) || coalesce('_' || upper(f->>'reason'), '')) end,
                                                                              'writer', f)
                                                      from jsonb_array_elements(coalesce(v_fee_res->'rows', '[]'::jsonb)) f where f->>'course_id' = o->>'course_id' limit 1),
                                                     jsonb_build_object('outcome', 'held', 'reasons', jsonb_build_array('WRITER_NO_RESULT'), 'writer', v_fee_res))
      else o || case when exists (select 1 from catalogue.course_english_requirements er where er.course_id = (o->>'course_id')::uuid and er.status = 'active'
                                    and er.evidence_id = (o->>'evidence_id')::uuid and er.english_test_id = v_test)
                     then jsonb_build_object('outcome', 'admitted') else jsonb_build_object('outcome', 'held', 'reasons', jsonb_build_array('WRITER_ENGLISH_NOT_WRITTEN'), 'writer', v_en_res) end
    end)
    into v_out from jsonb_array_elements(v_out) o;
  v_out := coalesce(v_out, '[]'::jsonb);

  -- the English receipts D74 gives, and publication
  for r in select o x from jsonb_array_elements(v_out) o where o->>'field' = 'english' and o->>'outcome' = 'admitted' loop
    select er.id, er.source_id into v_row, v_src from catalogue.course_english_requirements er
     where er.course_id = (r.x->>'course_id')::uuid and er.evidence_id = (r.x->>'evidence_id')::uuid and er.english_test_id = v_test and er.status = 'active' limit 1;
    insert into pipeline.admin_control_events(area, action, target, detail)
    values ('english', 'pilot_write_v1', v_row::text, jsonb_build_object('contract', 'pilot_write_v1', 'by', 'bulk_admit', 'method', 'row_verified',
      'table', 'catalogue.course_english_requirements', 'row_id', v_row, 'provider_id', r.x->>'provider_id', 'course_id', r.x->>'course_id', 'source_id', v_src,
      'batch', v_key, 'write', 'insert', 'quote', r.x->>'quote',
      'after', jsonb_build_object('course_id', r.x->>'course_id', 'english_test_id', v_test, 'overall_score', r.x->'v'->'overall_score',
                                  'component_scores', r.x->'v'->'component_scores', 'status', 'active', 'source_id', v_src, 'evidence_id', r.x->>'evidence_id'),
      'evidence', jsonb_build_object('id', r.x->>'evidence_id', 'sha256', r.x->>'sha256')));
    v_admitted_en := v_admitted_en || (r.x->>'course_id')::uuid;
  end loop;
  if cardinality(v_admitted_en) > 0 then perform security.gdam_publish_v1(v_admitted_en, 'courses', 'english'); end if;

  -- receipts and the field check ledger
  insert into pipeline.bulk_admission_receipts(batch_key, by, candidate_id, provider_id, course_id, field, reporting_year, evidence_id, outcome, reasons, value, detail)
  select v_key, p_by, (o->>'candidate_id')::bigint, (o->>'provider_id')::uuid, (o->>'course_id')::uuid, o->>'field', (o->>'year')::integer, (o->>'evidence_id')::uuid,
         o->>'outcome', array(select jsonb_array_elements_text(coalesce(o->'reasons', '[]'::jsonb))), o->'v',
         jsonb_strip_nulls(jsonb_build_object('writer', o->'writer', 'existing', o->'existing'))
    from jsonb_array_elements(v_out) o;
  perform security.field_check_apply_v1(coalesce((
    select jsonb_agg(jsonb_build_object('course_id', o->>'course_id', 'field', o->>'field', 'reporting_year', (o->>'year')::integer,
             'provider_id', o->>'provider_id', 'evidence_id', o->>'evidence_id',
             'outcome', case o->>'outcome' when 'admitted' then 'new' when 'same' then 'same' else 'held' end,
             'held_reason', case when o->>'outcome' in ('held', 'refused') then (o->'reasons')->>0 end,
             'value_after', case when o->>'outcome' in ('admitted', 'same') then o->'v' end,
             'changed_by', 'engine', 'source_kind', 'bulk_admit', 'source_id', v_key,
             'detail', jsonb_build_object('reasons', o->'reasons', 'candidate_id', o->'candidate_id')))
      from jsonb_array_elements(v_out) o where o->>'course_id' is not null and o->>'field' in ('fees', 'english')), '[]'::jsonb));

  return jsonb_build_object('batch_key', v_key, 'rows', jsonb_array_length(v_out),
    'counts', (select jsonb_object_agg(k, n) from (select o->>'outcome' k, count(*) n from jsonb_array_elements(v_out) o group by 1) z),
    'receipts', (select jsonb_agg(jsonb_build_object('candidate_id', o->'candidate_id', 'course_id', o->'course_id', 'field', o->'field',
                                                    'outcome', o->'outcome', 'reasons', o->'reasons')) from jsonb_array_elements(v_out) o));
end
$$;
comment on function security.bulk_admit_v1(jsonb, text) is
  'CF-247 s1906: the bulk admission route. One set-based check of container-prepared rows (proof checks per pipeline.bulk_admit_proof_rules, field contract, GOLD2 binding to the course''s bound official page, course active and international, no lock, one value a course), then same, saved through the existing fee and English writers, or held; a receipt per row and the outcome in the field check ledger.';

-- the feeder: new container candidates of jobs whose container proof D74 itself would use
create or replace function security.bulk_admit_tick_v1()
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $$
declare v_from bigint; v_to bigint; v_n integer := greatest(1, security.pipeline_num_v1('bulk_admit.rows_per_tick', 400)::integer);
        v_year integer := security.d74_reporting_year_v1(); v_rows jsonb; v_res jsonb; v_skipped integer := 0;
begin
  if security.pipeline_num_v1('bulk_admit.enabled', 1) < 1 then return jsonb_build_object('off', true); end if;
  if not pg_try_advisory_xact_lock(hashtext('bulk-admit-tick')) then return jsonb_build_object('busy', true); end if;
  select s.last_candidate_id into v_from from pipeline.bulk_admit_state s where s.key = 'candidates' for update;
  select max(c.id) into v_to from (select c.id from pipeline.d74_proved_candidates c where c.id > coalesce(v_from, 0) order by c.id limit v_n) c;
  if v_to is null then return jsonb_build_object('rows', 0, 'from', v_from); end if;
  with cand as (
    select c.* from pipeline.d74_proved_candidates c
     where c.id > coalesce(v_from, 0) and c.id <= v_to and c.field in ('fees', 'english') and c.reporting_year = v_year
       and c.why is null and c.identity is not null and jsonb_array_length(coalesce(c.identity->'course_ids', '[]'::jsonb)) = 1
  ), src as (
    select x.provider_id, x.stored_by_job, x.field, security.d74_proof_source_v1(x.provider_id, x.stored_by_job, x.field, v_year) s
      from (select distinct provider_id, stored_by_job, field from cand) x
  )
  select jsonb_agg(jsonb_build_object('candidate_id', c.id, 'course_id', c.identity->'course_ids'->>0, 'field', c.field, 'year', c.reporting_year,
           'value', c.value, 'evidence_id', c.evidence_id, 'quote', c.quote, 'checks', c.checks, 'identity', c.identity) order by c.id)
    into v_rows
    from cand c join src s on (s.provider_id, s.stored_by_job, s.field) = (c.provider_id, c.stored_by_job, c.field) and s.s = 'candidates';
  v_res := case when v_rows is null then jsonb_build_object('rows', 0) else security.bulk_admit_v1(v_rows, 'bulk-admit tick') end;
  update pipeline.bulk_admit_state set last_candidate_id = v_to, updated_at = now() where key = 'candidates';
  return v_res || jsonb_build_object('from', v_from, 'to', v_to);
end
$$;
comment on function security.bulk_admit_tick_v1() is
  'CF-247 s1906: one bulk-admit tick: the next bulk_admit.rows_per_tick container candidates (fees, English) of jobs whose container proof D74 itself uses (security.d74_proof_source_v1 = candidates), one course each, through security.bulk_admit_v1.';
revoke all on function security.bulk_admit_v1(jsonb, text), security.bulk_admit_tick_v1() from public, anon, authenticated;

insert into pipeline.rollup_targets (target_code, legacy_job, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, max_age, note)
values ('bulk-admit', null, 'select security.bulk_admit_tick_v1()', md5('select security.bulk_admit_tick_v1()'), '* * * * *', 'B', 4, true, 'live', 20000,
        interval '30 minutes', 'CF-247 s1906 (Platform Admin approval 11 Dec 2026 23:06/23:07): container-proven rows to the bulk admission route each minute.')
on conflict (target_code) do nothing;
insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('bulk-admit', 'Platform upkeep', 33, 'Bulk admission: container-proven rows checked and saved together',
        'Every minute: takes the reader containers'' proven fee and English rows (jobs whose container proof D74 uses), checks them in one set-based pass (proof checks, field contract, binding to the course''s official page, lock) and saves new values through the existing writers; same values are recorded, different ones are left to the D74 path. Each row gets a receipt and a field check ledger outcome.',
        6, true, null)
on conflict (jobname) do nothing;
