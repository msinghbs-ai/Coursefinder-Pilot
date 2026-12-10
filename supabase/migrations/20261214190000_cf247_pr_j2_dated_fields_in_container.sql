-- CF-247 PR J "Prove in container, promote in DB", part 2: intakes, closing dates and durations.
-- Approval (RULE 0.1): APPROVED BY NAME, in writing, by the Platform Admin, 10 Dec 2026 15:33 AEDT (COORD-20261210-1535-APPROVED-J); part 2 under the same
--   approval, one release after part 1 (20261214170000, Pilot #2177), as stated in DEVB-20261210-023/024 and the design note (admin #1887).
-- 1. security.d74_proof_snapshot_v1 adds intakes (date_formats, year_sources, the active intakes mapping's calendar block) and duration (patterns, unit
--    words) to the snapshot; the reader container (d74-proof.ts v2) then answers intake, closing-date and duration rows beside fees and English.
-- 2. pipeline.d74_proved_rows holds those rows (pipeline.d74_proved_candidates allows only fees and English, and a check constraint is never dropped by a
--    migration); security.d74_candidate_capture_tg_v1 writes both.
-- 3. security.d74_intake_proofs_from_candidates_v1, security.d74_deadline_proofs_from_candidates_v1, security.d74_duration_proofs_from_candidates_v1: the same
--    columns and reasons as D74's security.d74_intake_proofs_v1 / d74_deadline_proofs_v1 / d74_duration_proofs_v1, in D74's order; the page checks from
--    the container, the live checks here (binding, identity, campus, the approved calendar for Rule B and calendar defaults, manual locks, live intakes,
--    on_filled, the unit register).
-- 4. security.d74_intake_proofs_pick_v1 / d74_deadline_proofs_pick_v1 / d74_duration_proofs_pick_v1; security.d74_intake_batch_v1, d74_deadline_batch_v1 and
--    d74_duration_batch_v1 read through them (one guarded edit each). Their existing ticks (d74-verified-intakes, d74-verified-deadline-duration) promote.
-- 5. Equivalence for the three fields: pipeline.d74_proof_equivalence_rows, security.d74_proof_compare_rows_v1; the compare tick, the job coverage, the
--    clean test and the report read both tables.
-- 6. d74.equivalence_scope (rules_sha, the default and as before: the clean test counts jobs on the job's own build and rules sha-256; build: at least
--    d74.equivalence_min_jobs jobs of the field on the build across universities with no difference, and at least one equal job on the job's own rules
--    sha-256). S2 COORD chooses (DEVB-20261210-032).
-- Replaces: security.d74_proof_snapshot_v1 (md5 c3217c6561fe4994270417b7e53a2b52), security.d74_candidate_capture_tg_v1 (0ef73a07bdaa88c6a04512a46a70a234),
--   security.d74_job_rules_v1 (48ec9df8b819202482947f85dde4c1e1), security.d74_proof_equivalence_clean_v1 (b0bb99e22fe67814abf26872da75b9aa),
--   security.d74_proof_compare_tick_v1 (e0812177d94e09eb9ac8df1c10f0ec05), security.d74_proof_equivalence_report_v1 (5bd9f3858403bb13f127282077d87ad8),
--   security.d74_intake_batch_v1 (2f624ec678b82865110aafc7a3b0cecb), security.d74_deadline_batch_v1 (73c1a396172a0a4fd4ce5b2500fba9e2),
--   security.d74_duration_batch_v1 (472fb74b023d081728e2b867f1787445).
-- Retires: nothing (D74's own proofs stay the fallback and the reference).
-- Guards: md5 pre-checks; edit points found exactly once. G1: no new job (the existing ticks and d74-proof-compare). G2: every number a setting. G3: no
--   consumer object. Manual locks untouched (checked as D74 checks them). No catalogue value. Nothing dropped or deleted. Spend: none.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $pre$
declare x record;
begin
  for x in select * from (values
    ('security.d74_proof_snapshot_v1(uuid,integer,jsonb)', 'c3217c6561fe4994270417b7e53a2b52'),
    ('security.d74_candidate_capture_tg_v1()', '0ef73a07bdaa88c6a04512a46a70a234'),
    ('security.d74_job_rules_v1(uuid,uuid,text,integer)', '48ec9df8b819202482947f85dde4c1e1'),
    ('security.d74_proof_equivalence_clean_v1(text,text,text)', 'b0bb99e22fe67814abf26872da75b9aa'),
    ('security.d74_proof_compare_tick_v1()', 'e0812177d94e09eb9ac8df1c10f0ec05'),
    ('security.d74_proof_equivalence_report_v1()', '5bd9f3858403bb13f127282077d87ad8'),
    ('security.d74_intake_batch_v1(uuid,uuid,integer,integer)', '2f624ec678b82865110aafc7a3b0cecb'),
    ('security.d74_deadline_batch_v1(uuid,uuid,integer,integer)', '73c1a396172a0a4fd4ce5b2500fba9e2'),
    ('security.d74_duration_batch_v1(uuid,uuid,integer,integer)', '472fb74b023d081728e2b867f1787445')) v(sig, m)
  loop
    if md5(pg_get_functiondef(x.sig::regprocedure)) <> x.m then raise exception 'PR J part 2 pre-check: % is not the expected live body', x.sig; end if;
  end loop;
end $pre$;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, updated_at)
values ('pipeline', 'd74.equivalence_scope', 'D74: how the container proof is proven equal',
  'rules_sha: at least d74.equivalence_min_jobs jobs compared on the job''s own reader build and rules (each university''s own rules). build: that many jobs of the field on the build across universities with no difference, and at least one equal job on the job''s own rules. Any difference blocks the field either way.',
  'text', '"rules_sha"'::jsonb, null, null, 'scope', 3809, 'CF-247 PR J part 2', 'D74 admission', 'security.d74_proof_equivalence_clean_v2', now())
on conflict (toolset_key, key) do nothing;

-- 1. the snapshot: intakes and duration
do $edit$
declare v_def text := pg_get_functiondef('security.d74_proof_snapshot_v1(uuid,integer,jsonb)'::regprocedure);
  v_old text := $a$    -- security.ielts_named_block_v1 reads the global rows (provider null)$a$;
  v_new text := $a$    -- PR J part 2: the intake (and closing date) and duration rules, and the active intakes mapping's calendar block (security.d74_calendar_intakes_v1)
    'intakes', jsonb_build_object(
      'date_formats', case when jsonb_typeof(security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null)) = 'array'
                           then security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null) else '[]'::jsonb end,
      'year_sources', coalesce(security.reader_rule_v1(p_provider, 'intakes', 'year_sources', null), '[]'::jsonb),
      'calendar', security.d74_active_mapping_v1(p_provider, 'intakes') -> 'calendar'),
    'duration', jsonb_build_object(
      'patterns', case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'duration_patterns', null)) = 'array'
                       then security.reader_rule_v1(p_provider, 'all', 'duration_patterns', null) else '[]'::jsonb end,
      'unit_words', case when jsonb_typeof(security.reader_rule_v1(p_provider, 'all', 'duration_unit_words', null)) = 'array'
                         then security.reader_rule_v1(p_provider, 'all', 'duration_unit_words', null) else '[]'::jsonb end),
    -- security.ielts_named_block_v1 reads the global rows (provider null)$a$;
