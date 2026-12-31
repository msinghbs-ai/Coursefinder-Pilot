-- CF-247 s2310 English-OtherTestsInContainer (approved by COORD-S1, release 488 §5 (c); the label-first key inside it, release 492 §3): the database half.
-- The container reads the PTE, TOEFL iBT and OET blocks of a page beside its IELTS block (supabase/functions/coverage-sweep/d74-proof.ts). This file gives it the rules and
-- lets the database take its rows, page by page, exactly as it does for IELTS:
--   * New reader rule key english.score_around_name_patterns (a pattern list, empty): a score whose words stand on both sides of the test's name
--     ("Overall Academic IELTS band score of ..."). Read for IELTS only, by the database reading and the container alike. No row: nothing changes.
--   * security.d74_english_tests_snapshot_v1: the block rules of the tests besides IELTS that english.tests names, handed over in the proof snapshot; an empty object where a
--     university names none, so its snapshot, its fingerprints and its stored readings stay as they are.
--   * Their own fingerprint, english_tests. No other field's fingerprint changes and none is judged again. Where a university names another test, a reading made before this file
--     has no such part, so it is read once more ($0) when it is next needed.
--   * security.d74_english_test_proofs_from_container_v1: the container's rows, read from the signed reading itself, under the database's own binding, copy hash, range and
--     already-filled checks. No second copy of the rows is stored.
--   * security.d74_english_test_proof_compare_v1: both readings of one job side by side, kept in pipeline.d74_proof_equivalence_tests. The container's rows count only when that
--     comparison is clean for the reader build (security.d74_proof_equivalence_clean_v1, the same rule as the other fields). Until then the database reads, as today.
-- Definitions changed in place, by exact statement; the migration stops if one is not the definition s2336 leaves (four of them), or the live one read on 31 Dec 2026 at 05:42, head 20261217230850 (the others).
-- Stands on s2336 (English score forms).
-- G3 untouched. No setting, job, cron or rule value. Nothing dropped or deleted. No temporary objects. Spend: none.
-- Replaces: twelve functions in place, named in the pre-flight below
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2310-english-other-tests-contract.spec.mjs; rolled-back database test supabase/tests/s2310_english_other_tests.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the table and the function definitions

do $pre$
declare f record;
begin
  for f in select * from (values
      ('security.ielts_block_rules_v2(uuid)', '908bfa52b355a08bb2436242990ec61f'),
      ('security.ielts_named_block_v2(text,jsonb)', 'cb411f3239d2740813d7524f94e634ba'),
      ('security.d74_proof_snapshot_v1(uuid,integer,jsonb)', 'abf432cb443318e30d10e3395f480057'),
      ('security.d74_proof_snapshot_v2(uuid,integer,jsonb,jsonb)', '410dc0acd5934491811a95f3af2d18b5'),
      ('security.d74_field_shas_v1(jsonb)', '661c716f70fbe06b4a291c014fb7c319'),
      ('security.d74_current_shas_v1(uuid,integer)', '460cc978b99e9b0d9c350d65a6731e5e'),
      ('security.d74_container_pages_v1(uuid,uuid,text,integer)', '2fbf27577c217bc4f7cce8373e4a54fb'),
      ('security.d74_proof_equivalence_clean_v1(text,text,text)', '43055b30155bec190501d56cc89e94d4'),
      ('security.d74_proof_kind_pages_v1(uuid,uuid,text,integer)', 'd31a419a1324498b106bff457b46ab25'),
      ('security.d74_english_test_proofs_ck_v1(uuid,uuid,integer)', 'aa7ad6acc82b2ffd657721dc7a03208d'),
      ('security.proof_compare_confirmed_tick_v1()', 'c5123756bcc665b9274af7a34bfbd1f7'),
      ('security.reader_output_part_module_v1(text,text)', '50b9d8c42a4261ad56b9ea37e8d421a6')) v(sig, want) loop
    if (select md5(prosrc) from pg_proc where oid = f.sig::regprocedure) is distinct from f.want then raise exception 's2310 pre-flight: % is not the definition this change edits', f.sig; end if;
  end loop;
