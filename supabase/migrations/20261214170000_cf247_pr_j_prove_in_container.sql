-- CF-247 PR J "Prove in container, promote in DB", part J-1: fees and English.
-- Approval (RULE 0.1): APPROVED BY NAME, in writing, by the Platform Admin, 10 Dec 2026 15:33 AEDT (COORD-20261210-1535-APPROVED-J). Design note: admin
--   docs/platform/2026-12-10-devb-pr-j-prove-in-container.md (admin #1887). Scope J-1 (fees and English), release slot after S2-Build's G and identity as
--   D74 has it: stated defaults in DEVB-20261210-023/024, not overruled by S2 COORD.
-- Problem: D74 proves every fee and IELTS value inside Postgres on the shared rollup tick (d74-verified-fees-english: 4 runs and 35 deferrals in the hour
--   to 15:50 on 10 Dec 2026).
-- 1. security.d74_proof_snapshot_v1(provider, year, year_context): the rules the page-local D74 checks read (reader rules, the d74 page settings, the
--    approved calendar editions, the mapping year context, the global IELTS block rules), their sha-256 (rules_sha), and the provider's printed-CRICOS
--    register. Built from the database; nothing typed in code.
-- 2. public.svc_ondemand_submit_v1 (fields_v1): the job carries settings.proof (one snapshot per university, within d74.proof_snapshot_max_bytes) and
--    settings.proof_page_text (the page_text_v1 options D74's stored text is made with). The snapshot is left out of the item input hash (PR-A A12), so a
--    rule change never re-reads a page; a reused reading with an older rules_sha simply is not used (D74 judges that job).
-- 3. The reader container (fields_v1) answers a d74_proof block beside its unchanged fields (supabase/functions/coverage-sweep/d74-proof.ts).
-- 4. pipeline.d74_proved_candidates, filled on insert of a fields_v1 reading that carries a d74_proof block (security.d74_candidate_capture_tg_v1).
-- 5. security.d74_fee_proofs_from_candidates_v1 / security.d74_english_proofs_from_candidates_v1: the same columns and reasons as
--    security.d74_fee_proofs_v2 / security.d74_english_proofs_v2, in D74's own order: the page checks from the candidate, the live checks (binding,
--    identity, on_filled, the fee level band) here, set-based.
-- 6. security.d74_fee_proofs_pick_v1 / security.d74_english_proofs_pick_v1: the batch writers' proof source. Candidates only when d74.proof_source is
--    'container', the job's readings are all covered on the current rules_sha, and the equivalence report is clean for the job's reader build and
--    rules_sha; otherwise D74's own proof, as today. security.d74_fee_batch_v1 and security.d74_english_batch_v1 read their proofs through them (one
--    guarded edit each); their writes, receipts, dispositions, read-back and validation are unchanged.
-- 7. Equivalence: pipeline.d74_proof_equivalence, security.d74_proof_compare_v1 (D74 and candidates on the same job, read-only), rollup target
--    d74-proof-compare, security.d74_proof_equivalence_report_v1.
-- 8. Promoter: rollup target d74-promote (security.d74_promote_tick_v1): the fees and English batches of jobs whose proof source is candidates, with its
--    own settings; it does nothing while d74.proof_source is 'db'. Measures: security.d74_promote_measures_v1.
-- Replaces: security.d74_fee_batch_v1 (pg_get_functiondef md5 2184ce2de71daec603a3f3c3051cfdee), security.d74_english_batch_v1 (d3948bb4e775e3e10ecb8c5b7b6ac38c),
--   public.svc_ondemand_submit_v1 (36151a1f96963f17cf4c144424a5798e): exact edits, each found once.
-- Retires: nothing (D74's own proof functions stay the fallback and the comparison's reference).
-- Guards: md5 pre-checks and edit points found exactly once. G1: two rollup targets catalogued, no cron row. G2: every number a setting. G3: no consumer
--   object. Manual locks untouched (the writers apply them as today). No catalogue value. Nothing dropped or deleted. Spend: none.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

do $pre$
declare x record;
begin
  for x in select * from (values
    ('security.d74_fee_batch_v1(uuid,uuid,integer,integer)', '2184ce2de71daec603a3f3c3051cfdee'),
    ('security.d74_english_batch_v1(uuid,uuid,integer,integer)', 'd3948bb4e775e3e10ecb8c5b7b6ac38c'),
    ('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])', '36151a1f96963f17cf4c144424a5798e')) v(sig, m)
  loop
    if md5(pg_get_functiondef(x.sig::regprocedure)) <> x.m then raise exception 'PR J pre-check: % is not the expected live body', x.sig; end if;
  end loop;
end $pre$;

-- settings (G2)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by, updated_at)
values
  ('pipeline', 'd74.proof_source', 'D74: where fee and English proofs come from',
   'db: D74 proves in the database (as before). container: the reader container''s proof (pipeline.d74_proved_candidates) for a job whose readings are all covered on the current rules, once the equivalence report is clean for that reader build and rules; any other job still uses D74.',
   'text', '"db"'::jsonb, null, null, 'source', 3801, 'CF-247 PR J (Platform Admin approval by name 10 Dec 2026 15:33)', 'D74 admission', 'security.d74_proof_source_v1 (d74_fee_batch_v1, d74_english_batch_v1, d74_promote_tick_v1)', now()),
  ('pipeline', 'd74.proof_snapshot_max_bytes', 'D74: largest proof snapshot sent with a reader job',
   'A university whose proof snapshot is larger than this is sent without one; D74 judges its jobs as before.',
   'number', '200000'::jsonb, 1000, 2000000, 'bytes', 3802, 'CF-247 PR J', 'D74 admission', 'public.svc_ondemand_submit_v1 (fields_v1)', now()),
  ('pipeline', 'd74.equivalence_min_jobs', 'D74: jobs compared before the container proof may be used',
   'The container proof is used only after at least this many jobs of a field were compared with D74 on the same reader build and rules, with no difference.',
   'number', '20'::jsonb, 1, 1000, 'jobs', 3803, 'CF-247 PR J', 'D74 admission', 'security.d74_proof_equivalence_clean_v1', now()),
  ('pipeline', 'd74.compare_jobs_per_tick', 'D74: jobs compared each tick',
   'The comparison step compares at most this many (job, field) pairs a tick, D74 against the container proof, read-only. 0 stops it.',
   'number', '4'::jsonb, 0, 100, 'jobs', 3804, 'CF-247 PR J', 'D74 admission', 'security.d74_proof_compare_tick_v1 (d74-proof-compare)', now()),
  ('pipeline', 'd74.compare_tick_seconds', 'D74: comparison time each tick',
   'The comparison step starts no new job after this many seconds of a tick.',
   'number', '30'::jsonb, 5, 100, 'seconds', 3805, 'CF-247 PR J', 'D74 admission', 'security.d74_proof_compare_tick_v1', now()),
  ('pipeline', 'd74.promote_jobs_per_tick', 'D74: jobs promoted each tick from the container proof',
   'The promoter takes at most this many (job, field) pairs a tick whose proof source is the container. It does nothing while d74.proof_source is db.',
   'number', '40'::jsonb, 0, 1000, 'jobs', 3806, 'CF-247 PR J', 'D74 admission', 'security.d74_promote_tick_v1 (d74-promote)', now()),
  ('pipeline', 'd74.promote_rows_per_job', 'D74: rows promoted a job each call',
   'The promoter writes at most this many proven rows of one job in one call (the batch writers'' own limit, d74.field_rows_per_batch, still applies).',
   'number', '400'::jsonb, 1, 5000, 'rows', 3807, 'CF-247 PR J', 'D74 admission', 'security.d74_promote_tick_v1', now()),
  ('pipeline', 'd74.promote_tick_seconds', 'D74: promotion time each tick',
   'The promoter starts no new job after this many seconds of a tick.',
   'number', '60'::jsonb, 5, 100, 'seconds', 3808, 'CF-247 PR J', 'D74 admission', 'security.d74_promote_tick_v1', now())