begin
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then raise exception 'PR J part 2: the snapshot edit point is not found exactly once'; end if;
  execute replace(v_def, v_old, v_new);
end $edit$;

-- 2. the part 2 holding table and its capture
create table if not exists pipeline.d74_proved_rows (
  id bigint generated always as identity primary key,
  evidence_id uuid not null,
  route text not null,
  reader_version text not null,
  stored_by_job uuid not null,
  provider_id uuid,
  field text not null check (field in ('intakes', 'deadline', 'duration')),
  ordinal integer not null default 1,
  reporting_year integer not null,
  evidence_sha256 text,
  portable boolean not null,
  why text,
  value jsonb not null default '{}'::jsonb,
  quote text,
  checks jsonb not null default '{}'::jsonb,
  reader_build text,
  rules_sha text,
  proof_version text,
  created_at timestamptz not null default now(),
  unique (evidence_id, route, reader_version, field, ordinal)
);
comment on table pipeline.d74_proved_rows is 'CF-247 PR J part 2: page-local D74 check outcomes the reader container proved at read time for intakes (one row a fact), closing dates and durations of one fields_v1 reading, with the rules sha-256. The live checks are added by security.d74_*_proofs_from_candidates_v1; nothing here is admitted by itself.';
create index if not exists d74_proved_rows_job_idx on pipeline.d74_proved_rows (stored_by_job, field);
alter table pipeline.d74_proved_rows enable row level security;
revoke all on pipeline.d74_proved_rows from anon, authenticated;

create or replace function security.d74_candidate_capture_tg_v1()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
-- PR J: one row a field of the reading's d74_proof block (fees, English in pipeline.d74_proved_candidates; part 2: intakes one row a fact, closing date,
-- duration in pipeline.d74_proved_rows); a reading stored again (conflict) changes nothing
declare p jsonb := new.output -> 'd74_proof'; x jsonb; f jsonb; v_prov uuid; v_year int; k int;
begin
  if new.route <> 'fields_v1' or new.status <> 'ok' or jsonb_typeof(p) <> 'object' or jsonb_typeof(p -> 'rows') <> 'array' then return new; end if;
  select pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) into v_prov from pipeline.evidence_artifacts e where e.id = new.evidence_id;
  v_year := case when coalesce(p ->> 'year', '') ~ '^[0-9]{4}$' then (p ->> 'year')::int else 0 end;
  for x in select e from jsonb_array_elements(p -> 'rows') e where jsonb_typeof(e) = 'object' loop
    if x ->> 'field' in ('fees', 'english') then
      insert into pipeline.d74_proved_candidates (evidence_id, route, reader_version, stored_by_job, provider_id, field, reporting_year, evidence_sha256, portable, why,
                                                  value, quote, quote_start, checks, year_source, identity, reader_build, rules_sha, proof_version)
      values (new.evidence_id, new.route, new.reader_version, new.job_id, v_prov, x ->> 'field', v_year, new.evidence_sha256,
              coalesce((x ->> 'portable')::boolean, false), left(x ->> 'why', 300),  -- fixed: the stored reason's length
              case x ->> 'field' when 'fees' then jsonb_build_object('amount', x -> 'amount', 'period', x -> 'period')
                   else jsonb_build_object('source', x -> 'source', 'overall', x -> 'overall', 'minimum_band', x -> 'minimum_band', 'components', x -> 'components') end,
              x ->> 'quote', case when coalesce(x ->> 'quote_start', '') ~ '^-?[0-9]{1,9}$' then (x ->> 'quote_start')::int end,
              coalesce(x -> 'checks', '{}'::jsonb), x ->> 'year_source', p -> 'identity', new.reader_build, p ->> 'rules_sha', p ->> 'version')
      on conflict (evidence_id, route, reader_version, field) do nothing;
    elsif x ->> 'field' = 'intakes' then
      k := 0;
      if jsonb_array_length(coalesce(x -> 'rows', '[]'::jsonb)) = 0 then  -- a reading the container could not judge: one row, not portable
        insert into pipeline.d74_proved_rows (evidence_id, route, reader_version, stored_by_job, provider_id, field, ordinal, reporting_year, evidence_sha256, portable, why,
                                              value, quote, checks, reader_build, rules_sha, proof_version)
        values (new.evidence_id, new.route, new.reader_version, new.job_id, v_prov, 'intakes', 0, v_year, new.evidence_sha256, coalesce((x ->> 'portable')::boolean, false),
                left(x ->> 'why', 300), '{}'::jsonb, null, coalesce(x -> 'checks', '{}'::jsonb), new.reader_build, p ->> 'rules_sha', p ->> 'version')  -- fixed: the stored reason's length
        on conflict do nothing;
      end if;
      for f in select e from jsonb_array_elements(coalesce(x -> 'rows', '[]'::jsonb)) e where jsonb_typeof(e) = 'object' loop
        insert into pipeline.d74_proved_rows (evidence_id, route, reader_version, stored_by_job, provider_id, field, ordinal, reporting_year, evidence_sha256, portable, why,
                                              value, quote, checks, reader_build, rules_sha, proof_version)
        values (new.evidence_id, new.route, new.reader_version, new.job_id, v_prov, 'intakes',
                case when coalesce(f ->> 'ordinal', '') ~ '^[0-9]{1,4}$' then (f ->> 'ordinal')::int else 0 end, v_year, new.evidence_sha256,
                coalesce((x ->> 'portable')::boolean, false), left(x ->> 'why', 300),  -- fixed: the stored reason's length
                coalesce(f -> 'fact', '{}'::jsonb), f -> 'fact' ->> 'quote', coalesce(x -> 'checks', '{}'::jsonb) || coalesce(f -> 'checks', '{}'::jsonb),
                new.reader_build, p ->> 'rules_sha', p ->> 'version')
        on conflict do nothing;
      end loop;
    elsif x ->> 'field' in ('deadline', 'duration') then
      insert into pipeline.d74_proved_rows (evidence_id, route, reader_version, stored_by_job, provider_id, field, ordinal, reporting_year, evidence_sha256, portable, why,
                                            value, quote, checks, reader_build, rules_sha, proof_version)
      values (new.evidence_id, new.route, new.reader_version, new.job_id, v_prov, x ->> 'field', 1, v_year, new.evidence_sha256,
              coalesce((x ->> 'portable')::boolean, false), left(x ->> 'why', 300),  -- fixed: the stored reason's length
              case x ->> 'field' when 'deadline' then jsonb_build_object('date', x -> 'date')
                   else jsonb_build_object('n', x -> 'n', 'value', x -> 'value', 'unit', x -> 'unit') end,
              x ->> 'quote', coalesce(x -> 'checks', '{}'::jsonb), new.reader_build, p ->> 'rules_sha', p ->> 'version')
      on conflict do nothing;
    end if;
  end loop;
  return new;