end $pre$;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref)
values ('english', 'score_around_name_patterns', 'Score whose words stand on both sides of the test''s name',
  'Regular expressions (case ignored) for a score ({n}) printed after the test''s name whose own words begin before it ("Overall Academic IELTS band score of 6.5"). Read for IELTS only, when the words after the name state no overall. The pattern must begin before the name and end after it, on one line. Use (?: ) groups only. No row: such a score is not read.',
  'pattern_list', null, 0, 'patterns', 'security.ielts_named_block_v2, d74-proof.ts', true, 623, 'CF-247 s2310 English-OtherTestsInContainer (COORD-S1 release 492 §3)')
on conflict (field, rule_key) do nothing;

create table if not exists pipeline.d74_proof_equivalence_tests (
  id bigint generated always as identity primary key,
  provider_id uuid not null,
  job_id uuid not null,
  field text not null,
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
comment on table pipeline.d74_proof_equivalence_tests is 'CF-247 s2310: the database''s and the container''s proof of the English tests besides IELTS, side by side, one row a page and test; read by security.d74_proof_equivalence_clean_v1. A table beside d74_proof_equivalence_rows because widening its field check needs "alter table ... drop constraint", which the deploy refuses.';
create index if not exists d74_proof_equivalence_tests_key_idx on pipeline.d74_proof_equivalence_tests (field, reader_build, rules_sha, job_id);
alter table pipeline.d74_proof_equivalence_tests enable row level security;
revoke all on pipeline.d74_proof_equivalence_tests from public, anon, authenticated, service_role;

create or replace function security.d74_english_tests_snapshot_v1(p_provider uuid, p_mapping jsonb default null)
 returns jsonb language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2310: {} or {english_tests: the rules security.english_test_named_block_v2 and security.d74_english_test_proofs_v1 read}, with the tests in their row order; p_mapping: a
  -- mapping in place of the active one (security.reader_rule_in_mapping_v1; null: the active one)
  with t(code, o, overall_key, band_key) as (values ('PTE', 1, 'pte_range', 'pte_range'), ('TOEFL_IBT', 2, 'toefl_ibt_range', 'toefl_ibt_band_range'), ('OET', 3, null, 'oet_range')),  -- fixed: the tests the reader knows
  named as (select distinct case upper(x) when 'TOEFL' then 'TOEFL_IBT' else upper(x) end code
              from jsonb_array_elements_text(case when jsonb_typeof(security.reader_rule_in_mapping_v1(p_provider, p_mapping, 'english', 'tests', null)) = 'array'
                                                  then security.reader_rule_in_mapping_v1(p_provider, p_mapping, 'english', 'tests', null) else '[]'::jsonb end) x),
  u as (select t.* from t join named on named.code = t.code)
  select case when not exists (select from u) then '{}'::jsonb else jsonb_build_object('english_tests', jsonb_build_object(
    'codes', (select jsonb_agg(u.code order by u.o) from u),
    'labels', (select jsonb_object_agg(u.code, security.reader_rule_regex_v1(security.reader_rule_in_mapping_v1(p_provider, p_mapping, 'english', 'block_label_patterns_' || lower(u.code), null), 'alternation')) from u),
    'ranges', (select jsonb_object_agg(u.code, jsonb_build_object('overall', case when u.overall_key is not null then security.reader_rule_in_mapping_v1(p_provider, p_mapping, 'english', u.overall_key, null) end,
                                                                  'band', security.reader_rule_in_mapping_v1(p_provider, p_mapping, 'english', u.band_key, null))) from u),
    'no_overall', (select coalesce(jsonb_agg(u.code) filter (where u.overall_key is null), '[]'::jsonb) from u),
    'end_rx', security.reader_rule_regex_v1(security.reader_rule_in_mapping_v1(p_provider, p_mapping, 'english', 'test_block_end_names', null), 'words'),
    'skip_rx', security.reader_rule_regex_v1(security.reader_rule_in_mapping_v1(p_provider, p_mapping, 'english', 'test_label_skip_patterns', null), 'alternation'),
    'lead', security.reader_rule_regex_v1(security.reader_rule_in_mapping_v1(p_provider, p_mapping, 'english', 'score_lead_patterns', null), 'alternation'),
    'owner_rx', security.reader_rule_regex_v1(security.reader_rule_in_mapping_v1(p_provider, p_mapping, 'english', 'score_lead_owner_patterns', null), 'alternation'),
    'conn', security.reader_rule_regex_v1(security.reader_rule_in_mapping_v1(p_provider, p_mapping, 'english', 'band_list_connectors', null), 'alternation'),
    'every', case when jsonb_typeof(security.reader_rule_in_mapping_v1(p_provider, p_mapping, 'english', 'every_band_patterns', null)) = 'array'
                  then security.reader_rule_in_mapping_v1(p_provider, p_mapping, 'english', 'every_band_patterns', null) else '[]'::jsonb end,
    'groups', case when jsonb_typeof(security.reader_rule_in_mapping_v1(p_provider, p_mapping, 'english', 'test_band_group_patterns', null)) = 'array'
                   then security.reader_rule_in_mapping_v1(p_provider, p_mapping, 'english', 'test_band_group_patterns', null) else '[]'::jsonb end)
    -- english.band_alias_words (s2336) and english.stated_part_stop_words (s2354), each only where set
    || (select coalesce(jsonb_object_agg(f.key, f.value), '{}'::jsonb) from jsonb_each(security.english_block_forms_v1(p_provider, p_mapping)) f where f.key in ('alias', 'stated_stop'))) end
$function$;

create or replace function security.d74_english_test_proofs_from_container_v1(p_provider uuid, p_job uuid, p_year integer)
 returns table(evidence_id uuid, row_number bigint, course_id uuid, test_code text, overall numeric, components jsonb, quote text, sha256 text, reason text)
 language sql stable security definer set search_path to ''
as $function$
  -- CF-247 s2310: security.d74_english_test_proofs_v1 with the container's block and page checks in place of the page text; the page, its course and its binding come from the same
  -- function (security.d74_course_pages_v1), and the reasons stand in the same order
  with cfg as materialized (select security.reader_rule_v1(p_provider, 'english', 'on_filled', null) #>> '{}' on_filled),
  tests(code, n) as (values ('PTE', 2), ('TOEFL_IBT', 3), ('OET', 4)),  -- fixed: the row numbers of security.d74_english_test_proofs_v1
  r as (
    select p.evidence_id, p.content_hash, p.source_url, p.storage_path, p.evidence_sha256, p.printed is not null printed_exists, p.course_id, p.bound, p.output, x.value->'checks' pck,
           f.value->'fact' fact, f.value->'checks' ck
      from security.d74_course_pages_v1(p_provider, p_job) p
      cross join lateral jsonb_array_elements(case when jsonb_typeof(p.output->'d74_proof'->'rows') = 'array' then p.output->'d74_proof'->'rows' else '[]'::jsonb end) x
      cross join lateral jsonb_array_elements(case when jsonb_typeof(x.value->'rows') = 'array' then x.value->'rows' else '[]'::jsonb end) f
     where p.output->'d74_proof'->>'year' = p_year::text and x.value->>'field' = 'english_tests' and x.value->'portable' = 'true'::jsonb
  )
  select r.evidence_id, t.n::bigint, r.course_id, t.code, (r.fact->>'overall')::numeric, case when jsonb_typeof(r.fact->'components') = 'object' then r.fact->'components' end, r.fact->>'quote', r.content_hash,
    case
      when r.storage_path is null or r.content_hash is null or r.evidence_sha256 is distinct from r.content_hash then 'RETAINED_HASH_MISMATCH'
      when (r.pck->>'domestic_view')::boolean then 'DOMESTIC_VIEW_SELECTED'
      when r.bound is distinct from true then coalesce(case when r.course_id is null then security.d74_inactive_course_reason_v1(p_provider, r.evidence_id, security.read_register_code_v1(p_provider, r.output)) end, 'OFFICIAL_COURSE_BINDING_MISSING')
      when (r.pck->>'international_view')::boolean is distinct from true then 'INTERNATIONAL_VIEW_UNPROVED'
      when (r.ck->>'reporting_year')::boolean is distinct from true then 'REPORTING_YEAR_PAGE_UNPROVED'
      when (r.pck->>'source_allowed')::boolean is distinct from true then 'ENGLISH_SOURCE_NOT_ALLOWED'
      when (r.ck->>'block_incomplete')::boolean is distinct from false then 'TEST_BLOCK_INCOMPLETE'
      when (r.ck->>'quote_len')::boolean is distinct from true then 'TEST_QUOTE_OUTSIDE_NATIVE_RANGE'
      when not r.printed_exists or (r.ck->>'quote_on_page')::boolean is distinct from true then 'QUOTE_NOT_ON_PAGE'
      when (r.ck->>'excluded')::boolean is distinct from false then 'TEST_PATHWAY_OR_NON_ACADEMIC'
      when (r.ck->>'band_range')::boolean is distinct from true then 'TEST_SCORE_OUT_OF_RANGE'
      when (r.ck->>'bands_differ')::boolean is distinct from false then 'TEST_BANDS_DIFFER'
      else coalesce(security.d74_english_on_filled_test_v1(cfg.on_filled, r.course_id, t.code, (r.fact->>'overall')::numeric, r.fact->'components'), 'ROW_VERIFIED')
    end
    from r join tests t on t.code = r.fact->>'test' cross join cfg
   order by r.evidence_id, t.n
$function$;

create or replace function security.d74_english_test_proof_compare_v1(p_provider uuid, p_job uuid, p_year integer)
 returns jsonb language plpgsql security definer set search_path to ''
as $function$
-- CF-247 s2310: the database's proof and the container's proof of the English tests besides IELTS of one job, side by side (both read-only); every row recorded, equal only when the
-- reason, course, scores and quote agree. A job with a page the container could not judge is not compared
declare k jsonb := security.d74_job_rules_v1(p_provider, p_job, 'english_tests', p_year); n int; d int;
begin
  if not coalesce(security.d74_current_shas_v1(p_provider, p_year) ? 'english_tests', false) then return jsonb_build_object('compared', false, 'why', 'no_other_test'); end if;
  if coalesce((k->>'readings')::int, 0) = 0 or (k->>'covered')::int <> (k->>'readings')::int or (k->>'rules_shas')::int <> 1
     or exists (select from pipeline.reader_job_item_results r join pipeline.evidence_artifacts e on e.id = r.evidence_id and (pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = p_provider
                       or security.provider_page_host_v1(p_provider, e.source_url) = 'own')
                 where r.job_id = p_job and r.route = 'fields_v1' and r.status = 'ok'
                   and not exists (select from jsonb_array_elements(case when jsonb_typeof(r.output->'d74_proof'->'rows') = 'array' then r.output->'d74_proof'->'rows' else '[]'::jsonb end) x
                                    where x.value->>'field' = 'english_tests' and x.value->'portable' = 'true'::jsonb)) then
    return jsonb_build_object('compared', false, 'why', 'not_covered', 'detail', k);
  end if;
  insert into pipeline.d74_proof_equivalence_tests (provider_id, job_id, field, reporting_year, evidence_id, row_number, reader_build, rules_sha, d74_reason, candidate_reason, d74_value, candidate_value, equal)
  select p_provider, p_job, 'english_tests', p_year, coalesce(a.evidence_id, b.evidence_id), coalesce(a.row_number, b.row_number), k->>'reader_build', k->>'rules_sha', a.reason, b.reason,
         case when a.evidence_id is not null then jsonb_build_object('course_id', a.course_id, 'test', a.test_code, 'overall', a.overall, 'components', a.components, 'quote', a.quote) end,
         case when b.evidence_id is not null then jsonb_build_object('course_id', b.course_id, 'test', b.test_code, 'overall', b.overall, 'components', b.components, 'quote', b.quote) end,
         a.reason is not distinct from b.reason and a.course_id is not distinct from b.course_id and a.test_code is not distinct from b.test_code and a.overall is not distinct from b.overall
           and a.components is not distinct from b.components and a.quote is not distinct from b.quote
    from security.d74_english_test_proofs_v1(p_provider, p_job, p_year) a
    full join security.d74_english_test_proofs_from_container_v1(p_provider, p_job, p_year) b on b.evidence_id = a.evidence_id and b.row_number = a.row_number;
  get diagnostics n = row_count;
  if n = 0 then  -- no page of the job prints another test: compared, and both agree
    insert into pipeline.d74_proof_equivalence_tests (provider_id, job_id, field, reporting_year, reader_build, rules_sha, equal)
    values (p_provider, p_job, 'english_tests', p_year, k->>'reader_build', k->>'rules_sha', true);
  end if;
  select count(*) filter (where not q.equal) into d from pipeline.d74_proof_equivalence_tests q
   where q.job_id = p_job and q.rules_sha = k->>'rules_sha' and q.compared_at = now();  -- this call's rows (same transaction)
  return jsonb_build_object('compared', true, 'rows', n, 'differences', d, 'reader_build', k->>'reader_build', 'rules_sha', k->>'rules_sha');
end $function$;

revoke all on function security.d74_english_tests_snapshot_v1(uuid, jsonb), security.d74_english_test_proofs_from_container_v1(uuid, uuid, integer),
  security.d74_english_test_proof_compare_v1(uuid, uuid, integer) from public, anon, authenticated, service_role;

do $edit$
declare d text; a text; b text;
begin
  -- ielts_block_rules_v2
  d := pg_get_functiondef('security.ielts_block_rules_v2(uuid)'::regprocedure);
  a := $x$'score_lead_owner_patterns', null), 'alternation'))