on conflict (toolset_key, key) do nothing;

-- 1. the proof snapshot
create or replace function security.d74_proof_snapshot_v1(p_provider uuid, p_year integer, p_year_context jsonb default null)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
-- PR J: the rules the container's page checks read (d74-proof.ts), exactly as D74's SQL checks read them, with their sha-256; and the provider's printed
-- CRICOS register (D74's printed_code identity: any registration of an active course). The register is not part of rules_sha (identity is re-checked live).
declare r jsonb; regs jsonb; yc jsonb;
begin
  if p_provider is null or p_year is null then return null; end if;
  yc := case when jsonb_typeof(p_year_context) = 'array' then p_year_context else security.d74_active_mapping_v1(p_provider, 'fees') -> 'year_context' end;
  r := jsonb_build_object(
    'v', 1, 'year', p_year,
    'page_heading_chars', greatest(1, security.pipeline_num_v1('reader.page_heading_chars', 300)::int),
    'calendar_editions', coalesce((select jsonb_agg(distinct d.edition_year order by d.edition_year) from pipeline.calendar_qualify_decisions d
                                    where d.provider_id = p_provider and d.verdict = 'approved' and d.withdrawn_at is null and d.edition_year is not null), '[]'::jsonb),
    'year_context', case when jsonb_typeof(yc) = 'array' then yc else '[]'::jsonb end,
    'domestic_view_patterns', coalesce(security.reader_rule_v1(p_provider, 'all', 'domestic_view_patterns', null), '[]'::jsonb),
    'fees', jsonb_build_object(
      'allowed_periods', coalesce(security.reader_rule_v1(p_provider, 'fees', 'allowed_periods', null), '[]'::jsonb),
      'basis_rx', security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'basis_patterns', null), 'words'),
      'aud_rx', security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'aud_markers', null), 'alternation'),
      'foreign_rx', security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'foreign_currency_codes', null), 'literal_words'),
      'year_sources', coalesce(security.reader_rule_v1(p_provider, 'fees', 'year_sources', null), '[]'::jsonb),
      'year_disclaimer_patterns', coalesce(security.reader_rule_v1(p_provider, 'fees', 'year_disclaimer_patterns', null), '[]'::jsonb),
      'amount_forms', case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'amount_forms', null)) = 'array'
                           then security.reader_rule_v1(p_provider, 'fees', 'amount_forms', null) else '[]'::jsonb end,
      'period_patterns', case when jsonb_typeof(security.reader_rule_v1(p_provider, 'fees', 'period_patterns', null)) = 'array'
                              then security.reader_rule_v1(p_provider, 'fees', 'period_patterns', null) else '[]'::jsonb end),
    'english', jsonb_build_object(
      'year_sources', coalesce(security.reader_rule_v1(p_provider, 'english', 'year_sources', null), '[]'::jsonb),
      'tests_rx', security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'tests', null), 'literal_words'),
      'band_detail', security.reader_rule_v1(p_provider, 'english', 'band_detail', null) #>> '{}',
      'quote_len', security.reader_rule_v1(p_provider, 'english', 'quote_len', null),
      'overall_range', security.reader_rule_v1(p_provider, 'english', 'overall_range', null),
      'exclude_rx', security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'exclude_patterns', null), 'words'),
      'non_academic_rx', security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'non_academic_patterns', null), 'words'),
      'overall_rx', security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'overall_patterns', null), 'alternation'),
      'minimum_rx', security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'minimum_patterns', null), 'alternation'),
      'sources', coalesce(security.reader_rule_v1(p_provider, 'english', 'sources', null), '[]'::jsonb)),
    -- security.ielts_named_block_v1 reads the global rows (provider null)
    'ielts_block', jsonb_build_object(
      'groups', case when jsonb_typeof(security.reader_rule_v1(null, 'english', 'ielts_band_group_patterns', null)) = 'array'
                     then security.reader_rule_v1(null, 'english', 'ielts_band_group_patterns', null) else '[]'::jsonb end,
      'conn', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'band_list_connectors', null), 'alternation'),
      'skip_rx', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'ielts_label_skip_patterns', null), 'alternation'),
      'end_rx', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'ielts_block_end_names', null), 'words')));
  r := r || jsonb_build_object('rules_sha', encode(sha256(convert_to(r::text, 'UTF8')), 'hex'));
  select coalesce(jsonb_object_agg(z.code, z.ids), '{}'::jsonb) into regs from (
    select upper(btrim(cr.registration_code)) code, jsonb_agg(distinct c.id order by c.id) ids
      from catalogue.course_registrations cr join catalogue.courses c on c.id = cr.course_id and c.provider_id = p_provider and c.lifecycle_status = 'active'
     where lower(cr.scheme) = 'cricos' and nullif(btrim(cr.registration_code), '') is not null
     group by 1) z;
  return r || jsonb_build_object('registrations', regs);
end $function$;
revoke all on function security.d74_proof_snapshot_v1(uuid, integer, jsonb) from public, anon, authenticated;
comment on function security.d74_proof_snapshot_v1(uuid, integer, jsonb) is
  'CF-247 PR J (Platform Admin approval by name 10 Dec 2026 15:33): the rules the reader container''s D74 page checks read (as D74 reads them), their sha-256 (rules_sha), and the provider''s printed-CRICOS register. Sent with each fields_v1 job.';

-- the current rules_sha of a provider (the snapshot without its register)
create or replace function security.d74_rules_sha_v1(p_provider uuid, p_year integer)
returns text language sql stable security definer set search_path to '' as $function$
  select security.d74_proof_snapshot_v1(p_provider, p_year, null) ->> 'rules_sha'
$function$;
revoke all on function security.d74_rules_sha_v1(uuid, integer) from public, anon, authenticated;
comment on function security.d74_rules_sha_v1(uuid, integer) is 'CF-247 PR J: the provider''s current D74 rules sha-256 (security.d74_proof_snapshot_v1, without its year context override).';

