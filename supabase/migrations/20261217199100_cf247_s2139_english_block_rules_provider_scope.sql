-- CF-247 s2139 Engine-ReaderGateMaintenance: the English block rules are read at the university's own scope, so a provider reader-rule change
-- reaches the read and forces a fresh one (COORD-S1 release 118 §5; S3-FieldConfig-EN, UniSQ rule 465, 21 Dec 2026 21:45; MARATHON-PLAN §4 item 5).
--   * Cause (live definitions read 22 Dec 2026 03:00 AEDT): rule 465 (english.every_band_patterns, provider scope) was set and job cd3874e9 then
--     reused all 8 earlier results. Reuse of a fields_v1 result already requires the result's proof field_shas to equal the snapshot's now (ECB),
--     and field_shas are computed from the snapshot itself. But the snapshot's ielts_block, and the database prover it mirrors
--     (security.ielts_block_rules_v1, security.english_test_named_block_v1), read every English block key with provider NULL: the global row
--     only. A provider row (or a mapping rules block, or a country row) for these keys was accepted by the rule route and never read, so the
--     snapshot, its field_shas and the read did not change, and the reuse was "right" for a rule nobody read.
--   * Fix: each key resolves as security.reader_rule_v1 already does everywhere else: the provider row, then the active mapping's rules block,
--     then the country row, then the global row.
--       - security.ielts_block_rules_v2(provider): the IELTS block rules at that scope (v1 stays the global read for callers with no provider);
--       - security.english_test_named_block_v2(text, test, provider): the named-test block at that scope (v1 unchanged);
--       - the database prover d74_english_proofs_v2, d74_english_test_proofs_v1 and the build census mapping_build_module_census_v1 pass their
--         provider;
--       - the container snapshot d74_proof_snapshot_v1 reads the same keys at provider scope, and d74_proof_snapshot_v2 (a draft test) at the
--         draft mapping's scope (security.reader_rule_in_mapping_v1, as for its other 40 keys). The first-year fees wording stays the global row.
--     A provider rule change now changes the snapshot's English field sha, so the existing reuse check sends the page to a fresh read.
--   Where no provider, mapping or country row exists for these keys (every university today: none active, read 03:00) the answer is the global
--   row as before; the snapshot and every proof are unchanged (no provider, mapping or country row for these keys is active: read 03:05).
-- No value is written by this migration. G3 untouched. Nothing dropped or deleted. No job, schedule or setting.
-- Replaces: the global-only English block rule reads in the snapshot and the database prover
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2139-english-block-rules-provider-scope-contract.spec.mjs; rolled-back database test supabase/tests/s2139_rule_change_fresh_read.sql.

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

create or replace function pg_temp.cf_edit_n(p_sig regprocedure, p_md5 text, p_old text[], p_new text[], p_count int[])
returns text language plpgsql as $f$
-- edit a live definition read before: each fragment must occur exactly the given number of times; answers the edited text (not executed)
declare v_def text := replace(pg_get_functiondef(p_sig), chr(13), ''); v_c int; i int;
begin
  if md5(v_def) <> p_md5 then raise exception 's2139 pre-check: % changed since it was read (definition md5 %)', p_sig, md5(v_def); end if;
  for i in 1 .. array_length(p_old, 1) loop
    v_c := (length(v_def) - length(replace(v_def, p_old[i], ''))) / length(p_old[i]);
    if v_c <> p_count[i] then raise exception 's2139 pre-check: %: fragment % must occur % time(s) (found %)', p_sig, i, p_count[i], v_c; end if;
    v_def := replace(v_def, p_old[i], p_new[i]);
  end loop;
  return v_def;
end $f$;

-- (1) the IELTS block rules at a university's scope
do $pre$
begin
  if md5(replace(pg_get_functiondef('security.ielts_block_rules_v1()'::regprocedure), chr(13), '')) <> 'f31f305f306c37b35515192f0ad41c16' then
    raise exception 's2139 pre-check: security.ielts_block_rules_v1 changed since it was read'; end if;