$x$;
  b := $x$'score_lead_owner_patterns', null), 'alternation'))
    -- CF-247 s2310: a score whose words stand on both sides of the name, only where the rule is set
    || coalesce((select jsonb_build_object('around', x.rx) from (select security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'score_around_name_patterns', null), 'alternation') rx) x where x.rx is not null), '{}'::jsonb)
$x$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2310: a statement to change is not found exactly once in ielts_block_rules_v2'; end if;
  d := replace(d, a, b);
  execute d;
  -- ielts_named_block_v2
  d := pg_get_functiondef('security.ielts_named_block_v2(text,jsonb)'::regprocedure);
  a := $x$  lead_rx text; owner_rx text; pre text; lm text[]; lead_txt text;$x$;
  b := $x$  around_rx text; ctx text; around_n int; around_at int;  -- CF-247 s2310: a score whose words stand on both sides of the name
  lead_rx text; owner_rx text; pre text; lm text[]; lead_txt text;$x$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2310: a statement to change is not found exactly once in ielts_named_block_v2'; end if;
  d := replace(d, a, b);
  a := $x$owner_rx := p_rules->>'owner_rx';
$x$;
  b := $x$owner_rx := p_rules->>'owner_rx';
  around_rx := p_rules->>'around';  -- CF-247 s2310: absent unless english.score_around_name_patterns is set