-- 4. the holding table and its capture
create table if not exists pipeline.d74_proved_candidates (
  id bigint generated always as identity primary key,
  evidence_id uuid not null,
  route text not null,
  reader_version text not null,
  stored_by_job uuid not null,
  provider_id uuid,
  field text not null check (field in ('fees', 'english')),
  reporting_year integer not null,
  evidence_sha256 text,
  portable boolean not null,
  why text,
  value jsonb not null default '{}'::jsonb,
  quote text,
  quote_start integer,
  checks jsonb not null default '{}'::jsonb,
  year_source text,
  identity jsonb,
  reader_build text,
  rules_sha text,
  proof_version text,
  created_at timestamptz not null default now(),
  unique (evidence_id, route, reader_version, field)
);
comment on table pipeline.d74_proved_candidates is 'CF-247 PR J (Platform Admin approval by name 10 Dec 2026 15:33): page-local D74 check outcomes the reader container proved at read time for one fields_v1 reading (fees or English), with the rules sha-256 they were proved on. The promoter (security.d74_*_proofs_from_candidates_v1) adds the live checks; nothing here is admitted by itself.';
create index if not exists d74_proved_candidates_job_idx on pipeline.d74_proved_candidates (stored_by_job, field);
alter table pipeline.d74_proved_candidates enable row level security;
revoke all on pipeline.d74_proved_candidates from anon, authenticated;

create or replace function security.d74_candidate_capture_tg_v1()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
-- PR J: one row a field of the reading's d74_proof block; a reading stored again (conflict) changes nothing
declare p jsonb := new.output -> 'd74_proof'; x jsonb;
begin
  if new.route <> 'fields_v1' or new.status <> 'ok' or jsonb_typeof(p) <> 'object' or jsonb_typeof(p -> 'rows') <> 'array' then return new; end if;
  for x in select e from jsonb_array_elements(p -> 'rows') e where jsonb_typeof(e) = 'object' and e ->> 'field' in ('fees', 'english') loop
    insert into pipeline.d74_proved_candidates (evidence_id, route, reader_version, stored_by_job, provider_id, field, reporting_year, evidence_sha256, portable, why,
                                                value, quote, quote_start, checks, year_source, identity, reader_build, rules_sha, proof_version)
    values (new.evidence_id, new.route, new.reader_version, new.job_id,
            (select pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) from pipeline.evidence_artifacts e where e.id = new.evidence_id),
            x ->> 'field', case when coalesce(p ->> 'year', '') ~ '^[0-9]{4}$' then (p ->> 'year')::int else 0 end, new.evidence_sha256,
            coalesce((x ->> 'portable')::boolean, false), left(x ->> 'why', 300),  -- fixed: the stored reason's length
            case x ->> 'field' when 'fees' then jsonb_build_object('amount', x -> 'amount', 'period', x -> 'period')
                 else jsonb_build_object('source', x -> 'source', 'overall', x -> 'overall', 'minimum_band', x -> 'minimum_band', 'components', x -> 'components') end,
            x ->> 'quote', case when coalesce(x ->> 'quote_start', '') ~ '^-?[0-9]{1,9}$' then (x ->> 'quote_start')::int end,
            coalesce(x -> 'checks', '{}'::jsonb), x ->> 'year_source', p -> 'identity', new.reader_build, p ->> 'rules_sha', p ->> 'version')
    on conflict (evidence_id, route, reader_version, field) do nothing;
  end loop;
  return new;
end $function$;
revoke all on function security.d74_candidate_capture_tg_v1() from public, anon, authenticated;
comment on function security.d74_candidate_capture_tg_v1() is 'CF-247 PR J: copies a fields_v1 reading''s d74_proof rows into pipeline.d74_proved_candidates.';
create or replace trigger d74_candidate_capture after insert on pipeline.reader_job_results
  for each row when (new.route = 'fields_v1' and new.status = 'ok') execute function security.d74_candidate_capture_tg_v1();

-- the job's pages with their candidates, identity and binding (security.d74_course_pages_v1 without the stored text, which the container read)
create or replace function security.d74_candidate_pages_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
returns table(evidence_id uuid, content_hash text, source_url text, storage_path text, evidence_sha256 text, printed_exists boolean, course_id uuid, bound boolean,
              cand pipeline.d74_proved_candidates)
language sql
stable
security definer
set search_path to ''
as $function$
    select result.evidence_id, e.content_hash, e.source_url, e.storage_path, result.evidence_sha256,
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
    join pipeline.d74_proved_candidates cand on cand.evidence_id = result.evidence_id and cand.route = result.route and cand.reader_version = result.reader_version
      and cand.field = p_field and cand.reporting_year = p_year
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
revoke all on function security.d74_candidate_pages_v1(uuid, uuid, text, integer) from public, anon, authenticated;
comment on function security.d74_candidate_pages_v1(uuid, uuid, text, integer) is
  'CF-247 PR J: a job''s readings with their container proof, scoped, identified and bound exactly as security.d74_course_pages_v1 does (identity and binding are live checks).';