end $function$;

-- the job's readings with their part 2 rows, scoped, identified and bound as security.d74_course_pages_v1 does
create or replace function security.d74_candidate_rows_pages_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
returns table(evidence_id uuid, content_hash text, source_url text, storage_path text, evidence_sha256 text, printed_exists boolean, course_id uuid, bound boolean,
              cand pipeline.d74_proved_rows)
language sql
stable
security definer
set search_path to ''
as $function$
    select result.evidence_id, e.content_hash, e.source_url, e.storage_path, result.evidence_sha256,
      -- D74 proves against the stored page text; here only whether it exists (the container proved on the same text)
      exists (select from pipeline.reader_job_results t where t.evidence_id = e.id and t.evidence_sha256 = e.content_hash and t.route = 'page_text_v1'
                and t.status = 'ok' and nullif(t.output->>'text', '') is not null) printed_exists,
      identity.course_id,
      security.provider_page_host_v1(p_provider, e.source_url) = 'own' and (
        exists (select from catalogue.course_links l where l.course_id = identity.course_id
          and l.status = 'active' and l.link_type in ('official_course', 'official') and security.d74_same_course_page_v1(p_provider, l.url, e.source_url))) bound,
      cand
    from pipeline.reader_jobs job
    join pipeline.reader_job_manifests manifest on manifest.job_id = job.id
    cross join (select (select security.d74_shared_hosts_v1(p_provider)) hosts) scope
    join catalogue.providers provider on provider.id = p_provider and provider.lifecycle_status = 'active'
    join ref.countries country on country.id = provider.country_id and country.iso_alpha2 = 'AU'
    join ref.provider_types provider_type on provider_type.id = provider.provider_type_id and provider_type.code in ('university', 'university_college')
    join pipeline.reader_job_item_results result on result.job_id = job.id and result.status = 'ok'
    join pipeline.evidence_artifacts e on e.id = result.evidence_id
    join pipeline.d74_proved_rows cand on cand.evidence_id = result.evidence_id and cand.route = result.route and cand.reader_version = result.reader_version
      and cand.field = p_field and cand.reporting_year = p_year and cand.ordinal > 0
    left join lateral (
      with printed_code as materialized (
        select distinct c.id course_id from catalogue.course_registrations cr
        join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider and c.lifecycle_status = 'active'
        where lower(cr.scheme) = 'cricos' and upper(btrim(cr.registration_code)) = upper(result.output->>'cricos')
      ), candidates as (
        select course_id from printed_code union all
        select l.course_id from security.d74_official_link_recheck_identity_v1(p_provider, p_job, e.id, e.content_hash, e.source_url,
          (select t.output->>'text' from pipeline.reader_job_results t
           where t.evidence_id = e.id and t.evidence_sha256 = e.content_hash and t.route = 'page_text_v1'
            and t.status = 'ok' and nullif(btrim(t.output->>'text'), '') is not null
            and exists (select from pipeline.reader_job_items i where i.evidence_id = t.evidence_id and i.route = t.route
                         and i.result_reader_version = t.reader_version and i.fenced)
           order by t.recorded_at desc limit 1)) l
        where not exists (select from printed_code)
        union all
        select l.course_id from catalogue.course_links l
          join catalogue.courses c2 on c2.id = l.course_id and c2.provider_id = p_provider and c2.lifecycle_status = 'active'
          cross join lateral (select security.mapping_course_code_pattern_v1(p_provider) re) cc
         where not exists (select from printed_code) and cc.re is not null
           and l.status = 'active' and l.link_type in ('official_course', 'official')
           and exists (select from jsonb_array_elements(case when jsonb_typeof(manifest.mappings) = 'array' then manifest.mappings else '[]'::jsonb end) mm
                        join pipeline.uni_adapter_mapping_versions mv on mv.provider_id = p_provider and pg_input_is_valid(mm->>'mapping_version', 'integer')
                          and mv.version = (mm->>'mapping_version')::integer
                       where mm->>'provider_id' = p_provider::text and mv.mapping #>> '{identity,rule}' = 'course_code')
           and substring(e.source_url from cc.re) is not null
           and upper(substring(l.url from cc.re)) = upper(substring(e.source_url from cc.re))
      )
      select (array_agg(distinct course_id))[1] course_id from candidates having count(distinct course_id) = 1
    ) identity on true
    where job.id = p_job and job.route = 'fields_v1' and job.state = 'done'
      and coalesce(job.finished_at, job.created_at) >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::integer)
      and exists (select from jsonb_array_elements(manifest.mappings) m where m->>'provider_id' = p_provider::text)
      and security.provider_page_host_v1(p_provider, e.source_url) = 'own'
      and (not security.d74_host_in_v1(e.source_url, scope.hosts) or security.d74_url_in_mapping_v1(p_provider, manifest.mappings, e.source_url))