$x$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2310: a statement to change is not found exactly once in ielts_named_block_v2'; end if;
  d := replace(d, a, b);
  a := $x$    if m is null and lead_rx is not null$x$;
  b := $x$    -- CF-247 s2310: no overall after the name, so a form of english.score_around_name_patterns; it must begin before the name and end after it, on one line
    if m is null and around_rx is not null then
      pre := regexp_replace(substr(rest, greatest(1, at - 120), at - greatest(1, at - 120)), '^.*\n', '');  -- fixed: the words before the label (one line)
      ctx := pre || win; around_n := 0;
      loop
        around_n := around_n + 1;
        around_at := regexp_instr(ctx, replace(around_rx, '{n}', '(?<![0-9.])' || b), 1, around_n, 0, 'i');
        exit when around_at = 0;
        if around_at <= length(pre) and regexp_instr(ctx, replace(around_rx, '{n}', '(?<![0-9.])' || b), 1, around_n, 1, 'i') > length(pre) + 1 then
          select z.x into lm from regexp_matches(ctx, replace(around_rx, '{n}', '(?<![0-9.])' || b), 'gi') with ordinality z(x, o) where z.o = around_n;
          lead_txt := substr(pre, around_at);
          m := array[(select x from unnest(lm[2:]) x where x is not null limit 1)];
          exit;
        end if;
      end loop;
    end if;
    if m is null and lead_rx is not null$x$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2310: a statement to change is not found exactly once in ielts_named_block_v2'; end if;
  d := replace(d, a, b);
  execute d;
  -- d74_proof_snapshot_v1
  d := pg_get_functiondef('security.d74_proof_snapshot_v1(uuid,integer,jsonb)'::regprocedure);
  a := $x$'score_lead_owner_patterns', null), 'alternation'))
      || security.english_block_forms_v1(p_provider));  -- CF-247 s2336