-- 5. the proofs from candidates (same columns and reasons as D74's, in D74's order)
create or replace function security.d74_fee_proofs_from_candidates_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, amount numeric, quote text, sha256 text, reason text, period text)
language sql
stable
security definer
set search_path to ''
as $function$
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'fees', 'on_filled', null) #>> '{}' on_filled
  ), fees as (
    select p.*, (p.cand).checks ck, (p.cand).quote quote,
      case when (p.cand).value->>'amount' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then ((p.cand).value->>'amount')::numeric end amount,
      coalesce((p.cand).value->>'period', '') fee_period_read
    from security.d74_candidate_pages_v1(p_provider, p_job, 'fees', p_year) p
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
      when (f.ck->>'period_allowed')::boolean is distinct from true then 'FEE_BASIS_UNPROVED'
      when (f.ck->>'basis_proved')::boolean is distinct from true then 'FEE_BASIS_UNPROVED'
      when coalesce(cfg.on_filled, 'hold') = 'hold' and exists (select from catalogue.course_fees row where row.course_id = f.course_id and row.status = 'active'
        and row.fee_year = p_year and row.audience = 'international') then 'FIELD_ALREADY_FILLED'
      when cfg.on_filled = 'supersede_if_differs' and exists (select from catalogue.course_fees row where row.course_id = f.course_id and row.status = 'active'
        and row.fee_year = p_year and row.audience = 'international' and (row.fee_type <> 'provider_current_tuition' or row.amount = f.amount)) then 'FIELD_ALREADY_FILLED'
      when band.reason <> 'OK' then band.reason
      when cfg.on_filled = 'supersede_if_differs' and exists (select from catalogue.course_fees row where row.course_id = f.course_id and row.status = 'active'
        and row.fee_year = p_year and row.audience = 'international' and row.fee_type = 'provider_current_tuition'
        and security.fee_basis_family_v1(row.basis) is distinct from security.fee_basis_family_v1(f.fee_period_read)) then 'FEE_BASIS_CONFLICT'
      when cfg.on_filled = 'supersede_if_differs' and exists (select from catalogue.course_fees row where row.course_id = f.course_id and row.status = 'active'
        and row.fee_year = p_year and row.audience = 'international') then 'ROW_SUPERSEDES'
      else 'ROW_VERIFIED'
    end,
    f.fee_period_read
  from fees f cross join cfg cross join lateral (select security.d74_fee_level_reason_v2(f.course_id, f.amount, f.fee_period_read) reason) band
  order by f.evidence_id
$function$;
revoke all on function security.d74_fee_proofs_from_candidates_v1(uuid, uuid, integer) from public, anon, authenticated;
comment on function security.d74_fee_proofs_from_candidates_v1(uuid, uuid, integer) is
  'CF-247 PR J: security.d74_fee_proofs_v2''s rows and reasons, in its order, from the container''s page checks (pipeline.d74_proved_candidates) and the live checks here.';

create or replace function security.d74_english_proofs_from_candidates_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, overall numeric, minimum_band numeric, quote text, sha256 text, reason text, components jsonb)
language sql
stable
security definer
set search_path to ''
as $function$
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'english', 'on_filled', null) #>> '{}' on_filled
  ), e as (
    select p.*, (p.cand).checks ck, (p.cand).quote quote,
      case when (p.cand).value->>'overall' ~ '^[0-9]+([.][0-9]+)?$' then ((p.cand).value->>'overall')::numeric end overall,
      case when (p.cand).value->>'minimum_band' ~ '^[0-9]+([.][0-9]+)?$' then ((p.cand).value->>'minimum_band')::numeric end minimum_band,
      case when jsonb_typeof((p.cand).value->'components') = 'object' then (p.cand).value->'components' end components
    from security.d74_candidate_pages_v1(p_provider, p_job, 'english', p_year) p
  )
  select e.evidence_id, 1::bigint, e.course_id, e.overall, e.minimum_band, e.quote, e.content_hash,
    case
      when e.storage_path is null or e.content_hash is null or e.evidence_sha256 is distinct from e.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when (e.ck->>'domestic_view')::boolean then 'DOMESTIC_VIEW_SELECTED'
      when e.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when (e.ck->>'international_view')::boolean is distinct from true then 'INTERNATIONAL_VIEW_UNPROVED'
      when (e.ck->>'year_not_required')::boolean is distinct from true
        and ((e.ck->>'reporting_year')::boolean is distinct from true or (not e.printed_exists and (e.cand).year_source = 'page_heading')) then 'REPORTING_YEAR_PAGE_UNPROVED'
      when (e.ck->>'source_allowed')::boolean is distinct from true then 'ENGLISH_SOURCE_NOT_ALLOWED'
      when (e.ck->>'block_incomplete')::boolean then 'IELTS_BLOCK_INCOMPLETE'
      when (e.ck->>'quote_len')::boolean is distinct from true then 'IELTS_QUOTE_OUTSIDE_NATIVE_RANGE'
      when not e.printed_exists or (e.ck->>'quote_on_page')::boolean is distinct from true then 'QUOTE_NOT_ON_PAGE'
      when (e.ck->>'excluded')::boolean then 'IELTS_PATHWAY_OR_NON_ACADEMIC'
      when (e.ck->>'band_range')::boolean is distinct from true then 'IELTS_BAND_OUT_OF_RANGE'
      when (e.ck->>'overall_proved')::boolean is distinct from true then 'IELTS_OVERALL_UNPROVED'
      when (e.ck->>'minimum_proved')::boolean is distinct from true then 'IELTS_COMPONENT_MINIMUM_UNPROVED'
      when (e.ck->>'bands_differ')::boolean then 'IELTS_BANDS_DIFFER'
      when security.d74_english_on_filled_v2(cfg.on_filled, e.course_id, e.overall, e.components) is not null
        then security.d74_english_on_filled_v2(cfg.on_filled, e.course_id, e.overall, e.components)
      else 'ROW_VERIFIED'
    end,
    e.components
  from e cross join cfg order by e.evidence_id
$function$;
revoke all on function security.d74_english_proofs_from_candidates_v1(uuid, uuid, integer) from public, anon, authenticated;
comment on function security.d74_english_proofs_from_candidates_v1(uuid, uuid, integer) is
  'CF-247 PR J: security.d74_english_proofs_v2''s rows and reasons, in its order, from the container''s page checks and the live checks here.';

-- 7. equivalence
create table if not exists pipeline.d74_proof_equivalence (
  id bigint generated always as identity primary key,
  provider_id uuid not null,
  job_id uuid not null,
  field text not null check (field in ('fees', 'english')),
  reporting_year integer not null,
  evidence_id uuid,
  reader_build text,
  rules_sha text,
  d74_reason text,
  candidate_reason text,
  d74_value jsonb,
  candidate_value jsonb,
  equal boolean not null,
  compared_at timestamptz not null default now()
);
comment on table pipeline.d74_proof_equivalence is 'CF-247 PR J: one row a (job, evidence, field) where D74''s proof and the container''s proof were run side by side (read-only); equal is true only when both reason and value agree. A job with no rows compared on its build and rules is recorded by one row with evidence_id null.';
create index if not exists d74_proof_equivalence_key_idx on pipeline.d74_proof_equivalence (field, reader_build, rules_sha, job_id);
alter table pipeline.d74_proof_equivalence enable row level security;
revoke all on pipeline.d74_proof_equivalence from anon, authenticated;

create or replace function security.d74_job_rules_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
returns jsonb language sql stable security definer set search_path to '' as $function$
  -- PR J: the job's reader build; every ok reading of this provider in it must carry a d74_proof block on one rules_sha for the reporting year, and every
  -- candidate row of the field must be portable (covered = readings)
  select jsonb_build_object('reader_build', (select j.reader_build from pipeline.reader_jobs j where j.id = p_job),
    'readings', count(*),
    'covered', case when count(*) filter (where c.id is not null and not c.portable) = 0 then count(*) filter (where r.output -> 'd74_proof' ->> 'year' = p_year::text) else 0 end,
    'rules_sha', min(r.output -> 'd74_proof' ->> 'rules_sha'), 'rules_shas', count(distinct r.output -> 'd74_proof' ->> 'rules_sha'))
    from pipeline.reader_job_item_results r
    join pipeline.evidence_artifacts e on e.id = r.evidence_id and pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = p_provider
    left join pipeline.d74_proved_candidates c on c.evidence_id = r.evidence_id and c.route = r.route and c.reader_version = r.reader_version
      and c.field = p_field and c.reporting_year = p_year
   where r.job_id = p_job and r.route = 'fields_v1' and r.status = 'ok'
$function$;
revoke all on function security.d74_job_rules_v1(uuid, uuid, text, integer) from public, anon, authenticated;
comment on function security.d74_job_rules_v1(uuid, uuid, text, integer) is 'CF-247 PR J: a job''s reader build and how many of its readings carry a portable container proof, and on which rules sha-256.';

create or replace function security.d74_proof_equivalence_clean_v1(p_field text, p_build text, p_rules_sha text)
returns boolean language sql stable security definer set search_path to '' as $function$
  select count(distinct q.job_id) >= security.pipeline_num_v1('d74.equivalence_min_jobs', 20)::int and bool_and(q.equal)
    from pipeline.d74_proof_equivalence q where q.field = p_field and q.reader_build = p_build and q.rules_sha = p_rules_sha
