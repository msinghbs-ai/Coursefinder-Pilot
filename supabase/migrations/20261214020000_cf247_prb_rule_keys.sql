-- CF-247 PR-B (untethering), keys (9 Dec 2026, S2-Build; COORD-20261209-020 and -023; PR-B approved by name by the Platform Admin 9 Dec 17:45 AEDT).
-- Registers the reader rule keys that PR-B items B1 to B4 read in place of the catalogue values written into engine code. Only the keys are
-- registered here (label, kind, unit, what reads them): no value is written by this migration (Rule 0 item 5). COORD sets each key's value as
-- a global rule row through security.reader_rule_set_v1 before the reading code deploys; a key without a row gives no value (a gap).
-- Generic fix in the same change: security.reader_rule_set_v1 now creates the key's Settings › Toolsets & limits › Reader rules row when a
-- global value is first set (it only updated an existing row, so a key registered without a seeded value never reached the screen).
-- Guards: the live body is md5-checked and its edit point must be found exactly once. G1: no job. G2: no operational value. G3: no consumer
-- object. No spend. No catalogue value. Nothing is dropped or deleted.
-- Replaces: security.reader_rule_set_v1 (prosrc md5 6c58be6562910cb8349589cad307d835): a global value creates its screen row when missing
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('fees', 'amount_forms', 'How a fee amount may be printed',
   'Templates for the printed form of a fee amount in its quote. {trim} is the amount without trailing zeros (34432.5), {whole} the whole dollars (34432), {cents2} the two-digit cents (50). Each template is matched literally, followed by no further digit. A template without {trim} or {whole} is ignored. No row: no amount is proven.',
   'text_list', null, 1, 'templates', 'security.fee_amount_forms_rx_v1 (d74_fee_proofs_v1, mapping_sample_row_rule_v2, svc_fee_schedule_apply_verified_v1)', true, 17, 'CF-247 PR-B B2'),
  ('fees', 'schedule_amount_cell_patterns', 'Fee schedule amount cells',
   'Regular expressions (case ignored) for a table cell that holds a fee amount in a registered fee schedule; the first capture group is the amount. No row: no cell is read as an amount.',
   'regex_list', null, 1, 'patterns', 'fee-schedule-etl', true, 18, 'CF-247 PR-B B1'),
  ('fees', 'schedule_exclude_title_patterns', 'Fee schedule rows that are not courses',
   'Regular expressions (case ignored). A fee schedule row whose title matches one is not read (for example an English language programme listed in the same table).',
   'regex_list', null, 0, 'patterns', 'fee-schedule-etl', true, 19, 'CF-247 PR-B B1'),
  ('fees', 'schedule_amount_range', 'Fee schedule amount range',
   'Lowest and highest annual amount a fee schedule row may give; outside it the row is not read. No row: no schedule row is read.',
   'number_pair', null, 2, 'currency units', 'fee-schedule-etl', true, 20, 'CF-247 PR-B B1'),
  ('english', 'band_list_connectors', 'Band list connectors',
   'Regular expression fragments (case ignored) that join two band names in a list ("listening, reading and writing"). No row: no band list is read.',
   'regex_list', null, 1, 'patterns', 'security.ielts_named_block_v1, security.english_test_named_block_v1', true, 45, 'CF-247 PR-B B3'),
  ('english', 'ielts_band_group_patterns', 'IELTS score for a list of bands',
   'Regular expressions (case ignored) for the words between an IELTS score ({n}) and the list of bands it applies to ("{n} in each of the three components of"); the band list follows. No row: no IELTS band list is read.',
   'pattern_list', null, 0, 'patterns', 'security.ielts_named_block_v1', true, 46, 'CF-247 PR-B B3'),
  ('english', 'test_band_group_patterns', 'Other test score for a list of bands',
   'Regular expressions (case ignored) for the words between a PTE, TOEFL iBT or OET score ({n}) and the list of bands it applies to ("{n} in the"); the band list follows. No row: no band list is read for these tests.',
   'pattern_list', null, 0, 'patterns', 'security.english_test_named_block_v1', true, 47, 'CF-247 PR-B B3'),
  ('all', 'layer4_field_map', 'Layer 4 fields and their readers',
   'Pairs written "field code=reader" (reader: intakes, english or fee). A Layer 4 item of a field code listed here is re-read by that reader when its course is rerouted. No row: no Layer 4 field is rerouted.',
   'text_list', null, 1, 'pairs', 'security.layer4_adapter_field_v1 (layer4_reroute_course_v1)', true, 62, 'CF-247 PR-B B4')
on conflict (field, rule_key) do nothing;

do $do$
declare
  v_def text; v_new text;
  v_old constant text := $o$    update pipeline.platform_toolset_settings s set value = p_value, reason = btrim(p_reason), updated_by = auth.uid(), updated_at = now()
     where s.toolset_key = 'reader_rules' and s.key = p_field || '.' || p_key;$o$;
  v_rep constant text := $n$    -- PR-B: the key's screen row is created from its registration when a global value is first set
    insert into pipeline.platform_toolset_settings as s (toolset_key, key, label, help, kind, value, unit, sort, reason, section, used_by, updated_by, updated_at)
    select 'reader_rules', k.field || '.' || k.rule_key, k.label, k.help, case when k.value_kind = 'enum' then 'text' else 'list' end, p_value, k.unit, k.sort,
           btrim(p_reason), case k.field when 'fees' then 'Fees' when 'english' then 'English' when 'intakes' then 'Intakes'
                                         when 'aer' then 'Entry requirements (AER)' else 'Every field' end, k.used_by, auth.uid(), now()
      from pipeline.reader_rule_keys k where k.field = p_field and k.rule_key = p_key
    on conflict (toolset_key, key) do update set value = excluded.value, reason = excluded.reason, updated_by = excluded.updated_by, updated_at = excluded.updated_at;$n$;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.reader_rule_set_v1(text,uuid,text,text,jsonb,text)'::regprocedure) <> '6c58be6562910cb8349589cad307d835' then
    raise exception 'PR-B keys: security.reader_rule_set_v1 is not the expected live body';
  end if;
  v_def := pg_get_functiondef('security.reader_rule_set_v1(text,uuid,text,text,jsonb,text)'::regprocedure);
  if (length(v_def) - length(replace(v_def, v_old, ''))) / length(v_old) <> 1 then
    raise exception 'PR-B keys: the edit point of reader_rule_set_v1 is not found exactly once';
  end if;
  v_new := replace(v_def, v_old, v_rep);
  execute v_new;
  if position('PR-B: the key''s screen row is created' in (select prosrc from pg_proc where oid = 'security.reader_rule_set_v1(text,uuid,text,text,jsonb,text)'::regprocedure)) = 0 then
    raise exception 'PR-B keys: edit not applied';
  end if;
  if (select count(*) from pipeline.reader_rule_keys where change_ref like 'CF-247 PR-B B%') <> 8 then
    raise exception 'PR-B keys: the eight keys are not registered';
  end if;
end
$do$;