$x$;
  b := $x$'score_lead_owner_patterns', null), 'alternation'))
      -- CF-247 s2310: as security.ielts_block_rules_v2, only where the rule is set
      || coalesce((select jsonb_build_object('around', x.rx) from (select security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'score_around_name_patterns', null), 'alternation') rx) x where x.rx is not null), '{}'::jsonb)
      || security.english_block_forms_v1(p_provider));  -- CF-247 s2336
$x$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2310: a statement to change is not found exactly once in d74_proof_snapshot_v1'; end if;
  d := replace(d, a, b);
  a := $x$  r := r || jsonb_build_object('field_shas', security.d74_field_shas_v1(r));$x$;
  b := $x$  -- CF-247 s2310: the block rules of the tests besides IELTS, only where english.tests names one; after rules_sha, which stays as it was
  r := r || security.d74_english_tests_snapshot_v1(p_provider, null);
  r := r || jsonb_build_object('field_shas', security.d74_field_shas_v1(r));$x$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2310: a statement to change is not found exactly once in d74_proof_snapshot_v1'; end if;
  d := replace(d, a, b);
  execute d;
  -- d74_proof_snapshot_v2
  d := pg_get_functiondef('security.d74_proof_snapshot_v2(uuid,integer,jsonb,jsonb)'::regprocedure);
  a := $x$'score_lead_owner_patterns', null), 'alternation'))
      || security.english_block_forms_v1(p_provider, p_mapping));  -- CF-247 s2336