end $pre$;
create or replace function security.ielts_block_rules_v2(p_provider uuid)
returns jsonb
language sql
stable
set search_path to ''
as $function$
  -- CF-247 s2139: security.ielts_block_rules_v1 at the university's scope (provider row, mapping rules, country row, global row; provider null: global)
  select jsonb_build_object(
    'groups', case when jsonb_typeof(security.reader_rule_v1(p_provider, 'english', 'ielts_band_group_patterns', null)) = 'array'
                   then security.reader_rule_v1(p_provider, 'english', 'ielts_band_group_patterns', null) else '[]'::jsonb end,
    'every', case when jsonb_typeof(security.reader_rule_v1(p_provider, 'english', 'every_band_patterns', null)) = 'array'
                  then security.reader_rule_v1(p_provider, 'english', 'every_band_patterns', null) else '[]'::jsonb end,
    'conn', security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'band_list_connectors', null), 'alternation'),
    'skip_rx', security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'ielts_label_skip_patterns', null), 'alternation'),
    'end_rx', security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'ielts_block_end_names', null), 'words'),
    'lead', security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'score_lead_patterns', null), 'alternation'),
    'owner_rx', security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'score_lead_owner_patterns', null), 'alternation'))
$function$;
revoke all on function security.ielts_block_rules_v2(uuid) from public, anon, authenticated;
comment on function security.ielts_block_rules_v2(uuid) is
  'CF-247 s2139: the IELTS block reader rules at a university''s scope (provider row, active mapping rules, country row, global row); null provider: the global rows, as security.ielts_block_rules_v1.';

-- (2) the named-test block at a university's scope: v1's body, its rule reads at p_provider
do $e$
declare d text := pg_temp.cf_edit_n('security.english_test_named_block_v1(text,text)'::regprocedure, '7beee261cd7c8571625b6c1a7838a5a6',
  array['CREATE OR REPLACE FUNCTION security.english_test_named_block_v1(p_text text, p_test text)',
        'security.reader_rule_v1(null, ''english'', ',
        'security.ielts_block_rules_v1()'],
  array['CREATE OR REPLACE FUNCTION security.english_test_named_block_v2(p_text text, p_test text, p_provider uuid)',
        'security.reader_rule_v1(p_provider, ''english'', ',
        'security.ielts_block_rules_v2(p_provider)'],
  array[1, 8, 1]);
begin
  execute d;
end $e$;
revoke all on function security.english_test_named_block_v2(text, text, uuid) from public, anon, authenticated;
comment on function security.english_test_named_block_v2(text, text, uuid) is
  'CF-247 s2139: security.english_test_named_block_v1 with its English rules read at the university''s scope (provider row, active mapping rules, country row, global row).';

-- (3) the database prover and the build census pass their provider
do $e$
begin
  execute pg_temp.cf_edit_n('security.d74_english_proofs_v2(uuid,uuid,integer)'::regprocedure, 'fff33672391637a5899725f9fffb610c',
    array['(select security.ielts_block_rules_v1())'],
    array['(select security.ielts_block_rules_v2(p_provider))  /* CF-247 s2139: the university''s own scope */'], array[1]);
  execute pg_temp.cf_edit_n('security.d74_english_test_proofs_v1(uuid,uuid,integer)'::regprocedure, '868a2be50dfd4ceb50ae648569a7c290',
    array['security.english_test_named_block_v1(p.printed, t.code)'],
    array['security.english_test_named_block_v2(p.printed, t.code, p_provider)  /* CF-247 s2139 */'], array[1]);
  execute pg_temp.cf_edit_n('security.mapping_build_module_census_v1(uuid,uuid,integer,text)'::regprocedure, 'a609d31f3147b07fe0ae68a221cebbdb',
    array['security.ielts_named_block_v1(p.printed)'],
    array['security.ielts_named_block_v2(p.printed, security.ielts_block_rules_v2(p_provider))'], array[2]);
end $e$;