$function$;
revoke all on function security.d74_candidate_rows_pages_v1(uuid, uuid, text, integer) from public, anon, authenticated;
comment on function security.d74_candidate_rows_pages_v1(uuid, uuid, text, integer) is
  'CF-247 PR J part 2: a job''s readings with their container proof rows (intakes, closing dates, durations), scoped, identified and bound exactly as security.d74_course_pages_v1 does.';

-- 3. the proofs from candidates
create or replace function security.d74_intake_proofs_from_candidates_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, campus_id uuid, start_date date, intake_label text, quote text, sha256 text, reason text)
language sql
stable
security definer
set search_path to ''
as $function$
  with cfg as materialized (
    select coalesce(security.reader_rule_v1(p_provider, 'intakes', 'campus_aliases', null), '{}'::jsonb) campus_aliases,
      security.reader_rule_v1(p_provider, 'intakes', 'on_filled', null) #>> '{}' on_filled
  ), reads as (
    select p.*, (p.cand).value fact, (p.cand).ordinal::bigint ordinal, (p.cand).checks ck,
      case when pg_input_is_valid((p.cand).value->>'date', 'date') then ((p.cand).value->>'date')::date end read_date
    from security.d74_candidate_rows_pages_v1(p_provider, p_job, 'intakes', p_year) p
  ), scoped as (
    select r.*, location.id campus_id
    from reads r cross join cfg left join lateral (
      select (array_agg(c.id))[1] id from catalogue.campuses c
      where c.provider_id = p_provider and c.status = 'active' and nullif(btrim(r.fact->>'campus'), '') is not null
        and (lower(btrim(c.name)) = lower(btrim(r.fact->>'campus')) or
          c.id::text = cfg.campus_aliases->>lower(btrim(r.fact->>'campus')) or
          regexp_replace(c.name, '^[^-]+ - ', '') is distinct from c.name and  -- fixed: a register name "University - Campus" keeps the campus words (as D74)
          array(select t from regexp_split_to_table(lower(regexp_replace(c.name, '^[^-]+ - ', '')), '[^[:alnum:]]+') t
            where t <> '' order by t) = array(select t from regexp_split_to_table(lower(r.fact->>'campus'), '[^[:alnum:]]+') t
            where t <> '' order by t))
      having count(*) = 1
    ) location on true
  )
  select r.evidence_id, r.ordinal, r.course_id, r.campus_id, r.read_date,
    coalesce(nullif(btrim(r.fact->>'period'), ''), to_char(r.read_date, 'FMMonth')), r.fact->>'quote', r.content_hash,
    case
      when r.storage_path is null or r.content_hash is null or r.evidence_sha256 is distinct from r.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when (r.ck->>'domestic_view')::boolean then 'DOMESTIC_VIEW_SELECTED'
      when r.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when (r.ck->>'international_view')::boolean is distinct from true then 'INTERNATIONAL_VIEW_UNPROVED'
      when (r.ck->>'target_year')::boolean is distinct from true then 'TARGET_YEAR_UNPROVED'
      when r.fact->>'kind' = 'calendar_default' then coalesce(
        security.d74_calendar_default_v1(p_provider, p_year, r.fact)->>'reason',
        coalesce(security.d74_intake_on_filled_v1(cfg.on_filled, r.course_id, p_year, coalesce(nullif(btrim(r.fact->>'period'), ''), to_char(r.read_date, 'FMMonth')),
          r.campus_id, r.read_date, false), 'ROW_VERIFIED'))
      when not r.printed_exists or (r.ck->>'quote_on_page')::boolean is distinct from true then 'QUOTE_NOT_ON_PAGE'
      when nullif(btrim(r.fact->>'campus'), '') is not null and r.campus_id is null then 'CAMPUS_UNPROVED'
      when r.fact->>'kind' is distinct from 'dated' then coalesce(
        security.d74_rule_b_v1(p_provider, p_year, r.fact->>'kind', r.fact->>'period', r.fact->>'quote', r.read_date)->>'reason',
        coalesce(security.d74_intake_on_filled_v1(cfg.on_filled, r.course_id, p_year, coalesce(nullif(btrim(r.fact->>'period'), ''), to_char(r.read_date, 'FMMonth')),
          r.campus_id, r.read_date, false), 'ROW_VERIFIED'))
      when (r.ck->>'date_in_quote')::boolean is distinct from true then 'DATE_NOT_IN_QUOTE'
      when security.d74_intake_on_filled_v1(cfg.on_filled, r.course_id, p_year, coalesce(nullif(btrim(r.fact->>'period'), ''), to_char(r.read_date, 'FMMonth')),
        r.campus_id, r.read_date, true) is not null
        then security.d74_intake_on_filled_v1(cfg.on_filled, r.course_id, p_year, coalesce(nullif(btrim(r.fact->>'period'), ''), to_char(r.read_date, 'FMMonth')),
          r.campus_id, r.read_date, true)
      else 'ROW_VERIFIED'
    end
  from scoped r cross join cfg order by r.evidence_id, r.ordinal
$function$;
revoke all on function security.d74_intake_proofs_from_candidates_v1(uuid, uuid, integer) from public, anon, authenticated;
comment on function security.d74_intake_proofs_from_candidates_v1(uuid, uuid, integer) is
  'CF-247 PR J part 2: security.d74_intake_proofs_v1''s rows and reasons, in its order, from the container''s page checks (pipeline.d74_proved_rows) and the live checks here.';