$x$;
  b := $x$'score_lead_owner_patterns', null), 'alternation'))
      -- CF-247 s2310: as security.ielts_block_rules_v2, only where the rule is set
      || coalesce((select jsonb_build_object('around', x.rx) from (select security.reader_rule_regex_v1(security.reader_rule_in_mapping_v1(p_provider, p_mapping, 'english', 'score_around_name_patterns', null), 'alternation') rx) x where x.rx is not null), '{}'::jsonb)
      || security.english_block_forms_v1(p_provider, p_mapping));  -- CF-247 s2336
$x$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2310: a statement to change is not found exactly once in d74_proof_snapshot_v2'; end if;
  d := replace(d, a, b);
  a := $x$  r := r || jsonb_build_object('field_shas', security.d74_field_shas_v1(r));$x$;
  b := $x$  -- CF-247 s2310: the block rules of the tests besides IELTS, only where english.tests names one; after rules_sha, which stays as it was
  r := r || security.d74_english_tests_snapshot_v1(p_provider, p_mapping);
  r := r || jsonb_build_object('field_shas', security.d74_field_shas_v1(r));$x$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2310: a statement to change is not found exactly once in d74_proof_snapshot_v2'; end if;
  d := replace(d, a, b);
  execute d;
  -- d74_field_shas_v1
  d := pg_get_functiondef('security.d74_field_shas_v1(jsonb)'::regprocedure);
  a := $x$'[]'::jsonb  -- CF-247 s2033
$x$;
  b := $x$'[]'::jsonb  -- CF-247 s2033
    -- CF-247 s2310: the tests besides IELTS carry their own fingerprint, so no other field is judged again; absent where the snapshot has none
    union all select 'english_tests', jsonb_build_object('english', p_snapshot->'english', 'tests', p_snapshot->'english_tests'), p_snapshot->'english'->'year_sources' where p_snapshot ? 'english_tests'