$function$;
revoke all on function security.d74_proof_equivalence_clean_v1(text, text, text) from public, anon, authenticated;
comment on function security.d74_proof_equivalence_clean_v1(text, text, text) is
  'CF-247 PR J: true when at least d74.equivalence_min_jobs jobs of the field were compared on this reader build and rules sha-256 and every compared row agreed.';

-- 6. the proof source of one job
create or replace function security.d74_proof_source_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
returns text language plpgsql stable security definer set search_path to '' as $function$
-- PR J: 'candidates' or the reason D74's own proof is used
declare k jsonb; cur text;
begin
  if coalesce(security.toolset_setting('pipeline', 'd74.proof_source') #>> '{}', 'db') <> 'container' then return 'setting_db'; end if;
  k := security.d74_job_rules_v1(p_provider, p_job, p_field, p_year);
  if coalesce((k->>'readings')::int, 0) = 0 then return 'no_readings'; end if;
  if (k->>'covered')::int <> (k->>'readings')::int or (k->>'rules_shas')::int <> 1 then return 'not_covered'; end if;
  cur := security.d74_rules_sha_v1(p_provider, p_year);
  if k->>'rules_sha' is distinct from cur then return 'rules_changed'; end if;
  if not coalesce(security.d74_proof_equivalence_clean_v1(p_field, k->>'reader_build', cur), false) then return 'equivalence_not_clean'; end if;
  return 'candidates';
end $function$;
revoke all on function security.d74_proof_source_v1(uuid, uuid, text, integer) from public, anon, authenticated;
comment on function security.d74_proof_source_v1(uuid, uuid, text, integer) is
  'CF-247 PR J: candidates when d74.proof_source is container, every reading of the provider in the job carries a portable container proof on the current rules sha-256, and the equivalence report is clean for that build and rules; otherwise the reason D74 proves the job itself.';

create or replace function security.d74_fee_proofs_pick_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, amount numeric, quote text, sha256 text, reason text, period text)
language plpgsql stable security definer set search_path to '' as $function$
begin
  if security.d74_proof_source_v1(p_provider, p_job, 'fees', p_year) = 'candidates' then
    return query select * from security.d74_fee_proofs_from_candidates_v1(p_provider, p_job, p_year);
  else
    return query select * from security.d74_fee_proofs_v2(p_provider, p_job, p_year);
  end if;
end $function$;
revoke all on function security.d74_fee_proofs_pick_v1(uuid, uuid, integer) from public, anon, authenticated;
comment on function security.d74_fee_proofs_pick_v1(uuid, uuid, integer) is 'CF-247 PR J: the fee batch''s proof rows: from candidates (security.d74_proof_source_v1) or D74''s own proof.';

create or replace function security.d74_english_proofs_pick_v1(p_provider uuid, p_job uuid, p_year integer)
returns table(evidence_id uuid, row_number bigint, course_id uuid, overall numeric, minimum_band numeric, quote text, sha256 text, reason text, components jsonb)
language plpgsql stable security definer set search_path to '' as $function$
begin
  if security.d74_proof_source_v1(p_provider, p_job, 'english', p_year) = 'candidates' then
    return query select * from security.d74_english_proofs_from_candidates_v1(p_provider, p_job, p_year);
  else
    return query select * from security.d74_english_proofs_v2(p_provider, p_job, p_year);
  end if;
end $function$;
revoke all on function security.d74_english_proofs_pick_v1(uuid, uuid, integer) from public, anon, authenticated;
comment on function security.d74_english_proofs_pick_v1(uuid, uuid, integer) is 'CF-247 PR J: the English batch''s proof rows: from candidates or D74''s own proof.';

-- the batch writers read their proofs through the pick (one edit each)
do $edit$
declare v_def text; v_old text; v_new text; x record;
begin
  for x in select * from (values
    ('security.d74_fee_batch_v1(uuid,uuid,integer,integer)',
     'select p.* from security.d74_fee_proofs_v2(p_provider,p_job,p_year) p  -- PR-A A5: with the printed period',
     'select p.* from security.d74_fee_proofs_pick_v1(p_provider,p_job,p_year) p  -- PR-A A5: with the printed period; PR J: from candidates or D74'),
    ('security.d74_english_batch_v1(uuid,uuid,integer,integer)',
     'select p.* from security.d74_english_proofs_v2(p_provider,p_job,p_year) p  -- s1843: with the bands',
     'select p.* from security.d74_english_proofs_pick_v1(p_provider,p_job,p_year) p  -- s1843: with the bands; PR J: from candidates or D74')) v(sig, o, n)
  loop
    v_def := pg_get_functiondef(x.sig::regprocedure);
    if (length(v_def) - length(replace(v_def, x.o, ''))) / length(x.o) <> 1 then raise exception 'PR J: the proof call of % is not found exactly once', x.sig; end if;
    execute replace(v_def, x.o, x.n);
  end loop;
end $edit$;

-- 2. the submit carries the snapshot (fields_v1), outside the item input hash
do $edit$
declare v_def text := pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure);
  v_a_old text := $a$  -- s1592 (D21): description_v1 carries each item's context: a course's title and code, or a provider's name forms$a$;
  v_a_new text := $a$  -- PR J (Platform Admin approval by name 10 Dec 2026 15:33): fields_v1 carries each university's D74 proof snapshot (within
  -- d74.proof_snapshot_max_bytes) and the page_text_v1 options D74's stored text is made with
  if p_route = 'fields_v1' then
    v_settings := v_settings || jsonb_build_object(
      'proof', (select coalesce(jsonb_object_agg(s.pid::text, s.snap), '{}'::jsonb) from (
                  select x.pid, security.d74_proof_snapshot_v1(x.pid, v_year, coalesce(v_settings->'mappings'->(x.pid::text), v_settings->'mapping')->'year_context') snap
                    from (select distinct pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) pid from pipeline.evidence_artifacts e where e.id = any (v_ids)) x
                   where x.pid is not null) s
                 where s.snap is not null and octet_length(s.snap::text) <= security.pipeline_num_v1('d74.proof_snapshot_max_bytes', 200000)),
      'proof_page_text', jsonb_build_object('max_chars', security.pipeline_num_v1('page_text.max_chars', 100000)::int));
  end if;
  -- s1592 (D21): description_v1 carries each item's context: a course's title and code, or a provider's name forms$a$;
  v_b_old text := $b$(v_settings - 'mappings' - 'ctx_by_evidence' - 'summary_by_evidence')$b$;
  v_b_new text := $b$(v_settings - 'mappings' - 'ctx_by_evidence' - 'summary_by_evidence' - 'proof' - 'proof_page_text')$b$;
begin
  if (length(v_def) - length(replace(v_def, v_a_old, ''))) / length(v_a_old) <> 1 or (length(v_def) - length(replace(v_def, v_b_old, ''))) / length(v_b_old) <> 1 then
    raise exception 'PR J: an edit point of public.svc_ondemand_submit_v1 is not found exactly once';
  end if;
  execute replace(replace(v_def, v_a_old, v_a_new), v_b_old, v_b_new);
end $edit$;