create or replace function security.d74_deadline_proofs_from_candidates_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, intake_id uuid, deadline date, quote text, sha256 text, reason text)
language sql
stable
security definer
set search_path to ''
as $function$
  with pages as (
    select p.*, (p.cand).quote quote, (p.cand).checks ck,
           case when pg_input_is_valid((p.cand).value->>'date', 'date') then ((p.cand).value->>'date')::date end read_date
      from security.d74_candidate_rows_pages_v1(p_provider, p_job, 'deadline', p_year) p
  ), target as (
    select pg.*, nxt.start_date next_start,
           (select array_agg(i.id order by i.id) from catalogue.course_intakes i
             where i.course_id = pg.course_id and i.status = 'active' and i.intake_year = p_year and i.start_date = nxt.start_date) intake_ids,
           exists (select from catalogue.course_intakes i where i.course_id = pg.course_id and i.status = 'active' and i.start_date is not null
                     and i.start_date > pg.read_date and i.start_date < nxt.start_date) earlier_start
      from pages pg
      left join lateral (select min(i.start_date) start_date from catalogue.course_intakes i
                          where i.course_id = pg.course_id and i.status = 'active' and i.intake_year = p_year and i.start_date > pg.read_date) nxt on true
  )
  select t.evidence_id, x.ord, t.course_id, x.intake_id, t.read_date, t.quote, t.content_hash,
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
      when t.next_start is null then 'NO_REPORTING_YEAR_INTAKE_AFTER_DEADLINE'
      when t.earlier_start then 'DEADLINE_FOR_EARLIER_INTAKE'
      when t.next_start - t.read_date > security.pipeline_num_v1('d74.deadline_max_days_before_start', 180) then 'DEADLINE_TOO_FAR_BEFORE_START'
      when x.deadline_now is not null and x.deadline_now = t.read_date then 'FIELD_ALREADY_FILLED'
      when x.deadline_now is not null then 'DEADLINE_CONFLICT'
      else 'ROW_VERIFIED' end
  from target t
  cross join lateral (select u.intake_id, u.ord, (select i.application_deadline from catalogue.course_intakes i where i.id = u.intake_id) deadline_now
                        from unnest(coalesce(t.intake_ids, array[null::uuid])) with ordinality u(intake_id, ord)) x
  order by t.evidence_id, x.ord
$function$;
revoke all on function security.d74_deadline_proofs_from_candidates_v1(uuid, uuid, integer) from public, anon, authenticated;
comment on function security.d74_deadline_proofs_from_candidates_v1(uuid, uuid, integer) is
  'CF-247 PR J part 2: security.d74_deadline_proofs_v1''s rows and reasons, in its order, from the container''s page checks and the live checks here.';

create or replace function security.d74_duration_proofs_from_candidates_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, duration_value numeric, duration_unit text, quote text, sha256 text, reason text)
language sql
stable
security definer
set search_path to ''
as $function$
  select p.evidence_id, 1::bigint, p.course_id,
    case when (p.cand).value->>'value' ~ '^[0-9]+([.][0-9]+)?$' then ((p.cand).value->>'value')::numeric end, (p.cand).value->>'unit', (p.cand).quote, p.content_hash,
    case
      when p.storage_path is null or p.content_hash is null or p.evidence_sha256 is distinct from p.content_hash then 'RETAINED_HASH_MISMATCH'
      when ((p.cand).checks->>'domestic_view')::boolean then 'DOMESTIC_VIEW_SELECTED'
      when p.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when coalesce(((p.cand).value->>'n')::int, 0) > 1 then 'DURATION_AMBIGUOUS'
      when not ((p.cand).value->>'value' ~ '^[0-9]+([.][0-9]+)?$') or ((p.cand).value->>'value')::numeric <= 0 then 'DURATION_VALUE_INVALID'
      when (p.cand).value->>'unit' is null or not exists (select from catalogue.courses c where c.duration_unit = (p.cand).value->>'unit') then 'DURATION_UNIT_UNKNOWN'
      when ((p.cand).checks->>'quote_on_page')::boolean is distinct from true then 'QUOTE_NOT_ON_PAGE'
      when exists (select from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = p.course_id
                     and l.field in ('duration', 'duration_value', 'duration_unit')) then 'MANUAL_LOCK'
      when exists (select from catalogue.courses c where c.id = p.course_id and c.duration_value is not null) then 'FIELD_ALREADY_FILLED'
      else 'ROW_VERIFIED' end
  from security.d74_candidate_rows_pages_v1(p_provider, p_job, 'duration', p_year) p
  where p.printed_exists  -- D74 reads only pages with stored text
  order by p.evidence_id
$function$;
revoke all on function security.d74_duration_proofs_from_candidates_v1(uuid, uuid, integer) from public, anon, authenticated;
comment on function security.d74_duration_proofs_from_candidates_v1(uuid, uuid, integer) is
  'CF-247 PR J part 2: security.d74_duration_proofs_v1''s rows and reasons, in its order, from the container''s page checks and the live checks here.';

-- 5. coverage and the clean test read both tables
create or replace function security.d74_job_rules_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
returns jsonb language sql stable security definer set search_path to '' as $function$
  -- PR J: the job's reader build; every ok reading of this provider in it must carry a d74_proof block on one rules_sha for the reporting year (part 2
  -- fields: of proof version 2 or later), and every candidate row of the field must be portable (covered = readings)
  select jsonb_build_object('reader_build', (select j.reader_build from pipeline.reader_jobs j where j.id = p_job),
    'readings', count(*),
    'covered', case when count(*) filter (where c.nonportable) = 0
                    then count(*) filter (where r.output -> 'd74_proof' ->> 'year' = p_year::text
                                            and (p_field in ('fees', 'english') or coalesce(r.output -> 'd74_proof' ->> 'version', '') not in ('', 'd74-proof-v1'))) else 0 end,
    'rules_sha', min(r.output -> 'd74_proof' ->> 'rules_sha'), 'rules_shas', count(distinct r.output -> 'd74_proof' ->> 'rules_sha'))
    from pipeline.reader_job_item_results r
    join pipeline.evidence_artifacts e on e.id = r.evidence_id and pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = p_provider
    left join lateral (
      select bool_or(not x.portable) nonportable from (
        select c.portable from pipeline.d74_proved_candidates c where c.evidence_id = r.evidence_id and c.route = r.route and c.reader_version = r.reader_version
           and c.field = p_field and c.reporting_year = p_year
        union all
        select c.portable from pipeline.d74_proved_rows c where c.evidence_id = r.evidence_id and c.route = r.route and c.reader_version = r.reader_version
           and c.field = p_field and c.reporting_year = p_year) x) c on true
   where r.job_id = p_job and r.route = 'fields_v1' and r.status = 'ok'
$function$;