$x$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2310: a statement to change is not found exactly once in d74_field_shas_v1'; end if;
  d := replace(d, a, b);
  execute d;
  -- d74_current_shas_v1
  d := pg_get_functiondef('security.d74_current_shas_v1(uuid,integer)'::regprocedure);
  a := $x$('english', 'english'), $x$;
  b := $x$('english', 'english'), ('english_tests', 'english') /* CF-247 s2310 */, $x$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2310: a statement to change is not found exactly once in d74_current_shas_v1'; end if;
  d := replace(d, a, b);
  a := $x$    r := r || jsonb_build_object(m.field,$x$;
  b := $x$    continue when m.field = 'english_tests' and not s->'field_shas' ? m.field;  -- CF-247 s2310: only where the university names another test
    r := r || jsonb_build_object(m.field,$x$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2310: a statement to change is not found exactly once in d74_current_shas_v1'; end if;
  d := replace(d, a, b);
  execute d;
  -- d74_container_pages_v1
  d := pg_get_functiondef('security.d74_container_pages_v1(uuid,uuid,text,integer)'::regprocedure);
  a := $x$('fees', 'english', 'intakes') then$x$;
  b := $x$('fees', 'english', 'intakes', 'english_tests') then$x$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2310: a statement to change is not found exactly once in d74_container_pages_v1'; end if;
  d := replace(d, a, b);
  a := $x$                       and c.field = p_field and c.reporting_year = p_year and not c.portable);$x$;
  b := $x$                       and c.field = p_field and c.reporting_year = p_year and not c.portable)
     -- CF-247 s2310: the other tests' rows are read from the signed reading itself; without a portable part there, the page is the database's
     and (p_field <> 'english_tests' or exists (select from jsonb_array_elements(case when jsonb_typeof(r.output -> 'd74_proof' -> 'rows') = 'array' then r.output -> 'd74_proof' -> 'rows' else '[]'::jsonb end) x
                                                 where x.value ->> 'field' = p_field and x.value -> 'portable' = 'true'::jsonb));$x$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2310: a statement to change is not found exactly once in d74_container_pages_v1'; end if;
  d := replace(d, a, b);
  execute d;
  -- d74_proof_equivalence_clean_v1
  d := pg_get_functiondef('security.d74_proof_equivalence_clean_v1(text,text,text)'::regprocedure);
  a := $x$pipeline.d74_proof_equivalence_rows x where x.field = p_field and x.reader_build = p_build
$x$;
  b := $x$pipeline.d74_proof_equivalence_rows x where x.field = p_field and x.reader_build = p_build
    union all  -- CF-247 s2310
    select x.job_id, x.equal, x.rules_sha from pipeline.d74_proof_equivalence_tests x where x.field = p_field and x.reader_build = p_build
$x$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2310: a statement to change is not found exactly once in d74_proof_equivalence_clean_v1'; end if;
  d := replace(d, a, b);
  execute d;
  -- d74_proof_kind_pages_v1
  d := pg_get_functiondef('security.d74_proof_kind_pages_v1(uuid,uuid,text,integer)'::regprocedure);
  a := $x$    select case when p_kind = 'english_tests' then '{}'::uuid[] else security.d74_container_pages_v1(p_provider, p_job, p_kind, p_year) end cp),$x$;
  b := $x$    select security.d74_container_pages_v1(p_provider, p_job, p_kind, p_year) cp),  -- CF-247 s2310: the other English tests too$x$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2310: a statement to change is not found exactly once in d74_proof_kind_pages_v1'; end if;
  d := replace(d, a, b);
  execute d;
  -- d74_english_test_proofs_ck_v1
  d := pg_get_functiondef('security.d74_english_test_proofs_ck_v1(uuid,uuid,integer)'::regprocedure);
  a := $x$begin
  if security.d74_proof_ready_v1(p_provider, p_job, 'english', p_year) then
    return query select * from security.d74_proof_rows_english_tests_v1(p_provider, p_job, p_year);$x$;
  b := $x$declare cp uuid[];
