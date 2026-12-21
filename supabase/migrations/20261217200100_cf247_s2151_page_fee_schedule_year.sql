-- CF-247 s2151 Engine-ReaderGateMaintenance (COORD-S1 release 115b, P0 per release 125; Platform Admin 21 Dec 2026 21:41: "No reader needs to record pdf
-- as evidence for current year ... Reader for this uni should know fees in course page needs to be validated woth pdf").
--   * A course-page fee printed with no year (the reader's mapping fee.year_from_schedule with patterns.fee_page_year; ondemand.ts readFeeScheduleYear)
--     takes its year only from the university's own registered fee list: the amount equals exactly an amount of a registered, active, international
--     fee list of the target year named by the university's reader rule fees.page_fee_validated_by_schedule (configuration, reader_rule_set_v1), read
--     from that list's newest stored copy. security.fee_page_schedule_year_v1 decides it.
--   * Checks (release 115 amended §3): the list's own year is the target year; an amount in no listed fee list is held PAGE_FEE_NOT_IN_YEAR_LIST;
--     a course that has its own row in the list, or any active international fee for the year, keeps that value (FIELD_ALREADY_FILLED); without
--     the rule the reading proves no year (TARGET_YEAR_UNPROVED).
--   * The writer (security.reader_job_admit_fees_v1) admits such a reading only when the check passes, notes it "indicative" with the list and its
--     evidence, and records both evidence ids (course page and fee list) in pipeline.fee_page_year_proofs. Held readings are listed in its answer.
--   * D74 (security.d74_fee_proofs_v2) mirrors it: a fee_schedule reading is not held TARGET_YEAR_UNPROVED for want of a printed year source, and is
--     held with the check's reason when the list does not prove it.
--   * The mapping check accepts fee.year_from_schedule only with patterns.fee_page_year naming no year, and never beside fee.year_from_page.
-- No university, list key, amount or year in code (RULE 0 §5). G3 untouched (no consumer table or column changed). Nothing dropped or deleted.
-- Replaces: the course-page fee route of release 115 (year from the page's start dates), which was never shipped
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2151-page-fee-schedule-year-contract.spec.mjs; rolled-back database test supabase/tests/s2151_page_fee_schedule_year.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('fees', 'page_fee_validated_by_schedule', 'Course-page fee: year from the fee list',
        'Per university: the keys of its registered international fee lists (Sources & Imports › fee schedules). A course-page fee printed with no year (mapping fee.year_from_schedule) is written for the target year only when its amount equals an amount in one of these lists of that year, and the course has no row of its own in the list; it is marked indicative and keeps both evidence ids. Otherwise it is held PAGE_FEE_NOT_IN_YEAR_LIST.',
        'text_list', null, 1, 'schedule keys', 'security.fee_page_schedule_year_v1 (reader_job_admit_fees_v1, d74_fee_proofs_v2; s2151)', true,
        coalesce((select max(k.sort) from pipeline.reader_rule_keys k where k.field = 'fees'), 0) + 10, 'CF-247 s2151 (COORD-S1 release 115b)')
on conflict (field, rule_key) do nothing;

insert into pipeline.admission_reason_catalogue (reason, stage, class, owner, explanation, retry_condition, updated_at)
values ('PAGE_FEE_NOT_IN_YEAR_LIST', 'proof', 'evidence', 'UniFinder',
        'The course page prints a fee with no year, and the amount is in none of the university''s registered fee lists of the year.',
        'a fee list of the year that prints the amount, or a page that states the year', now())
on conflict (reason) do nothing;

create table if not exists pipeline.fee_page_year_proofs (
  fee_id               uuid primary key,
  course_id            uuid not null,
  fee_year             integer not null,
  amount               numeric not null,
  page_evidence_id     uuid not null,
  schedule_key         text not null,
  schedule_evidence_id uuid not null,
  job_id               uuid,
  recorded_at          timestamptz not null default now()
);
comment on table pipeline.fee_page_year_proofs is 'CF-247 s2151 (release 115b): for each fee written from a course page that prints no year, the registered fee list whose stored copy prints the same amount for the target year: both evidence ids (course page and fee list), the list key and the reader job. Written only by security.reader_job_admit_fees_v1.';
create index if not exists fee_page_year_proofs_course on pipeline.fee_page_year_proofs (course_id);
alter table pipeline.fee_page_year_proofs enable row level security;
revoke all on table pipeline.fee_page_year_proofs from public, anon, authenticated;

create or replace function security.fee_page_schedule_year_v1(p_provider uuid, p_course uuid, p_year integer, p_amount numeric)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
-- CF-247 s2151 (release 115b): whether a course-page amount printed with no year is proved for p_year by the university's own registered fee list
declare v_rule jsonb := security.reader_rule_v1(p_provider, 'fees', 'page_fee_validated_by_schedule', null); v_keys text[]; v_own record; v_hit record;
begin
  if p_provider is null or p_course is null or p_year is null or p_amount is null or p_amount <= 0 then
    return jsonb_build_object('ok', false, 'reason', 'TARGET_YEAR_UNPROVED', 'detail', 'no university, course, year or amount');
  end if;
  select array_agg(btrim(k)) into v_keys
    from jsonb_array_elements_text(case when jsonb_typeof(v_rule) = 'array' then v_rule else '[]'::jsonb end) k where btrim(k) <> '';
  if coalesce(cardinality(v_keys), 0) = 0 then
    return jsonb_build_object('ok', false, 'reason', 'TARGET_YEAR_UNPROVED', 'detail', 'no fees.page_fee_validated_by_schedule rule for this university');
  end if;
  -- the course has its own row in a listed fee list of the year, or an active international fee for the year: that value is kept
  select l.schedule_key, l.evidence_id into v_own
    from security.fee_page_schedule_lists_v1(p_provider, p_year, v_keys) l
   where exists (select 1 from catalogue.course_fees f where f.evidence_id = l.evidence_id and f.course_id = p_course and f.audience = 'international')
   limit 1;
  if found then
    return jsonb_build_object('ok', false, 'reason', 'FIELD_ALREADY_FILLED', 'detail', 'the course has its own row in the fee list', 'schedule_key', v_own.schedule_key);
  end if;
  if exists (select 1 from catalogue.course_fees f where f.course_id = p_course and f.status = 'active' and f.fee_year = p_year and f.audience = 'international') then
    return jsonb_build_object('ok', false, 'reason', 'FIELD_ALREADY_FILLED', 'detail', 'the course already has an active international fee for the year');
  end if;
  select l.schedule_key, l.evidence_id, count(*) over () n into v_hit
    from security.fee_page_schedule_lists_v1(p_provider, p_year, v_keys) l
   where exists (select 1 from catalogue.course_fees f
                  where f.evidence_id = l.evidence_id and f.audience = 'international' and f.fee_year = p_year and f.amount = p_amount
                    and f.fee_type = 'provider_current_tuition' and f.status in ('active', 'superseded')
                    and security.fee_basis_family_v1(f.basis) is not distinct from 'annual')
   order by l.schedule_key limit 1;
  if not found then
    return jsonb_build_object('ok', false, 'reason', 'PAGE_FEE_NOT_IN_YEAR_LIST', 'detail', 'the amount is in none of the listed fee lists of the year', 'lists', to_jsonb(v_keys));
  end if;
  return jsonb_build_object('ok', true, 'reason', 'ROW_VERIFIED', 'schedule_key', v_hit.schedule_key, 'schedule_evidence_id', v_hit.evidence_id, 'year', p_year, 'lists_matching', v_hit.n);
end $function$;

create or replace function security.fee_page_schedule_lists_v1(p_provider uuid, p_year integer, p_keys text[])
returns table (schedule_key text, evidence_id uuid)
language sql
stable
security definer
set search_path to ''
as $function$
  -- CF-247 s2151: the named fee lists that are registered, active and read (not capture only) for p_year, each with its newest stored copy of this university
  select r.schedule_key, e.id
    from pipeline.fee_schedule_registrations r
    cross join lateral (select a.id from pipeline.evidence_artifacts a
                         where lower(a.source_url) = lower(r.url)  -- the registered list's own address (index evidence_artifacts_source_url_pattern_idx)
                           and a.metadata->>'kind' = 'provider_fee_schedule' and a.metadata->>'schedule' = r.schedule_key
                           and a.metadata->>'provider_id' = p_provider::text and a.metadata->>'fee_year' = p_year::text
                         order by a.captured_at desc, a.id limit 1) e
   where r.schedule_key = any (p_keys) and r.state = 'active' and r.fee_year = p_year and not coalesce(r.capture_only, false)
$function$;
revoke all on function security.fee_page_schedule_lists_v1(uuid, integer, text[]) from public, anon, authenticated;
revoke all on function security.fee_page_schedule_year_v1(uuid, uuid, integer, numeric) from public, anon, authenticated;
comment on function security.fee_page_schedule_year_v1(uuid, uuid, integer, numeric) is 'CF-247 s2151 (release 115b): proves the year of a course-page fee printed with no year from the university''s registered fee lists named by reader rule fees.page_fee_validated_by_schedule (an exact amount of the target year''s list, the course without its own row); else the hold reason.';
comment on function security.fee_page_schedule_lists_v1(uuid, integer, text[]) is 'CF-247 s2151: the named registered fee lists of a year with their newest stored copy (evidence) for the university.';

-- the writer: replaced whole, against the definition read on 22 Dec 2026 (md5 2808dc41)
do $pre$
begin
  if md5(replace(pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure), chr(13), '')) <> '2808dc41a3806a27dbef6a31c5740eb1' then
    raise exception 's2151 pre-check: security.reader_job_admit_fees_v1 changed since it was read';
  end if;
end $pre$;

create or replace function security.reader_job_admit_fees_v1(p_job uuid, p_fence jsonb DEFAULT NULL::jsonb)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- the trusted caller's step after a fields job: each reading whose fee was found and whose CRICOS code is the course's own becomes a row for the native
-- GDAM writer (Stage 3: C26 period, C27 VET, C28 proof, locks, fence, C29, C30); the container never writes canonical data
-- s1604: each row carries the time its page was read (read_at), so a value written after it is kept
-- CF-247 s2151 (release 115b): a reading with year_basis fee_schedule (the page prints no year) is written only when the university's registered fee
-- list proves the year (security.fee_page_schedule_year_v1), marked indicative; both evidence ids are kept in pipeline.fee_page_year_proofs
declare j pipeline.reader_jobs%rowtype; v_rows jsonb; v_held jsonb; v_out jsonb;
begin
  select * into j from pipeline.reader_jobs x where x.id = p_job;
  if j.id is null or j.route not in ('fields_v1', 'crawl_page', 'reparse') then raise exception 'INVALID_INPUT: a fields job is required' using errcode = '22023'; end if;
  perform security.typed_job_record_v1(p_job);  -- CF-247 s1966 part 2: the typed outcomes of the job, recorded once
  with base as (
    select r.output, r.evidence_id, r.recorded_at, g.course_id, c.provider_id,
           (r.output->'fee'->>'year_basis') is not distinct from 'fee_schedule' sy
      from pipeline.reader_job_item_results r
      join pipeline.coverage_course_pages g on g.evidence_id = r.evidence_id and g.status = 'bound'
      join catalogue.courses c on c.id = g.course_id
     where r.job_id = p_job and r.status = 'ok' and r.output->'fee' is not null and jsonb_typeof(r.output->'fee') = 'object'
       and upper(r.output->>'cricos') = upper(c.course_code) and (r.output->'fee'->>'year') is not null
       and (jsonb_typeof(p_fence->'scope_courses') is distinct from 'array' or p_fence->'scope_courses' ? g.course_id::text)  -- CF-247 s2117: the write scope
       and security.typed_allows_v1(p_job, r.evidence_id, g.course_id, c.provider_id, 'fees', 1, r.output->'fee'->>'amount')  -- CF-247 s1966 part 2
  ), chk as (
    select b.*, case when b.sy then security.fee_page_schedule_year_v1(b.provider_id, b.course_id, (b.output->'fee'->>'year')::int,
                                                                       case when b.output->'fee'->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (b.output->'fee'->>'amount')::numeric end) end ck
      from base b
  )
  select coalesce(jsonb_agg(jsonb_build_object('course_id', k.course_id, 'fee_year', (k.output->'fee'->>'year')::int, 'amount', (k.output->'fee'->>'amount')::numeric,
           'period', coalesce(k.output->>'fee_period', 'year'), 'source_id', security.coverage_sweep_source(k.provider_id), 'evidence_id', k.evidence_id,
           'row_text', k.output->'fee'->>'quote', 'source_fee_key', lower(k.output->>'cricos') || ':international:' || coalesce(k.output->'fee'->>'year', '') || ':' || coalesce(k.output->>'fee_period', 'year') || ':page',
           'read_at', k.recorded_at,
           'notes', case when k.sy then 'indicative: the course page prints no year; year ' || (k.output->'fee'->>'year') || ' from the university''s fee list '
                                        || (k.ck->>'schedule_key') || ' (evidence ' || (k.ck->>'schedule_evidence_id') || '), which prints the same amount | ' else '' end
                    || 'reader container job ' || p_job::text || ' (' || j.reader_version || '): ' || coalesce(k.output->'fee'->>'quote', ''),
           'year_from_schedule', case when k.sy then k.ck end)) filter (where not k.sy or coalesce((k.ck->>'ok')::boolean, false)), '[]'::jsonb),
         coalesce(jsonb_agg(jsonb_build_object('course_id', k.course_id, 'evidence_id', k.evidence_id, 'amount', k.output->'fee'->>'amount',
                                               'reason', k.ck->>'reason', 'detail', k.ck->>'detail'))
                  filter (where k.sy and not coalesce((k.ck->>'ok')::boolean, false)), '[]'::jsonb)
    into v_rows, v_held
    from chk k;
  v_out := security.native_fee_admit_v1(v_rows, p_fence, 'reader_job:' || p_job::text);
  insert into pipeline.fee_page_year_proofs as p (fee_id, course_id, fee_year, amount, page_evidence_id, schedule_key, schedule_evidence_id, job_id)
  select distinct on ((x->>'fee_id')::uuid) (x->>'fee_id')::uuid, (w->>'course_id')::uuid, (w->>'fee_year')::int, (w->>'amount')::numeric, (w->>'evidence_id')::uuid,
         w->'year_from_schedule'->>'schedule_key', (w->'year_from_schedule'->>'schedule_evidence_id')::uuid, p_job
    from jsonb_array_elements(coalesce(v_out->'rows', '[]'::jsonb)) x
    join jsonb_array_elements(v_rows) w on w->>'course_id' = x->>'course_id' and w->>'source_fee_key' = x->>'source_fee_key'
   where jsonb_typeof(w->'year_from_schedule') = 'object' and x->>'outcome' in ('admitted', 'unchanged') and x->>'fee_id' is not null
   order by (x->>'fee_id')::uuid, (w->>'evidence_id')
  on conflict (fee_id) do update set amount = excluded.amount, page_evidence_id = excluded.page_evidence_id, schedule_key = excluded.schedule_key,
                                     schedule_evidence_id = excluded.schedule_evidence_id, job_id = excluded.job_id, recorded_at = now();
  return v_out || jsonb_build_object('page_fee_year_held', v_held);
end $function$;

do $e$
declare v_def text := replace(pg_get_functiondef('security.d74_fee_proofs_v2(uuid,uuid,integer)'::regprocedure), chr(13), ''); v_old text := $oa$        or security.d74_year_source_v2(p_provider,p_job,p_year,cfg.year_sources,f.quote,f.source_url,f.printed) is null then 'TARGET_YEAR_UNPROVED'$oa$; v_new text := $na$        or (f.fee->>'year_basis' is distinct from 'fee_schedule'  -- CF-247 s2151: a page fee with no printed year takes its year from the fee list below
            and security.d74_year_source_v2(p_provider,p_job,p_year,cfg.year_sources,f.quote,f.source_url,f.printed) is null) then 'TARGET_YEAR_UNPROVED'
      -- CF-247 s2151 (release 115b): the year of a page fee printed with no year comes only from the university's registered fee list
      when f.fee->>'year_basis' = 'fee_schedule' and not coalesce((security.fee_page_schedule_year_v1(p_provider,f.course_id,p_year,f.amount)->>'ok')::boolean,false)
        then coalesce(security.fee_page_schedule_year_v1(p_provider,f.course_id,p_year,f.amount)->>'reason','TARGET_YEAR_UNPROVED')$na$;
begin
  if md5(v_def) <> '6d2fc78453c8a314e332418573273c53' then raise exception 's2151 pre-check: security.d74_fee_proofs_v2(uuid,uuid,integer) changed since it was read (definition md5 %)', md5(v_def); end if;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's2151 pre-check: security.d74_fee_proofs_v2(uuid,uuid,integer): the edited fragment must occur exactly once'; end if;
  execute replace(v_def, v_old, v_new);
end $e$;

do $e$
declare v_def text := replace(pg_get_functiondef('security.uni_adapter_mapping_check_v1(jsonb)'::regprocedure), chr(13), ''); v_old text := $ob$    -- s1588 (B3): the fee's own label decides its period
$ob$; v_new text := $nb$    -- CF-247 s2151 (release 115b): a course-page fee with no year, whose year a registered fee list proves (reader rule fees.page_fee_validated_by_schedule)
    if coalesce((p->'fee'->>'year_from_schedule')::boolean, false) then
      if coalesce((p->'fee'->>'year_from_page')::boolean, false) then
        v_err := v_err || 'fee.year_from_schedule and fee.year_from_page cannot both be set'::text;
      elsif coalesce(btrim(p->'patterns'->>'fee_page_year'), '') = '' or (p->'patterns'->>'fee_page_year') ~ '[{](next_)?year[}]' then
        v_err := v_err || 'fee.year_from_schedule needs patterns.fee_page_year naming no year (release 115b)'::text;
      end if;
    end if;
    -- s1588 (B3): the fee's own label decides its period
$nb$;
begin
  if md5(v_def) <> '93ba7601c3aacdb145c049322365d282' then raise exception 's2151 pre-check: security.uni_adapter_mapping_check_v1(jsonb) changed since it was read (definition md5 %)', md5(v_def); end if;
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 's2151 pre-check: security.uni_adapter_mapping_check_v1(jsonb): the edited fragment must occur exactly once'; end if;
  execute replace(v_def, v_old, v_new);
end $e$;

-- read-back
do $rb$
declare d text := pg_get_functiondef('security.d74_fee_proofs_v2(uuid,uuid,integer)'::regprocedure);
        w text := pg_get_functiondef('security.reader_job_admit_fees_v1(uuid,jsonb)'::regprocedure);
        c jsonb;
begin
  if strpos(d, 'security.fee_page_schedule_year_v1(p_provider,f.course_id,p_year,f.amount)') = 0 then raise exception 's2151 read-back: D74 has no fee list year'; end if;
  if strpos(w, 'insert into pipeline.fee_page_year_proofs') = 0 or strpos(w, 'security.fee_page_schedule_year_v1(b.provider_id') = 0 then raise exception 's2151 read-back: the writer has no fee list year'; end if;
  c := security.uni_adapter_mapping_check_v1('{"page_view":{"type":"none"},"discovery":{"method":"map"},"identity":{"rule":"cricos_on_page"},"fee":{"period":"year","year_from_schedule":true}}'::jsonb);
  if (c->>'ok')::boolean or strpos(c::text, 'fee.year_from_schedule needs patterns.fee_page_year') = 0 then raise exception 's2151 read-back: the mapping check accepts year_from_schedule without its pattern: %', c; end if;
  if not exists (select 1 from pipeline.reader_rule_keys where field = 'fees' and rule_key = 'page_fee_validated_by_schedule') then raise exception 's2151 read-back: no rule key'; end if;
  if (security.fee_page_schedule_year_v1(null, null, null, null)->>'ok')::boolean then raise exception 's2151 read-back: an empty call passed'; end if;
end $rb$;