-- 7. the comparison
create or replace function security.d74_proof_compare_v1(p_provider uuid, p_job uuid, p_field text, p_year integer)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- PR J: D74's proof and the container's proof of one job, side by side (both read-only); every row recorded, equal only when reason and value agree
declare k jsonb := security.d74_job_rules_v1(p_provider, p_job, p_field, p_year); n int; d int;
begin
  if coalesce((k->>'readings')::int, 0) = 0 or (k->>'covered')::int <> (k->>'readings')::int or (k->>'rules_shas')::int <> 1 then
    return jsonb_build_object('compared', false, 'why', 'not_covered', 'detail', k);
  end if;
  if p_field = 'fees' then
    insert into pipeline.d74_proof_equivalence (provider_id, job_id, field, reporting_year, evidence_id, reader_build, rules_sha, d74_reason, candidate_reason, d74_value, candidate_value, equal)
    select p_provider, p_job, 'fees', p_year, coalesce(a.evidence_id, b.evidence_id), k->>'reader_build', k->>'rules_sha', a.reason, b.reason,
           case when a.evidence_id is not null then jsonb_build_object('course_id', a.course_id, 'amount', a.amount, 'quote', a.quote, 'period', a.period) end,
           case when b.evidence_id is not null then jsonb_build_object('course_id', b.course_id, 'amount', b.amount, 'quote', b.quote, 'period', b.period) end,
           a.reason is not distinct from b.reason and a.course_id is not distinct from b.course_id and a.amount is not distinct from b.amount
             and a.quote is not distinct from b.quote and a.period is not distinct from b.period
      from security.d74_fee_proofs_v2(p_provider, p_job, p_year) a
      full join security.d74_fee_proofs_from_candidates_v1(p_provider, p_job, p_year) b on b.evidence_id = a.evidence_id and b.row_number = a.row_number;
  else
    insert into pipeline.d74_proof_equivalence (provider_id, job_id, field, reporting_year, evidence_id, reader_build, rules_sha, d74_reason, candidate_reason, d74_value, candidate_value, equal)
    select p_provider, p_job, 'english', p_year, coalesce(a.evidence_id, b.evidence_id), k->>'reader_build', k->>'rules_sha', a.reason, b.reason,
           case when a.evidence_id is not null then jsonb_build_object('course_id', a.course_id, 'overall', a.overall, 'minimum_band', a.minimum_band, 'quote', a.quote, 'components', a.components) end,
           case when b.evidence_id is not null then jsonb_build_object('course_id', b.course_id, 'overall', b.overall, 'minimum_band', b.minimum_band, 'quote', b.quote, 'components', b.components) end,
           a.reason is not distinct from b.reason and a.course_id is not distinct from b.course_id and a.overall is not distinct from b.overall
             and a.minimum_band is not distinct from b.minimum_band and a.quote is not distinct from b.quote
             and (select coalesce(jsonb_object_agg(x.k, x.v::numeric), '{}'::jsonb) from jsonb_each_text(coalesce(a.components, '{}'::jsonb)) x(k, v))
                 is not distinct from (select coalesce(jsonb_object_agg(x.k, x.v::numeric), '{}'::jsonb) from jsonb_each_text(coalesce(b.components, '{}'::jsonb)) x(k, v))
      from security.d74_english_proofs_v2(p_provider, p_job, p_year) a
      full join security.d74_english_proofs_from_candidates_v1(p_provider, p_job, p_year) b on b.evidence_id = a.evidence_id and b.row_number = a.row_number;
  end if;
  get diagnostics n = row_count;
  if n = 0 then  -- nothing to judge on either side: the job is compared and agrees
    insert into pipeline.d74_proof_equivalence (provider_id, job_id, field, reporting_year, evidence_id, reader_build, rules_sha, equal)
    values (p_provider, p_job, p_field, p_year, null, k->>'reader_build', k->>'rules_sha', true);
  end if;
  select count(*) filter (where not q.equal) into d from pipeline.d74_proof_equivalence q
   where q.job_id = p_job and q.field = p_field and q.rules_sha = k->>'rules_sha' and q.compared_at = now();  -- this call's rows (same transaction)
  return jsonb_build_object('compared', true, 'rows', n, 'differences', d, 'reader_build', k->>'reader_build', 'rules_sha', k->>'rules_sha');
end $function$;
revoke all on function security.d74_proof_compare_v1(uuid, uuid, text, integer) from public, anon, authenticated;
comment on function security.d74_proof_compare_v1(uuid, uuid, text, integer) is
  'CF-247 PR J: runs D74''s proof and the container proof on one job (read-only) and records every row in pipeline.d74_proof_equivalence.';

create or replace function security.d74_proof_compare_tick_v1()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- PR J (rollup target d74-proof-compare): compares jobs that carry container proofs and were not yet compared on their build and rules
declare y int := extract(year from (now() at time zone 'Australia/Melbourne'))::int + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int;
  cutoff timestamptz := clock_timestamp() + make_interval(secs => security.pipeline_num_v1('d74.compare_tick_seconds', 30));
  lim int := security.pipeline_num_v1('d74.compare_jobs_per_tick', 4)::int; w record; out jsonb := '[]'::jsonb;
begin
  if lim <= 0 or not pg_try_advisory_xact_lock(hashtext('d74-proof-compare')) then return jsonb_build_object('skipped', true); end if;
  for w in
    select distinct c.provider_id, c.stored_by_job job_id, c.field, j.reader_build, c.rules_sha, max(c.created_at) over (partition by c.provider_id, c.stored_by_job, c.field) at
      from pipeline.d74_proved_candidates c join pipeline.reader_jobs j on j.id = c.stored_by_job and j.state = 'done'
     where c.reporting_year = y and c.provider_id is not null and c.created_at >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::int)
       and not exists (select from pipeline.d74_proof_equivalence q where q.job_id = c.stored_by_job and q.field = c.field and q.rules_sha = c.rules_sha
                         and q.reader_build is not distinct from j.reader_build)
     order by 6 desc limit lim
  loop
    exit when clock_timestamp() >= cutoff;
    out := out || jsonb_build_array(jsonb_build_object('provider_id', w.provider_id, 'job_id', w.job_id, 'field', w.field)
             || security.d74_proof_compare_v1(w.provider_id, w.job_id, w.field, y));
  end loop;
  return jsonb_build_object('compared', out);
end $function$;
revoke all on function security.d74_proof_compare_tick_v1() from public, anon, authenticated;
comment on function security.d74_proof_compare_tick_v1() is 'CF-247 PR J: rollup target d74-proof-compare; compares at most d74.compare_jobs_per_tick jobs a tick (read-only proofs, one row each in pipeline.d74_proof_equivalence).';