begin
  -- CF-247 s2310: one proof a page, as security.d74_english_proofs_pick_v1: the container's rows for the pages it proved, the database's for the others
  cp := security.d74_container_pages_v1(p_provider, p_job, 'english_tests', p_year);
  if cardinality(cp) > 0 then
    return query select v.* from security.d74_english_test_proofs_from_container_v1(p_provider, p_job, p_year) v where v.evidence_id = any (cp);
  end if;
  if security.d74_proof_ready_v1(p_provider, p_job, 'english', p_year) then
    return query select v.* from security.d74_proof_rows_english_tests_v1(p_provider, p_job, p_year) v where not (v.evidence_id = any (cp));$x$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2310: a statement to change is not found exactly once in d74_english_test_proofs_ck_v1'; end if;
  d := replace(d, a, b);
  a := $x$    return query select * from security.d74_english_test_proofs_v1(p_provider, p_job, p_year);$x$;
  b := $x$    return query select v.* from security.d74_english_test_proofs_v1(p_provider, p_job, p_year) v where not (v.evidence_id = any (cp));$x$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2310: a statement to change is not found exactly once in d74_english_test_proofs_ck_v1'; end if;
  d := replace(d, a, b);
  execute d;
  -- proof_compare_confirmed_tick_v1
  d := pg_get_functiondef('security.proof_compare_confirmed_tick_v1()'::regprocedure);
  a := $x$                     else security.d74_proof_compare_rows_v1(w.provider_id, w.job_id, w.field, y) end);$x$;
  b := $x$                     else security.d74_proof_compare_rows_v1(w.provider_id, w.job_id, w.field, y) end
             || case when w.field = 'english' then jsonb_build_object('english_tests', security.d74_english_test_proof_compare_v1(w.provider_id, w.job_id, y)) else '{}'::jsonb end);  -- CF-247 s2310$x$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2310: a statement to change is not found exactly once in proof_compare_confirmed_tick_v1'; end if;
  d := replace(d, a, b);
  execute d;
  -- reader_output_part_module_v1
  d := pg_get_functiondef('security.reader_output_part_module_v1(text,text)'::regprocedure);
  a := $x$    when 'field' then case when p_key in$x$;
  b := $x$    when 'field' then case when p_key = 'english_tests' then 'english' /* CF-247 s2310 */ when p_key in$x$;
  if (length(d) - length(replace(d, a, ''))) <> length(a) then raise exception 's2310: a statement to change is not found exactly once in reader_output_part_module_v1'; end if;
  d := replace(d, a, b);
  execute d;
end $edit$;

do $post$
declare f record;
begin
  for f in select * from (values
      ('security.ielts_block_rules_v2(uuid)', 'b0dfa45be243ee4ed913f7c4552e43c5'),
      ('security.ielts_named_block_v2(text,jsonb)', 'a63208fce8c3ceb7976d609b18c3f7f6'),
      ('security.d74_proof_snapshot_v1(uuid,integer,jsonb)', 'f5d5814932e1dc787e886a07099ceedd'),
      ('security.d74_proof_snapshot_v2(uuid,integer,jsonb,jsonb)', 'fcdb2a188349bb77a772e85c4703992d'),
      ('security.d74_field_shas_v1(jsonb)', 'd0533e61b15b320af164bd403c44d884'),
      ('security.d74_current_shas_v1(uuid,integer)', 'b72c684f3d98a4ff28913819576fafd5'),
      ('security.d74_container_pages_v1(uuid,uuid,text,integer)', '8b77d6ad834bf1d80e09f828628ef44d'),
      ('security.d74_proof_equivalence_clean_v1(text,text,text)', 'ad1eb3ef205db671b5a17373e04ee4da'),
      ('security.d74_proof_kind_pages_v1(uuid,uuid,text,integer)', 'db0d0cb245c1bb2aceb10d4e6433d5dc'),
      ('security.d74_english_test_proofs_ck_v1(uuid,uuid,integer)', '42ecea6598c881e90e91c0185304a61e'),
      ('security.proof_compare_confirmed_tick_v1()', 'fc0839f4a53e65e249a86b29215cfdb0'),
      ('security.reader_output_part_module_v1(text,text)', '257b5a6a794c3a72ffdf7f19081909c7')) v(sig, want) loop
    if (select md5(prosrc) from pg_proc where oid = f.sig::regprocedure) is distinct from f.want then raise exception 's2310 read-back: % is not the definition of this change', f.sig; end if;
  end loop;
  if exists (select 1 from pipeline.reader_rules x where x.field = 'english' and x.rule_key = 'score_around_name_patterns') then raise exception 's2310 read-back: the new key holds a value'; end if;
  if not (select c.relrowsecurity from pg_class c where c.oid = 'pipeline.d74_proof_equivalence_tests'::regclass) then raise exception 's2310 read-back: the table has no row security'; end if;
end $post$;