-- (4) the container snapshot reads the same keys at the same scope (v2: the draft mapping's)
do $e$
begin
  execute pg_temp.cf_edit_n('security.d74_proof_snapshot_v1(uuid,integer,jsonb)'::regprocedure, '59bbe60243fc515c66aa561799fb37b2',
    array['    -- security.ielts_named_block_v1 reads the global rows (provider null)',
          'security.reader_rule_v1(null, ''english'', '],
    array['    -- CF-247 s2139: as the database prover (security.ielts_block_rules_v2), at the university''s own scope',
          'security.reader_rule_v1(p_provider, ''english'', '], array[1, 9]);
  execute pg_temp.cf_edit_n('security.d74_proof_snapshot_v2(uuid,integer,jsonb,jsonb)'::regprocedure, '4b088c5fba85c55cf41789daeea53516',
    array['    -- security.ielts_named_block_v1 reads the global rows (provider null)',
          'security.reader_rule_v1(null, ''english'', '],
    array['    -- CF-247 s2139: at the given mapping''s scope (security.reader_rule_in_mapping_v1, as its other keys)',
          'security.reader_rule_in_mapping_v1(p_provider, p_mapping, ''english'', '], array[1, 9]);
end $e$;

-- read-back
do $rb$
declare s1 text := pg_get_functiondef('security.d74_proof_snapshot_v1(uuid,integer,jsonb)'::regprocedure);
        s2 text := pg_get_functiondef('security.d74_proof_snapshot_v2(uuid,integer,jsonb,jsonb)'::regprocedure);
begin
  if strpos(s1, 'reader_rule_v1(null, ''english''') > 0 or strpos(s2, 'reader_rule_v1(null, ''english''') > 0 then
    raise exception 's2139 read-back: a snapshot still reads an English rule at global scope only'; end if;
  if strpos(pg_get_functiondef('security.d74_english_proofs_v2(uuid,uuid,integer)'::regprocedure), 'security.ielts_block_rules_v2(p_provider)') = 0
     or strpos(pg_get_functiondef('security.d74_english_test_proofs_v1(uuid,uuid,integer)'::regprocedure), 'english_test_named_block_v2(p.printed, t.code, p_provider)') = 0
     or strpos(pg_get_functiondef('security.mapping_build_module_census_v1(uuid,uuid,integer,text)'::regprocedure), 'security.ielts_named_block_v1(') > 0 then
    raise exception 's2139 read-back: the database prover does not pass its provider'; end if;
  if strpos(pg_get_functiondef('security.english_test_named_block_v2(text,text,uuid)'::regprocedure), 'reader_rule_v1(null,') > 0 then
    raise exception 's2139 read-back: the named-test block v2 still reads a global-only rule'; end if;
  -- with no provider, mapping or country row for these keys the answer is the global one, as before
  if security.ielts_block_rules_v2(null) is distinct from security.ielts_block_rules_v1() then
    raise exception 's2139 read-back: the global IELTS block rules changed'; end if;
  -- no university has its own row for these keys today (provider, active mapping rules or country: read 03:05), so every one reads the global rows
  -- as before (checked on the rows themselves: evaluating every university's rules is too slow for a migration)
  if exists (select 1 from pipeline.reader_rules r where r.scope = 'provider' and r.state = 'active' and r.field = 'english'
               and (r.rule_key in ('ielts_band_group_patterns', 'every_band_patterns', 'band_list_connectors', 'ielts_label_skip_patterns', 'ielts_block_end_names',
                                   'score_lead_patterns', 'score_lead_owner_patterns', 'test_block_end_names', 'test_label_skip_patterns', 'test_band_group_patterns')
                    or r.rule_key like 'block\_label\_patterns\_%'))
     or exists (select 1 from pipeline.reader_rules_country r where r.state = 'active' and r.field = 'english'
               and (r.rule_key in ('ielts_band_group_patterns', 'every_band_patterns', 'band_list_connectors', 'ielts_label_skip_patterns', 'ielts_block_end_names',
                                   'score_lead_patterns', 'score_lead_owner_patterns', 'test_block_end_names', 'test_label_skip_patterns', 'test_band_group_patterns')
                    or r.rule_key like 'block\_label\_patterns\_%')) then
    raise notice 's2139 read-back: a university has its own English block rows; its reads now use them'; end if;
end $rb$;