create or replace function security.d74_proof_equivalence_report_v1()
returns jsonb language sql stable security definer set search_path to '' as $function$
  select jsonb_build_object(
    'setting', security.toolset_setting('pipeline', 'd74.proof_source') #>> '{}',
    'by_build', coalesce((select jsonb_agg(jsonb_build_object('field', z.field, 'reader_build', z.reader_build, 'rules_sha', z.rules_sha, 'jobs', z.jobs, 'rows', z.rows,
                  'differences', z.diff, 'clean', security.d74_proof_equivalence_clean_v1(z.field, z.reader_build, z.rules_sha)) order by z.field, z.last desc)
       from (select q.field, q.reader_build, q.rules_sha, count(distinct q.job_id) jobs, count(*) rows, count(*) filter (where not q.equal) diff, max(q.compared_at) last
               from pipeline.d74_proof_equivalence q group by 1, 2, 3) z), '[]'::jsonb),
    'differences', coalesce((select jsonb_agg(jsonb_build_object('job_id', q.job_id, 'provider_id', q.provider_id, 'field', q.field, 'evidence_id', q.evidence_id,
                  'd74', q.d74_reason, 'container', q.candidate_reason, 'd74_value', q.d74_value, 'container_value', q.candidate_value) order by q.id desc)
       from (select * from pipeline.d74_proof_equivalence where not equal order by id desc limit 200) q), '[]'::jsonb))  -- fixed: the report's own page size
$function$;
revoke all on function security.d74_proof_equivalence_report_v1() from public, anon, authenticated;
comment on function security.d74_proof_equivalence_report_v1() is 'CF-247 PR J: the equivalence report by field, reader build and rules sha-256 (jobs, rows, differences, clean), and the latest differences.';

-- 8. the promoter
create table if not exists pipeline.d74_promote_runs (
  id bigint generated always as identity primary key,
  started_at timestamptz not null default now(),
  ms integer,
  jobs integer not null default 0,
  rows_judged integer not null default 0,
  rows_admitted integer not null default 0,
  detail jsonb
);
comment on table pipeline.d74_promote_runs is 'CF-247 PR J: one row a promoter tick (security.d74_promote_tick_v1): time, jobs, rows judged and admitted; the measures read it.';
alter table pipeline.d74_promote_runs enable row level security;
revoke all on pipeline.d74_promote_runs from anon, authenticated;

create or replace function security.d74_promote_tick_v1()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- PR J (rollup target d74-promote): the fee and English batches of jobs whose proof source is candidates, as many as the settings allow. The batches are
-- D74's own (security.d74_fee_batch_v1 / d74_english_batch_v1): same writers, receipts, dispositions and read-back; the judgement is recorded as D74 does.
declare y int := extract(year from (now() at time zone 'Australia/Melbourne'))::int + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int;
  t0 timestamptz := clock_timestamp();
  cutoff timestamptz := clock_timestamp() + make_interval(secs => security.pipeline_num_v1('d74.promote_tick_seconds', 60));
  lim int := security.pipeline_num_v1('d74.promote_jobs_per_tick', 40)::int;
  rows_per int := security.pipeline_num_v1('d74.promote_rows_per_job', 400)::int;
  qualified_hash text; build text; w record; res jsonb; out jsonb := '[]'::jsonb; n int := 0; judged int := 0; admitted int := 0;
begin
  if coalesce(security.toolset_setting('pipeline', 'd74.proof_source') #>> '{}', 'db') <> 'container' or lim <= 0 then return jsonb_build_object('status', 'off'); end if;
  if not pg_try_advisory_xact_lock(hashtext('d74-promote')) then return jsonb_build_object('busy', true); end if;
  select q.validator_md5 into qualified_hash from pipeline.pilot_write_validator_qualifications q where q.verdict = 'pass' order by q.id desc limit 1;
  if qualified_hash is distinct from security.pilot_write_validator_md5_v1() then return jsonb_build_object('status', 'held', 'reason', 'VALIDATOR_QUALIFICATION_REQUIRED'); end if;
  build := security.d74_build_key_v1();
  for w in
    select x.* from (
      select distinct c.provider_id, c.stored_by_job job_id, c.field
        from pipeline.d74_proved_candidates c join pipeline.reader_jobs j on j.id = c.stored_by_job and j.state = 'done'
       where c.reporting_year = y and c.provider_id is not null and c.created_at >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::int)) x
     where not exists (select from pipeline.d74_field_batches b where b.provider_id = x.provider_id and b.field = x.field and b.reporting_year = y and b.state = 'awaiting_readback')
       and not security.d74_job_settled_v1(x.provider_id, x.job_id, x.field, y, security.d74_job_inputs_key_v1(x.provider_id, x.field, y, build))
     limit lim * 4  -- fixed: look further than the limit, as some jobs fall back to D74 below
  loop
    exit when clock_timestamp() >= cutoff or n >= lim;
    continue when security.d74_proof_source_v1(w.provider_id, w.job_id, w.field, y) <> 'candidates';
    res := case w.field when 'fees' then security.d74_fee_batch_v1(w.provider_id, w.job_id, y, rows_per) else security.d74_english_batch_v1(w.provider_id, w.job_id, y, rows_per) end;
    if res->>'reason' in ('NO_STRUCTURED_FEE_ROWS', 'NO_STRUCTURED_IELTS_ROWS') then
      insert into pipeline.d74_field_job_completion(provider_id, job_id, field, reporting_year) values (w.provider_id, w.job_id, w.field, y) on conflict do nothing;
    end if;
    perform security.d74_job_judged_v1(w.provider_id, w.job_id, w.field, y, res, security.d74_job_inputs_key_v1(w.provider_id, w.field, y, build));
    n := n + 1;
    judged := judged + coalesce((select count(*) from pipeline.d74_row_dispositions d where d.batch_id::text = coalesce(res->>'batch_id', res->>'id')), 0)::int;
    admitted := admitted + coalesce((select count(*) from pipeline.d74_row_dispositions d where d.batch_id::text = coalesce(res->>'batch_id', res->>'id') and d.reason = 'ADMITTED'), 0)::int;
    out := out || jsonb_build_array(res || jsonb_build_object('provider_id', w.provider_id, 'job_id', w.job_id, 'field', w.field));
  end loop;
  insert into pipeline.d74_promote_runs (started_at, ms, jobs, rows_judged, rows_admitted, detail)
  values (t0, (extract(epoch from clock_timestamp() - t0) * 1000)::int, n, judged, admitted, jsonb_build_object('admissions', out));
  return jsonb_build_object('jobs', n, 'rows_judged', judged, 'rows_admitted', admitted);
end $function$;
revoke all on function security.d74_promote_tick_v1() from public, anon, authenticated;
comment on function security.d74_promote_tick_v1() is
  'CF-247 PR J: rollup target d74-promote; promotes the fee and English rows of jobs whose proof source is candidates through D74''s own batch writers (off while d74.proof_source is db).';