create table if not exists pipeline.d74_proof_equivalence_rows (
  id bigint generated always as identity primary key,
  provider_id uuid not null,
  job_id uuid not null,
  field text not null check (field in ('intakes', 'deadline', 'duration')),
  reporting_year integer not null,
  evidence_id uuid,
  row_number bigint,
  reader_build text,
  rules_sha text,
  d74_reason text,
  candidate_reason text,
  d74_value jsonb,
  candidate_value jsonb,
  equal boolean not null,
  compared_at timestamptz not null default now()
);
comment on table pipeline.d74_proof_equivalence_rows is 'CF-247 PR J part 2: one row a (job, evidence, row, field) where D74''s intake, closing-date or duration proof and the container''s proof were run side by side (read-only); equal only when reason and value agree. A job with nothing to judge on either side is one row with evidence_id null.';
create index if not exists d74_proof_equivalence_rows_key_idx on pipeline.d74_proof_equivalence_rows (field, reader_build, rules_sha, job_id);
alter table pipeline.d74_proof_equivalence_rows enable row level security;
revoke all on pipeline.d74_proof_equivalence_rows from anon, authenticated;

create or replace function security.d74_proof_equivalence_clean_v1(p_field text, p_build text, p_rules_sha text)
returns boolean language sql stable security definer set search_path to '' as $function$
  -- PR J: by d74.equivalence_scope. rules_sha: at least d74.equivalence_min_jobs jobs of the field on this build and rules sha-256, all equal. build: at least
  -- that many jobs of the field on this build across universities, none unequal, and at least one equal job on this rules sha-256.
  with q as (
    select x.job_id, x.equal, x.rules_sha from pipeline.d74_proof_equivalence x where x.field = p_field and x.reader_build = p_build
    union all
    select x.job_id, x.equal, x.rules_sha from pipeline.d74_proof_equivalence_rows x where x.field = p_field and x.reader_build = p_build
  ), scope as (select coalesce(security.toolset_setting('pipeline', 'd74.equivalence_scope') #>> '{}', 'rules_sha') s)
  select case when (select s from scope) = 'build'
    then (select count(distinct q.job_id) >= security.pipeline_num_v1('d74.equivalence_min_jobs', 20)::int and bool_and(q.equal) from q)
         and exists (select from q where q.rules_sha = p_rules_sha and q.equal)
    else (select count(distinct q.job_id) >= security.pipeline_num_v1('d74.equivalence_min_jobs', 20)::int and bool_and(q.equal) from q where q.rules_sha = p_rules_sha) end
$function$;

-- 4. the picks and the batch edits
create or replace function security.d74_intake_proofs_pick_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, campus_id uuid, start_date date, intake_label text, quote text, sha256 text, reason text)
language plpgsql stable security definer set search_path to '' as $function$
begin
  if security.d74_proof_source_v1(p_provider, p_job, 'intakes', p_year) = 'candidates' then
    return query select * from security.d74_intake_proofs_from_candidates_v1(p_provider, p_job, p_year);
  else
    return query select * from security.d74_intake_proofs_v1(p_provider, p_job, p_year);
  end if;
end $function$;
create or replace function security.d74_deadline_proofs_pick_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, intake_id uuid, deadline date, quote text, sha256 text, reason text)
language plpgsql stable security definer set search_path to '' as $function$
begin
  if security.d74_proof_source_v1(p_provider, p_job, 'deadline', p_year) = 'candidates' then
    return query select * from security.d74_deadline_proofs_from_candidates_v1(p_provider, p_job, p_year);
  else
    return query select * from security.d74_deadline_proofs_v1(p_provider, p_job, p_year);
  end if;
end $function$;
create or replace function security.d74_duration_proofs_pick_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, duration_value numeric, duration_unit text, quote text, sha256 text, reason text)
language plpgsql stable security definer set search_path to '' as $function$
begin
  if security.d74_proof_source_v1(p_provider, p_job, 'duration', p_year) = 'candidates' then
    return query select * from security.d74_duration_proofs_from_candidates_v1(p_provider, p_job, p_year);
  else
    return query select * from security.d74_duration_proofs_v1(p_provider, p_job, p_year);
  end if;
end $function$;
revoke all on function security.d74_intake_proofs_pick_v1(uuid, uuid, integer) from public, anon, authenticated;
revoke all on function security.d74_deadline_proofs_pick_v1(uuid, uuid, integer) from public, anon, authenticated;
revoke all on function security.d74_duration_proofs_pick_v1(uuid, uuid, integer) from public, anon, authenticated;
comment on function security.d74_intake_proofs_pick_v1(uuid, uuid, integer) is 'CF-247 PR J part 2: the intake batch''s proof rows: from candidates (security.d74_proof_source_v1) or D74''s own proof.';
comment on function security.d74_deadline_proofs_pick_v1(uuid, uuid, integer) is 'CF-247 PR J part 2: the closing-date batch''s proof rows: from candidates or D74''s own proof.';
comment on function security.d74_duration_proofs_pick_v1(uuid, uuid, integer) is 'CF-247 PR J part 2: the duration batch''s proof rows: from candidates or D74''s own proof.';

do $edit$
declare v_def text; x record;
begin
  for x in select * from (values
    ('security.d74_intake_batch_v1(uuid,uuid,integer,integer)', 'select v.* from security.d74_intake_proofs_v1(p_provider,p_job,p_year) v',
     'select v.* from security.d74_intake_proofs_pick_v1(p_provider,p_job,p_year) v  /* PR J part 2: from candidates or D74 */'),
    ('security.d74_deadline_batch_v1(uuid,uuid,integer,integer)', 'select v.* from security.d74_deadline_proofs_v1(p_provider,p_job,p_year) v',
     'select v.* from security.d74_deadline_proofs_pick_v1(p_provider,p_job,p_year) v  /* PR J part 2: from candidates or D74 */'),
    ('security.d74_duration_batch_v1(uuid,uuid,integer,integer)', 'select v.* from security.d74_duration_proofs_v1(p_provider,p_job,p_year) v',
     'select v.* from security.d74_duration_proofs_pick_v1(p_provider,p_job,p_year) v  /* PR J part 2: from candidates or D74 */')) v(sig, o, n)
  loop
    v_def := pg_get_functiondef(x.sig::regprocedure);
    if (length(v_def) - length(replace(v_def, x.o, ''))) / length(x.o) <> 1 then raise exception 'PR J part 2: the proof call of % is not found exactly once', x.sig; end if;
    execute replace(v_def, x.o, x.n);
  end loop;
end $edit$;

