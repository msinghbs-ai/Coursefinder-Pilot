CREATE OR REPLACE FUNCTION security.ielts_block_rules_v1()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'groups', case when jsonb_typeof(security.reader_rule_v1(null, 'english', 'ielts_band_group_patterns', null)) = 'array'
                   then security.reader_rule_v1(null, 'english', 'ielts_band_group_patterns', null) else '[]'::jsonb end,
    'conn', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'band_list_connectors', null), 'alternation'),
    'skip_rx', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'ielts_label_skip_patterns', null), 'alternation'),
    'end_rx', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'ielts_block_end_names', null), 'words'),
    /* CF-247 universal English reader: a score printed before the name */
    'lead', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'score_lead_patterns', null), 'alternation'),
    'owner_rx', security.reader_rule_regex_v1(security.reader_rule_v1(null, 'english', 'score_lead_owner_patterns', null), 'alternation'))
$function$