create or replace function security.d74_promote_measures_v1()
returns jsonb language sql stable security definer set search_path to '' as $function$
  with y as (select extract(year from (now() at time zone 'Australia/Melbourne'))::int + security.pipeline_num_v1('d74.intake_reporting_year_ahead', 1)::int y),
  backlog as (
    select count(*) n from (
      select distinct (m->>'provider_id')::uuid pid, j.id jid, f.fld
        from pipeline.reader_jobs j join pipeline.reader_job_manifests mf on mf.job_id = j.id and mf.fee_year = (select y from y)
        cross join lateral jsonb_array_elements(case when jsonb_typeof(mf.mappings) = 'array' then mf.mappings else '[]'::jsonb end) m
        cross join (values ('fees'), ('english')) f(fld)
       where j.route = 'fields_v1' and j.state = 'done' and pg_input_is_valid(m->>'provider_id', 'uuid')
         and coalesce(j.finished_at, j.created_at) >= now() - make_interval(days => security.pipeline_num_v1('d74.intake_lookback_days', 7)::int)) x
     where not exists (select from pipeline.d74_job_judgements g where (g.provider_id, g.job_id, g.field, g.reporting_year) = (x.pid, x.jid, x.fld, (select y from y))))
  select jsonb_build_object(
    'candidates_last_hour', (select count(*) from pipeline.d74_proved_candidates c where c.created_at >= now() - interval '1 hour'),  -- fixed: the measure's own window
    'promoter_last_hour', (select jsonb_build_object('runs', count(*), 'jobs', coalesce(sum(r.jobs), 0), 'rows', coalesce(sum(r.rows_judged), 0), 'admitted', coalesce(sum(r.rows_admitted), 0),
                            'ms_per_1000_rows', case when sum(r.rows_judged) > 0 then round(1000.0 * sum(r.ms) / sum(r.rows_judged)) end)
                             from pipeline.d74_promote_runs r where r.started_at >= now() - interval '1 hour'),  -- fixed: the measure's own window
    'judged_last_hour', (select coalesce(jsonb_object_agg(z.field, z.n), '{}'::jsonb) from (select g.field, count(*) n from pipeline.d74_job_judgements g
                           where g.field in ('fees', 'english') and g.last_judged_at >= now() - interval '1 hour' group by 1) z),  -- fixed: the measure's own window
    'backlog_unjudged', (select n from backlog),
    'drain_hours', (select case when count(*) > 0 then round((select n from backlog)::numeric / count(*), 1) end from pipeline.d74_job_judgements g
                     where g.field in ('fees', 'english') and g.last_judged_at >= now() - interval '1 hour'))  -- fixed: the measure's own window
$function$;
revoke all on function security.d74_promote_measures_v1() from public, anon, authenticated;
comment on function security.d74_promote_measures_v1() is
  'CF-247 PR J: candidates an hour, promoter runs, jobs, rows and time per 1,000 rows in the last hour, fee and English judgements in the last hour, unjudged (job, field) pairs in the look-back and the drain estimate at that rate.';

-- rollup targets (G1), catalogue and register
insert into pipeline.rollup_targets(target_code,legacy_job,call_sql,call_md5,schedule,rollup_group,priority,enabled,mode,expected_ms,max_age,note)
values
  ('d74-proof-compare',null,'select security.d74_proof_compare_tick_v1()',md5('select security.d74_proof_compare_tick_v1()'),
   '3-59/4 * * * *','A',8,true,'live',20000,interval '30 minutes','PR J: D74 proof against the container proof, side by side (read-only), until the equivalence report is clean.'),
  ('d74-promote',null,'select security.d74_promote_tick_v1()',md5('select security.d74_promote_tick_v1()'),
   '*/2 * * * *','A',6,true,'live',30000,interval '30 minutes','PR J: promotes container-proven fee and English rows through D74''s batch writers; off while d74.proof_source is db.')
on conflict do nothing;
insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)
values
  ('d74-proof-compare','Platform upkeep',31,'D74 proof comparison (container against database)',
   'Runs D74''s fee and English proof and the reader container''s proof on the same reader jobs, read-only, and records every difference; the container proof is used only when none is left.',6,true,null),
  ('d74-promote','Platform upkeep',32,'D74 promoter (container-proven fees and English)',
   'Promotes fee and IELTS rows the reader container proved, through D74''s own writers with the live checks, receipts and read-back; does nothing while the proof source setting is the database.',6,true,null)
on conflict do nothing;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('table', 'pipeline.d74_proved_candidates', 'L4 admit', 'Admission', 'Container-proven D74 page checks (fees, English)', 'active', '{}'::text[], 'PR J', 'J-1'),
  ('table', 'pipeline.d74_proof_equivalence', 'L4 admit', 'Admission', 'D74 against container proof, row by row', 'active', '{}'::text[], 'PR J', 'J-1'),
  ('table', 'pipeline.d74_promote_runs', 'L4 admit', 'Admission', 'Promoter ticks and their measures', 'active', '{}'::text[], 'PR J', 'J-1'),
  ('function', 'security.d74_proof_snapshot_v1', 'L4 admit', 'Admission', 'Proof snapshot sent with fields_v1 jobs', 'active', '{}'::text[], 'PR J', 'J-1'),
  ('function', 'security.d74_fee_proofs_from_candidates_v1', 'L4 admit', 'Admission', 'Fee proofs from container checks plus live checks', 'active', '{}'::text[], 'PR J', 'J-1'),
  ('function', 'security.d74_english_proofs_from_candidates_v1', 'L4 admit', 'Admission', 'English proofs from container checks plus live checks', 'active', '{}'::text[], 'PR J', 'J-1'),
  ('function', 'security.d74_proof_source_v1', 'L4 admit', 'Admission', 'Proof source of one job (candidates or D74)', 'active', '{}'::text[], 'PR J', 'J-1'),
  ('function', 'security.d74_proof_compare_tick_v1', 'L4 admit', 'Admission', 'Equivalence comparison step (rollup target)', 'active', '{}'::text[], 'PR J', 'J-1'),
  ('function', 'security.d74_promote_tick_v1', 'L4 admit', 'Admission', 'Promoter step (rollup target)', 'active', '{}'::text[], 'PR J', 'J-1'),
  ('job', 'd74-proof-compare', 'L4 admit', 'Admission', 'Rollup target: proof comparison, every 4 minutes', 'active', '{}'::text[], 'PR J', 'J-1'),
  ('job', 'd74-promote', 'L4 admit', 'Admission', 'Rollup target: promoter, every 2 minutes (off while the proof source is the database)', 'active', '{}'::text[], 'PR J', 'J-1')
on conflict do nothing;

-- read-back
do $rb$
begin
  if position('d74_fee_proofs_pick_v1' in pg_get_functiondef('security.d74_fee_batch_v1(uuid,uuid,integer,integer)'::regprocedure)) = 0
     or position('d74_english_proofs_pick_v1' in pg_get_functiondef('security.d74_english_batch_v1(uuid,uuid,integer,integer)'::regprocedure)) = 0
     or position('d74_proof_snapshot_v1' in pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure)) = 0
     or position($q$- 'proof' - 'proof_page_text'$q$ in pg_get_functiondef('public.svc_ondemand_submit_v1(uuid,text,uuid[],text,jsonb,integer,text,text,uuid[])'::regprocedure)) = 0
     or not exists (select from pg_trigger where tgname = 'd74_candidate_capture' and tgrelid = 'pipeline.reader_job_results'::regclass)
     or (select value #>> '{}' from pipeline.platform_toolset_settings where toolset_key = 'pipeline' and key = 'd74.proof_source') is distinct from 'db' then
    raise exception 'PR J read-back failed';
  end if;
end $rb$;