-- 5. the comparison for part 2, the tick and the report
create or replace function security.d74_proof_compare_rows_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- PR J part 2: D74's proof and the container's proof of one job for intakes, closing dates or durations, side by side (both read-only)
declare k jsonb := security.d74_job_rules_v1(p_provider, p_job, p_field, p_year); n int; d int;
begin
  if p_field not in ('intakes', 'deadline', 'duration') then raise exception 'INVALID_INPUT: field %', p_field using errcode = '22023'; end if;
  if coalesce((k->>'readings')::int, 0) = 0 or (k->>'covered')::int <> (k->>'readings')::int or (k->>'rules_shas')::int <> 1 then
    return jsonb_build_object('compared', false, 'why', 'not_covered', 'detail', k);
  end if;
  if p_field = 'intakes' then
    insert into pipeline.d74_proof_equivalence_rows (provider_id, job_id, field, reporting_year, evidence_id, row_number, reader_build, rules_sha, d74_reason, candidate_reason, d74_value, candidate_value, equal)
    select p_provider, p_job, 'intakes', p_year, coalesce(a.evidence_id, b.evidence_id), coalesce(a.row_number, b.row_number), k->>'reader_build', k->>'rules_sha', a.reason, b.reason,
           case when a.evidence_id is not null then jsonb_build_object('course_id', a.course_id, 'campus_id', a.campus_id, 'start_date', a.start_date, 'label', a.intake_label, 'quote', a.quote) end,
           case when b.evidence_id is not null then jsonb_build_object('course_id', b.course_id, 'campus_id', b.campus_id, 'start_date', b.start_date, 'label', b.intake_label, 'quote', b.quote) end,
           a.reason is not distinct from b.reason and a.course_id is not distinct from b.course_id and a.campus_id is not distinct from b.campus_id
             and a.start_date is not distinct from b.start_date and a.intake_label is not distinct from b.intake_label and a.quote is not distinct from b.quote
      from security.d74_intake_proofs_v1(p_provider, p_job, p_year) a
      full join security.d74_intake_proofs_from_candidates_v1(p_provider, p_job, p_year) b on b.evidence_id = a.evidence_id and b.row_number = a.row_number;
  elsif p_field = 'deadline' then
    insert into pipeline.d74_proof_equivalence_rows (provider_id, job_id, field, reporting_year, evidence_id, row_number, reader_build, rules_sha, d74_reason, candidate_reason, d74_value, candidate_value, equal)
    select p_provider, p_job, 'deadline', p_year, coalesce(a.evidence_id, b.evidence_id), coalesce(a.row_number, b.row_number), k->>'reader_build', k->>'rules_sha', a.reason, b.reason,
           case when a.evidence_id is not null then jsonb_build_object('course_id', a.course_id, 'intake_id', a.intake_id, 'deadline', a.deadline, 'quote', a.quote) end,
           case when b.evidence_id is not null then jsonb_build_object('course_id', b.course_id, 'intake_id', b.intake_id, 'deadline', b.deadline, 'quote', b.quote) end,
           a.reason is not distinct from b.reason and a.course_id is not distinct from b.course_id and a.intake_id is not distinct from b.intake_id
             and a.deadline is not distinct from b.deadline and a.quote is not distinct from b.quote
      from security.d74_deadline_proofs_v1(p_provider, p_job, p_year) a
      full join security.d74_deadline_proofs_from_candidates_v1(p_provider, p_job, p_year) b on b.evidence_id = a.evidence_id and b.row_number = a.row_number;
  else
    insert into pipeline.d74_proof_equivalence_rows (provider_id, job_id, field, reporting_year, evidence_id, row_number, reader_build, rules_sha, d74_reason, candidate_reason, d74_value, candidate_value, equal)
    select p_provider, p_job, 'duration', p_year, coalesce(a.evidence_id, b.evidence_id), coalesce(a.row_number, b.row_number), k->>'reader_build', k->>'rules_sha', a.reason, b.reason,
           case when a.evidence_id is not null then jsonb_build_object('course_id', a.course_id, 'value', a.duration_value, 'unit', a.duration_unit, 'quote', a.quote) end,
           case when b.evidence_id is not null then jsonb_build_object('course_id', b.course_id, 'value', b.duration_value, 'unit', b.duration_unit, 'quote', b.quote) end,
           a.reason is not distinct from b.reason and a.course_id is not distinct from b.course_id and a.duration_value is not distinct from b.duration_value
             and a.duration_unit is not distinct from b.duration_unit and a.quote is not distinct from b.quote
      from security.d74_duration_proofs_v1(p_provider, p_job, p_year) a
      full join security.d74_duration_proofs_from_candidates_v1(p_provider, p_job, p_year) b on b.evidence_id = a.evidence_id and b.row_number = a.row_number;
  end if;
  get diagnostics n = row_count;
  if n = 0 then
    insert into pipeline.d74_proof_equivalence_rows (provider_id, job_id, field, reporting_year, evidence_id, reader_build, rules_sha, equal)
    values (p_provider, p_job, p_field, p_year, null, k->>'reader_build', k->>'rules_sha', true);
  end if;
  select count(*) filter (where not q.equal) into d from pipeline.d74_proof_equivalence_rows q
   where q.job_id = p_job and q.field = p_field and q.rules_sha = k->>'rules_sha' and q.compared_at = now();  -- this call's rows (same transaction)
  return jsonb_build_object('compared', true, 'rows', n, 'differences', d, 'reader_build', k->>'reader_build', 'rules_sha', k->>'rules_sha');
end $function$;
revoke all on function security.d74_proof_compare_rows_v1(uuid, uuid, text, integer) from public, anon, authenticated;
comment on function security.d74_proof_compare_rows_v1(uuid, uuid, text, integer) is
  'CF-247 PR J part 2: runs D74''s intake, closing-date or duration proof and the container proof on one job (read-only) and records every row in pipeline.d74_proof_equivalence_rows.';

create or replace function security.d74_proof_compare_tick_v1()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- PR J (rollup target d74-proof-compare): compares jobs that carry container proofs and were not yet compared on their build and rules (all five fields)
declare y int := extract(year from (now() at time zone 'Australia/Melbourne'))::int + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int;
  cutoff timestamptz := clock_timestamp() + make_interval(secs => security.pipeline_num_v1('d74.compare_tick_seconds', 30));
  lim int := security.pipeline_num_v1('d74.compare_jobs_per_tick', 4)::int; w record; out jsonb := '[]'::jsonb;
  since timestamptz := now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::int);
begin
  if lim <= 0 or not pg_try_advisory_xact_lock(hashtext('d74-proof-compare')) then return jsonb_build_object('skipped', true); end if;
  for w in
    select z.* from (
      select c.provider_id, c.stored_by_job job_id, c.field, j.reader_build, c.rules_sha, max(c.created_at) at
        from pipeline.d74_proved_candidates c join pipeline.reader_jobs j on j.id = c.stored_by_job and j.state = 'done'
       where c.reporting_year = y and c.provider_id is not null and c.created_at >= since
         and not exists (select from pipeline.d74_proof_equivalence q where q.job_id = c.stored_by_job and q.field = c.field and q.rules_sha = c.rules_sha
                           and q.reader_build is not distinct from j.reader_build)
       group by 1, 2, 3, 4, 5
      union all
      select c.provider_id, c.stored_by_job, c.field, j.reader_build, c.rules_sha, max(c.created_at)
        from pipeline.d74_proved_rows c join pipeline.reader_jobs j on j.id = c.stored_by_job and j.state = 'done'
       where c.reporting_year = y and c.provider_id is not null and c.created_at >= since
         and not exists (select from pipeline.d74_proof_equivalence_rows q where q.job_id = c.stored_by_job and q.field = c.field and q.rules_sha = c.rules_sha
                           and q.reader_build is not distinct from j.reader_build)
       group by 1, 2, 3, 4, 5) z
     order by z.at desc limit lim
  loop
    exit when clock_timestamp() >= cutoff;
    out := out || jsonb_build_array(jsonb_build_object('provider_id', w.provider_id, 'job_id', w.job_id, 'field', w.field)
             || case when w.field in ('fees', 'english') then security.d74_proof_compare_v1(w.provider_id, w.job_id, w.field, y)
                     else security.d74_proof_compare_rows_v1(w.provider_id, w.job_id, w.field, y) end);
  end loop;
  return jsonb_build_object('compared', out);
end $function$;

create or replace function security.d74_proof_equivalence_report_v1()
returns jsonb language sql stable security definer set search_path to '' as $function$
  with q as (
    select x.id, x.provider_id, x.job_id, x.field, x.evidence_id, x.reader_build, x.rules_sha, x.d74_reason, x.candidate_reason, x.d74_value, x.candidate_value, x.equal, x.compared_at
      from pipeline.d74_proof_equivalence x
    union all
    select x.id, x.provider_id, x.job_id, x.field, x.evidence_id, x.reader_build, x.rules_sha, x.d74_reason, x.candidate_reason, x.d74_value, x.candidate_value, x.equal, x.compared_at
      from pipeline.d74_proof_equivalence_rows x)
  select jsonb_build_object(
    'setting', security.toolset_setting('pipeline', 'd74.proof_source') #>> '{}',
    'scope', security.toolset_setting('pipeline', 'd74.equivalence_scope') #>> '{}',
    'by_field', coalesce((select jsonb_agg(jsonb_build_object('field', z.field, 'reader_build', z.reader_build, 'jobs', z.jobs, 'rows', z.rows, 'differences', z.diff,
                  'universities', z.unis, 'rules_shas', z.shas) order by z.field)
       from (select q.field, q.reader_build, count(distinct q.job_id) jobs, count(*) rows, count(*) filter (where not q.equal) diff,
                    count(distinct q.provider_id) unis, count(distinct q.rules_sha) shas from q group by 1, 2) z), '[]'::jsonb),
    'differences', coalesce((select jsonb_agg(jsonb_build_object('job_id', d.job_id, 'provider_id', d.provider_id, 'field', d.field, 'evidence_id', d.evidence_id,
                  'd74', d.d74_reason, 'container', d.candidate_reason, 'd74_value', d.d74_value, 'container_value', d.candidate_value) order by d.compared_at desc)
       from (select * from q where not q.equal order by q.compared_at desc limit 200) d), '[]'::jsonb))  -- fixed: the report's own page size
$function$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('table', 'pipeline.d74_proved_rows', 'L4 admit', 'Admission', 'Container-proven D74 page checks (intakes, closing dates, durations)', 'active', '{}'::text[], 'PR J', 'J-2'),
  ('table', 'pipeline.d74_proof_equivalence_rows', 'L4 admit', 'Admission', 'D74 against container proof, part 2 fields', 'active', '{}'::text[], 'PR J', 'J-2'),
  ('function', 'security.d74_intake_proofs_from_candidates_v1', 'L4 admit', 'Admission', 'Intake proofs from container checks plus live checks', 'active', '{}'::text[], 'PR J', 'J-2'),
  ('function', 'security.d74_deadline_proofs_from_candidates_v1', 'L4 admit', 'Admission', 'Closing-date proofs from container checks plus live checks', 'active', '{}'::text[], 'PR J', 'J-2'),
  ('function', 'security.d74_duration_proofs_from_candidates_v1', 'L4 admit', 'Admission', 'Duration proofs from container checks plus live checks', 'active', '{}'::text[], 'PR J', 'J-2'),
  ('function', 'security.d74_proof_compare_rows_v1', 'L4 admit', 'Admission', 'Equivalence comparison, part 2 fields', 'active', '{}'::text[], 'PR J', 'J-2')
on conflict do nothing;

-- read-back
do $rb$
begin
  if position('d74_intake_proofs_pick_v1' in pg_get_functiondef('security.d74_intake_batch_v1(uuid,uuid,integer,integer)'::regprocedure)) = 0
     or position('d74_deadline_proofs_pick_v1' in pg_get_functiondef('security.d74_deadline_batch_v1(uuid,uuid,integer,integer)'::regprocedure)) = 0
     or position('d74_duration_proofs_pick_v1' in pg_get_functiondef('security.d74_duration_batch_v1(uuid,uuid,integer,integer)'::regprocedure)) = 0
     or position($q$'duration', jsonb_build_object($q$ in pg_get_functiondef('security.d74_proof_snapshot_v1(uuid,integer,jsonb)'::regprocedure)) = 0
     or (select value #>> '{}' from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'd74.equivalence_scope') is distinct from 'rules_sha'
     or (select value #>> '{}' from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'd74.proof_source') is distinct from 'db' then
    raise exception 'PR J part 2 read-back failed';
  end if;
end $rb$;
