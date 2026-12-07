-- CF-247 s1778 (S2-Build, 7 Dec 2026; COORD-20261207-407, Platform Admin 7 Dec 2026 20:44 AEDT: "This need to come out of engine and establish as reader or
--   adapter."): the AER decision adapter. Decision A3 leaves code and becomes configuration.
--   security.layer4_review_decide_impl refused every AER item (entry_matrix_first_run, entry_matrix_change, course_entry_first_read) unless the actor was the
--   Platform Admin (A3), so no reader or adapter could admit a clean entry read, and an item could not be split into good and bad rows without a person
--   (CDU item 9046b207: 28 clean rows, 80 bad; the native module route was refused by A3).
--   1. A3 is now: the Platform Admin, or a registered, enabled AER decision adapter (pipeline.native_intake_modules, domain aer_decision) proved from the
--      call stack through the governed adapter security.gdam_l4_decision_admit_v1 (manual locks, newer items and decided items stay protected; provenance
--      recorded). Switching the module off returns A3 to the Platform Admin only. Curators are refused as before.
--   2. The row rules are data: pipeline.aer_row_rules (new) names each rule; each rule's switch and tuning are settings (G2, Settings › Pipeline settings,
--      Entry requirements). A row is admitted only when it passes every rule that is on; a failing row is held (excluded), never deleted. The item is
--      settled as Approve except (D4 unchanged: an active row that is not replaced stays active). When every row fails, the item is left for a person.
--      An earlier reading's proposal kept for a country the new reading did not give (s1776 and s1777, reread_missing_country) is held for a person.
--   3. security.aer_decision_adapter_v1(item) decides one pending provider entry-matrix item; security.aer_decision_adapter_run_v1(limit) runs it over the
--      pending items. Every outcome is kept in pipeline.aer_adapter_decisions (new). course_entry_first_read items (course entry rows) are listed as not
--      covered by these row rules and left for a person.
--   The Platform Admin can still reject, re-open or override any decision; nothing about locks changes. No consumer API object is touched (G3).
-- Replaces: security.layer4_review_decide_impl (55353f19…), one exact replacement of the A3 line (the hard-coded Platform Admin check becomes configuration).
-- Retires: nothing.
-- New: tables pipeline.aer_row_rules and pipeline.aer_adapter_decisions, functions security.aer_decision_adapter_caller_v1, security.aer_decision_adapter_v1,
--   security.aer_decision_adapter_run_v1, 12 settings, one native Layer 4 module row. Not a scheduled job (G1: no catalogue row). Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.layer4_review_decide_impl(uuid,text,text,jsonb)'::regprocedure)) not like '55353f19%' then raise exception 's1778 pre-check: layer4_review_decide_impl'; end if;
  if md5(pg_get_functiondef('security.gdam_l4_decision_admit_v1(uuid,text,text,jsonb,jsonb)'::regprocedure)) not like 'd74feb50%' then raise exception 's1778 pre-check: gdam_l4_decision_admit_v1'; end if;
end $pre$;

create table if not exists pipeline.aer_row_rules (
  rule_key text primary key,
  label text not null,
  description text not null,
  kind text not null check (kind in ('numeric_value', 'quote_in_stored_text', 'not_english_rule', 'one_qualification', 'not_label', 'one_identity', 'plausible_value')),
  on_setting text not null,
  tuning_settings text[] not null default '{}',
  hold_reason text not null,
  version int not null default 1,
  reason text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
comment on table pipeline.aer_row_rules is 'CF-247 s1778 (Platform Admin 7 Dec 2026 20:44): the AER decision adapter''s row rules, as data. Each rule''s switch (on_setting) and tuning (tuning_settings) are pipeline settings shown on Settings; a row is admitted only when it passes every rule that is on.';
alter table pipeline.aer_row_rules enable row level security;
revoke all on pipeline.aer_row_rules from anon, authenticated;

create table if not exists pipeline.aer_adapter_decisions (
  id bigint generated always as identity primary key,
  review_item_id uuid not null,
  provider_id uuid,
  run_id uuid,
  field_code text,
  rows_waiting int not null default 0,
  rows_admitted int not null default 0,
  rows_held int not null default 0,
  held_reasons jsonb not null default '{}'::jsonb,
  held_rows jsonb not null default '[]'::jsonb,
  outcome text not null,
  action text,
  decision jsonb,
  error text,
  rules jsonb,
  decided_at timestamptz not null default now()
);
comment on table pipeline.aer_adapter_decisions is 'CF-247 s1778: every AER decision adapter outcome for a Layer 4 item: rows admitted and held with their reasons, the action taken (approve or approve except), or why the item was left for a person.';
create index if not exists aer_adapter_decisions_item_idx on pipeline.aer_adapter_decisions (review_item_id, decided_at desc);
alter table pipeline.aer_adapter_decisions enable row level security;
revoke all on pipeline.aer_adapter_decisions from anon, authenticated;

-- G2: each rule's switch and tuning, on Settings › Pipeline settings (Entry requirements)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by) values
  ('pipeline', 'aer.adapter_rule_numeric_on', 'AER decision adapter: a row must have a numeric value', 'A row with no numeric minimum (min_value) is held, not admitted.', 'number', '1', 0, 1, 'on/off', 960, 'CF-247 s1778 (Platform Admin 7 Dec 2026 20:44)', 'Entry requirements', 'security.aer_decision_adapter_v1'),
  ('pipeline', 'aer.adapter_rule_quote_on', 'AER decision adapter: the quote must be in the stored source text', 'A row whose quote is not found in the stored page text or PDF table text of its source copy is held.', 'number', '1', 0, 1, 'on/off', 961, 'CF-247 s1778 (Platform Admin 7 Dec 2026 20:44)', 'Entry requirements', 'security.aer_decision_adapter_v1'),
  ('pipeline', 'aer.adapter_rule_english_on', 'AER decision adapter: not an English-language rule', 'A row whose qualification or grade names English as a subject, or "full-time equivalent" or "medium of instruction", is held. "(including English)" on a board line is not an English rule.', 'number', '1', 0, 1, 'on/off', 962, 'CF-247 s1778 (Platform Admin 7 Dec 2026 20:44)', 'Entry requirements', 'security.aer_decision_adapter_v1'),
  ('pipeline', 'aer.adapter_rule_one_qualification_on', 'AER decision adapter: one qualification per row', 'A row whose qualification name is longer than the limit below, or that joins two minimums ("X: minimum ... Y: minimum"), is held.', 'number', '1', 0, 1, 'on/off', 963, 'CF-247 s1778 (Platform Admin 7 Dec 2026 20:44)', 'Entry requirements', 'security.aer_decision_adapter_v1'),
  ('pipeline', 'aer.adapter_qualification_max_chars', 'AER decision adapter: longest qualification name', 'A qualification name longer than this is read as several qualifications joined, and the row is held.', 'number', '90', 20, 300, 'characters', 964, 'CF-247 s1778 (Platform Admin 7 Dec 2026 20:44)', 'Entry requirements', 'security.aer_decision_adapter_v1'),
  ('pipeline', 'aer.adapter_rule_label_on', 'AER decision adapter: the qualification is not a heading or placeholder', 'A row whose qualification is one of the words below, or starts with one of them followed by a space ("Refer to ..."), is held.', 'number', '1', 0, 1, 'on/off', 965, 'CF-247 s1778 (Platform Admin 7 Dec 2026 20:44)', 'Entry requirements', 'security.aer_decision_adapter_v1'),
  ('pipeline', 'aer.adapter_label_words', 'AER decision adapter: headings and placeholders that are not qualifications', 'Compared with the whole qualification name, or its first words, without regard to case.', 'list', '["study", "refer to", "see", "please refer", "n/a", "tba", "tbc"]', null, null, 'words', 966, 'CF-247 s1778 (Platform Admin 7 Dec 2026 20:44)', 'Entry requirements', 'security.aer_decision_adapter_v1'),
  ('pipeline', 'aer.adapter_rule_identity_on', 'AER decision adapter: no two admitted rows share an identity', 'Of rows sharing an identity only the first is admitted; where a row without a level and a row with a level have the same country and qualification, the row with the level is kept.', 'number', '1', 0, 1, 'on/off', 967, 'CF-247 s1778 (Platform Admin 7 Dec 2026 20:44)', 'Entry requirements', 'security.aer_decision_adapter_v1'),
  ('pipeline', 'aer.adapter_rule_plausible_on', 'AER decision adapter: the value is plausible for its scale', 'A value with no scale, a percentage outside the range below, a value above the printed "out of" or "/" maximum or below its share below, or a GPA above the limit below, is held.', 'number', '1', 0, 1, 'on/off', 968, 'CF-247 s1778 (Platform Admin 7 Dec 2026 20:44)', 'Entry requirements', 'security.aer_decision_adapter_v1'),
  ('pipeline', 'aer.adapter_percentage_min', 'AER decision adapter: lowest plausible percentage', 'A percentage minimum below this is held as implausible.', 'number', '30', 0, 100, 'percent', 969, 'CF-247 s1778 (Platform Admin 7 Dec 2026 20:44)', 'Entry requirements', 'security.aer_decision_adapter_v1'),
  ('pipeline', 'aer.adapter_scale_min_share', 'AER decision adapter: lowest plausible share of a printed maximum', 'A value printed with a maximum ("2.6 out of 4", "14/20") below this share of that maximum is held (GPA 1 on a 20 scale fails).', 'number', '0.25', 0, 1, 'share', 970, 'CF-247 s1778 (Platform Admin 7 Dec 2026 20:44)', 'Entry requirements', 'security.aer_decision_adapter_v1'),
  ('pipeline', 'aer.adapter_gpa_max', 'AER decision adapter: highest plausible GPA with no printed maximum', 'A GPA minimum above this, with no printed maximum, is held as implausible.', 'number', '10', 1, 100, 'GPA points', 971, 'CF-247 s1778 (Platform Admin 7 Dec 2026 20:44)', 'Entry requirements', 'security.aer_decision_adapter_v1')
on conflict (toolset_key, key) do nothing;

insert into pipeline.aer_row_rules (rule_key, label, description, kind, on_setting, tuning_settings, hold_reason, reason) values
  ('numeric_value', 'Has a numeric value', 'min_value is not null.', 'numeric_value', 'aer.adapter_rule_numeric_on', '{}', 'no_numeric_value', 'CF-247 s1778 seed (rules applied by hand to CDU, 7 Dec 2026)'),
  ('quote_in_stored_text', 'The quote is in the stored source text', 'The row''s quote, letters and digits only, is found in the newest stored page text (page_text_v1) or PDF table text (pdf_tables) of its source copy.', 'quote_in_stored_text', 'aer.adapter_rule_quote_on', '{}', 'quote_not_in_stored_text', 'CF-247 s1778 seed'),
  ('not_english_rule', 'Not an English-language rule', 'The qualification or grade does not name English as a subject, "full-time equivalent" or "medium of instruction"; "(including English)" on a board line is not an English rule.', 'not_english_rule', 'aer.adapter_rule_english_on', '{}', 'english_rule', 'CF-247 s1778 seed'),
  ('one_qualification', 'One qualification per row', 'The qualification name is no longer than aer.adapter_qualification_max_chars and the row does not join two minimums ("X: minimum ... Y: minimum").', 'one_qualification', 'aer.adapter_rule_one_qualification_on', '{aer.adapter_qualification_max_chars}', 'joined_qualifications', 'CF-247 s1778 seed'),
  ('not_label', 'The qualification is not a heading or placeholder', 'The qualification is not one of aer.adapter_label_words and does not start with one of them followed by a space.', 'not_label', 'aer.adapter_rule_label_on', '{aer.adapter_label_words}', 'label_not_qualification', 'CF-247 s1778 seed'),
  ('one_identity', 'No two admitted rows share an identity', 'Of passing rows sharing a row_hash only the first is admitted; a passing row with no level is held where a passing row with a level has the same country and qualification.', 'one_identity', 'aer.adapter_rule_identity_on', '{}', 'same_identity', 'CF-247 s1778 seed'),
  ('plausible_value', 'The value is plausible for its scale', 'Not a value with no scale; a percentage within aer.adapter_percentage_min to 100; within a printed maximum and at least aer.adapter_scale_min_share of it; a GPA with no printed maximum at most aer.adapter_gpa_max.', 'plausible_value', 'aer.adapter_rule_plausible_on', '{aer.adapter_percentage_min,aer.adapter_scale_min_share,aer.adapter_gpa_max}', 'implausible_value', 'CF-247 s1778 seed')
on conflict (rule_key) do nothing;

-- the registered adapter (configuration): switching it off returns A3 to the Platform Admin only
insert into pipeline.native_intake_modules (module_key, layer, enabled, domains, caller_proc, owner_lane, reason, change_ref)
select 'native-l4-aer-decision-adapter', 'l4', true, array['l4_decision', 'aer_decision'], 'security.aer_decision_adapter_v1(uuid)', 'S2-Build',
       'AER decision adapter: decides pending provider entry-matrix items by the row rules (Platform Admin 7 Dec 2026 20:44, COORD-20261207-407)', 'CF-247 s1778'
 where not exists (select 1 from pipeline.native_intake_modules where module_key = 'native-l4-aer-decision-adapter');

create or replace function security.aer_decision_adapter_caller_v1()
returns boolean
language plpgsql
stable
security definer
set search_path to ''
as $function$
-- s1778: true only when this decision comes, with no API claims and as the system automation account, through security.gdam_l4_decision_admit_v1 called by a
-- registered, enabled native Layer 4 module whose domains include aer_decision (pipeline.native_intake_modules)
declare v_ctx text; l text[]; v_i int; v_from int; v_caller text;
begin
  if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then return false; end if;
  if auth.uid() is distinct from security.system_actor_id() then return false; end if;
  get diagnostics v_ctx = pg_context;
  l := string_to_array(v_ctx, E'\n');
  for v_i in 1 .. coalesce(array_length(l, 1), 0) loop
    if l[v_i] like 'PL/pgSQL function security.gdam_l4_decision_admit_v1(uuid,text,text,jsonb,jsonb) line % at %' then v_from := v_i; exit; end if;
  end loop;
  if v_from is null then return false; end if;
  v_caller := security.native_caller_frame_v1(array_to_string(l[v_from:], E'\n'), 'security.gdam_l4_decision_admit_v1(uuid,text,text,jsonb,jsonb)'::regprocedure);
  return exists (select 1 from pipeline.native_intake_modules m where m.layer = 'l4' and m.enabled and 'aer_decision' = any (m.domains) and m.caller_proc = v_caller);
end $function$;
revoke all on function security.aer_decision_adapter_caller_v1() from public, anon, authenticated, service_role;

-- A3 into configuration
do $p$
declare d text := pg_get_functiondef('security.layer4_review_decide_impl(uuid,text,text,jsonb)'::regprocedure); k int;
  o text := $o$    if v_rank<6 then raise exception 'Platform Admin role required: AER items are admitted or rejected by the Platform Admin (decision A3)' using errcode='42501'; end if;$o$;
  n text := $n$    -- s1778 (Platform Admin 7 Dec 2026 20:44): A3 is configuration: the Platform Admin, or a registered, enabled AER decision adapter (pipeline.native_intake_modules,
    -- domain aer_decision) proved from the call stack through security.gdam_l4_decision_admit_v1 (security.aer_decision_adapter_caller_v1)
    if v_rank<6 and not security.aer_decision_adapter_caller_v1() then raise exception 'Platform Admin role required: AER items are admitted or rejected by the Platform Admin or a registered AER decision adapter (decision A3)' using errcode='42501'; end if;$n$;
begin
  k := (length(d) - length(replace(d, o, ''))) / length(o);
  if k <> 1 then raise exception 's1778: A3 anchor found % times', k; end if;
  execute replace(d, o, n);
end $p$;

create or replace function security.aer_decision_adapter_v1(p_item uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'pg_catalog', 'pg_temp'
as $function$
-- s1778: decide one pending provider entry-matrix item by the row rules (pipeline.aer_row_rules and their settings). Rows that pass every rule that is on are
-- admitted; the rest are held (Approve except). Every row failing, a refusal by the engine's own checks (D-R3 gate, completeness, D4, newer item, lock), or an
-- item the rules do not cover, leaves the item pending for a person. The outcome is kept in pipeline.aer_adapter_decisions.
declare v_item pipeline.layer4_review_items%rowtype; v_run pipeline.entry_matrix_runs%rowtype; v_src pipeline.entry_matrix_sources%rowtype;
        v_text text; v_rows jsonb; v_held jsonb; v_pass int; v_wait int; v_reasons jsonb; v_action text; v_final jsonb; v_reason text; r jsonb;
        v_sys uuid; v_prev text; v_err text; v_out text;
        v_on_num boolean := security.pipeline_num_v1('aer.adapter_rule_numeric_on', 1) >= 1;
        v_on_quote boolean := security.pipeline_num_v1('aer.adapter_rule_quote_on', 1) >= 1;
        v_on_eng boolean := security.pipeline_num_v1('aer.adapter_rule_english_on', 1) >= 1;
        v_on_one boolean := security.pipeline_num_v1('aer.adapter_rule_one_qualification_on', 1) >= 1;
        v_max_chars int := security.pipeline_num_v1('aer.adapter_qualification_max_chars', 90)::int;
        v_on_label boolean := security.pipeline_num_v1('aer.adapter_rule_label_on', 1) >= 1;
        v_words text[] := (select array_agg(lower(btrim(w))) from unnest(security.pipeline_list_v1('aer.adapter_label_words', '["study", "refer to"]'::jsonb)) w where btrim(w) <> '');
        v_on_id boolean := security.pipeline_num_v1('aer.adapter_rule_identity_on', 1) >= 1;
        v_on_pl boolean := security.pipeline_num_v1('aer.adapter_rule_plausible_on', 1) >= 1;
        v_pct_min numeric := security.pipeline_num_v1('aer.adapter_percentage_min', 30);
        v_share numeric := security.pipeline_num_v1('aer.adapter_scale_min_share', 0.25);
        v_gpa_max numeric := security.pipeline_num_v1('aer.adapter_gpa_max', 10);
        v_rules jsonb;
begin
  if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then
    raise exception 'NATIVE_REFUSED: the AER decision adapter never runs through the API' using errcode = '42501';
  end if;
  select * into v_item from pipeline.layer4_review_items where id = p_item;
  if v_item.id is null then raise exception 'review item not found'; end if;
  v_rules := jsonb_build_object('numeric', v_on_num, 'quote', v_on_quote, 'english', v_on_eng, 'one_qualification', v_on_one, 'max_chars', v_max_chars, 'label', v_on_label,
                                'label_words', to_jsonb(v_words), 'identity', v_on_id, 'plausible', v_on_pl, 'percentage_min', v_pct_min, 'share', v_share, 'gpa_max', v_gpa_max,
                                'rules_version', (select jsonb_object_agg(rule_key, version) from pipeline.aer_row_rules));
  if v_item.status <> 'pending' then
    insert into pipeline.aer_adapter_decisions (review_item_id, provider_id, field_code, outcome, error, rules) values (v_item.id, v_item.entity_id, v_item.field_code, 'not_pending', v_item.status, v_rules);
    return jsonb_build_object('item', v_item.id, 'outcome', 'not_pending', 'status', v_item.status);
  end if;
  if v_item.field_code not in ('entry_matrix_first_run', 'entry_matrix_change') then
    insert into pipeline.aer_adapter_decisions (review_item_id, provider_id, field_code, outcome, rules) values (v_item.id, v_item.entity_id, v_item.field_code, 'left_kind_not_covered', v_rules);
    return jsonb_build_object('item', v_item.id, 'outcome', 'left_kind_not_covered', 'kind', v_item.field_code);
  end if;
  select * into v_run from pipeline.entry_matrix_runs where review_item_id = v_item.id;
  if v_run.id is null then
    insert into pipeline.aer_adapter_decisions (review_item_id, provider_id, field_code, outcome, rules) values (v_item.id, v_item.entity_id, v_item.field_code, 'left_no_run', v_rules);
    return jsonb_build_object('item', v_item.id, 'outcome', 'left_no_run');
  end if;
  select * into v_src from pipeline.entry_matrix_sources where id = v_run.source_id;
  -- the newest stored text of the source copy: page text, else the PDF table text (letters and digits only, lower case)
  select lower(regexp_replace(t.txt, '[^[:alnum:]]', '', 'g')) into v_text
    from (select coalesce(nullif(x.output->>'text', ''), nullif(x.output->'pdf'->>'text', '')) txt
            from pipeline.reader_job_item_results x
           where x.evidence_id = v_src.evidence_id and x.route in ('page_text_v1', 'pdf_tables') and x.status = 'ok'
             and coalesce(nullif(x.output->>'text', ''), nullif(x.output->'pdf'->>'text', '')) is not null
           order by x.recorded_at desc nulls last limit 1) t;

  with base as (
    select m.id, m.row_hash, m.country_code, lower(btrim(coalesce(m.qualification_name, ''))) qn, nullif(btrim(coalesce(m.level_label, '')), '') lvl, m.min_value, m.grade_scale,
           coalesce(m.qualification_name, '') q, coalesce(m.min_grade, '') g, coalesce(m.quote, '') qt, regexp_replace(lower(coalesce(m.quote, '')), '[^[:alnum:]]', '', 'g') nq,
           nullif(substring(coalesce(m.min_grade, '') from '(?i)(?:out of|/)\s*([0-9]+(?:\.[0-9]+)?)'), '')::numeric mx,
           coalesce(m.provenance ? 'reread_missing_country', false) kept
      from catalogue.provider_entry_matrix m where m.run_id = v_run.id and m.status = 'proposed'),
  ev as (
    select b.*, array_remove(array[
      -- an earlier reading's proposal kept for a country this reading did not give (s1776, s1777) is not part of this reading: a person decides it
      case when b.kept then 'kept_earlier_reading' end,
      case when v_on_num and b.min_value is null then 'no_numeric_value' end,
      -- the quote whole, or (a table reader's line, "Label: cell | Label: cell") every cell, with or without its column label, is in the stored text
      case when v_on_quote and not (v_text is not null and length(b.nq) > 0 and (strpos(v_text, b.nq) > 0
             or (b.qt like '%|%' and exists (select 1 from unnest(string_to_array(b.qt, '|')) sg where length(regexp_replace(lower(sg), '[^[:alnum:]]', '', 'g')) > 0)
                 and not exists (select 1 from unnest(string_to_array(b.qt, '|')) sg
                                  where length(regexp_replace(lower(sg), '[^[:alnum:]]', '', 'g')) > 0
                                    and strpos(v_text, regexp_replace(lower(sg), '[^[:alnum:]]', '', 'g')) = 0
                                    and strpos(v_text, regexp_replace(lower(regexp_replace(sg, '^\s*[^:]{1,80}:\s+', '')), '[^[:alnum:]]', '', 'g')) = 0
                                    or length(regexp_replace(lower(regexp_replace(sg, '^\s*[^:]{1,80}:\s+', '')), '[^[:alnum:]]', '', 'g')) = 0
                                       and strpos(v_text, regexp_replace(lower(sg), '[^[:alnum:]]', '', 'g')) = 0)))) then 'quote_not_in_stored_text' end,
      case when v_on_eng and (regexp_replace(b.q || ' ' || b.g, '\(\s*including\s+english\s*\)', '', 'gi') ~* '\menglish\M'
                              or (b.q || ' ' || b.g) ~* '(full[- ]time equivalent|medium of instruction)') then 'english_rule' end,
      case when v_on_one and (length(b.q) > v_max_chars or (b.q || ' ' || b.g) ~* ':\s*min(imum)?\M.*:\s*min(imum)?\M') then 'joined_qualifications' end,
      case when v_on_label and (b.qn = '' or exists (select 1 from unnest(coalesce(v_words, '{}'::text[])) w where b.qn = w or b.qn like w || ' %')) then 'label_not_qualification' end,
      case when v_on_pl and b.min_value is not null and (
             coalesce(b.grade_scale, 'none') = 'none'
          or (b.grade_scale = 'percentage' and (b.min_value < v_pct_min or b.min_value > 100))
          or (b.mx is not null and b.mx > 0 and (b.min_value > b.mx or b.min_value < b.mx * v_share))
          or (b.mx is null and b.grade_scale = 'gpa' and b.min_value > v_gpa_max)) then 'implausible_value' end], null) why
      from base b),
  idn as (
    select e.*,
      case when v_on_id and cardinality(e.why) = 0 and (
             exists (select 1 from ev o where cardinality(o.why) = 0 and o.row_hash = e.row_hash and o.id < e.id)
          or (e.lvl is null and exists (select 1 from ev o where cardinality(o.why) = 0 and o.lvl is not null and o.country_code = e.country_code and o.qn = e.qn)))
        then array['same_identity'] else e.why end why2
      from ev e)
  select jsonb_agg(jsonb_build_object('id', id, 'why', to_jsonb(why2)) order by id) filter (where cardinality(why2) > 0),
         count(*) filter (where cardinality(why2) = 0), count(*)
    into v_held, v_pass, v_wait from idn;
  v_held := coalesce(v_held, '[]'::jsonb);
  select coalesce(jsonb_object_agg(k, n), '{}'::jsonb) into v_reasons
    from (select w k, count(*) n from jsonb_array_elements(v_held) h cross join lateral jsonb_array_elements_text(h->'why') w group by 1) z;

  if v_wait = 0 or v_pass = 0 then
    v_out := case when v_wait = 0 then 'left_no_waiting_rows' else 'left_every_row_held' end;
    insert into pipeline.aer_adapter_decisions (review_item_id, provider_id, run_id, field_code, rows_waiting, rows_admitted, rows_held, held_reasons, held_rows, outcome, rules)
    values (v_item.id, v_item.entity_id, v_run.id, v_item.field_code, v_wait, 0, jsonb_array_length(v_held), v_reasons, v_held, v_out, v_rules);
    return jsonb_build_object('item', v_item.id, 'outcome', v_out, 'waiting', v_wait, 'held', jsonb_array_length(v_held), 'held_reasons', v_reasons);
  end if;

  v_action := case when jsonb_array_length(v_held) = 0 then 'approve' else 'edit_and_approve' end;
  v_final := case when v_action = 'approve' then null
                  else jsonb_build_object('mode', 'approve_except', 'exclude_row_ids', (select jsonb_agg(h->'id') from jsonb_array_elements(v_held) h), 'reviewer', 'aer-decision-adapter') end;
  v_reason := format('AER decision adapter (Platform Admin 7 Dec 2026 20:44): %s row(s) pass every rule that is on; %s held (%s)', v_pass, jsonb_array_length(v_held),
                     coalesce((select string_agg(k || ' ' || v, ', ' order by k) from jsonb_each_text(v_reasons) e(k, v)), 'none'));
  v_sys := security.system_actor_id();
  if v_sys is null then raise exception 'NATIVE_REFUSED: the system automation account is not available' using errcode = '42501'; end if;
  v_prev := nullif(current_setting('request.jwt.claim.sub', true), '');
  if v_prev is not null and v_prev <> v_sys::text then raise exception 'NATIVE_REFUSED: another session actor is set' using errcode = '42501'; end if;
  begin
    perform set_config('request.jwt.claim.sub', v_sys::text, true);
    r := security.gdam_l4_decision_admit_v1(v_item.id, v_action, v_reason, v_final, jsonb_build_object('rule', 'aer-decision-adapter', 'held_reasons', v_reasons));  -- one line: the governed adapter reads this frame
    perform set_config('request.jwt.claim.sub', coalesce(v_prev, ''), true);
    v_out := 'decided';
  exception when others then
    perform set_config('request.jwt.claim.sub', coalesce(v_prev, ''), true);
    v_err := left(sqlerrm, 500); v_out := 'left_engine_refused';
  end;
  insert into pipeline.aer_adapter_decisions (review_item_id, provider_id, run_id, field_code, rows_waiting, rows_admitted, rows_held, held_reasons, held_rows, outcome, action, decision, error, rules)
  values (v_item.id, v_item.entity_id, v_run.id, v_item.field_code, v_wait, case when v_out = 'decided' then v_pass else 0 end, jsonb_array_length(v_held), v_reasons, v_held,
          v_out, v_action, r, v_err, v_rules);
  return jsonb_build_object('item', v_item.id, 'outcome', v_out, 'action', v_action, 'waiting', v_wait, 'admitted', case when v_out = 'decided' then v_pass else 0 end,
                            'held', jsonb_array_length(v_held), 'held_reasons', v_reasons, 'error', v_err, 'status', r->>'status');
end $function$;
revoke all on function security.aer_decision_adapter_v1(uuid) from public, anon, authenticated, service_role;
comment on function security.aer_decision_adapter_v1(uuid) is 'CF-247 s1778: the registered AER decision adapter (native Layer 4 module native-l4-aer-decision-adapter): decides one pending provider entry-matrix item by the row rules, as Approve except; never through the API.';

create or replace function security.aer_decision_adapter_run_v1(p_limit int default null)
returns jsonb
language plpgsql
security definer
set search_path to 'pg_catalog', 'pg_temp'
as $function$
-- s1778: the adapter over the pending AER items, oldest first, at most p_limit (default: the setting aer.adapter_batch_items). One item's failure never stops the rest.
declare x record; r jsonb; v_out jsonb := '[]'::jsonb;
        v_max int := coalesce(p_limit, security.pipeline_num_v1('aer.adapter_batch_items', 200)::int);
begin
  if nullif(current_setting('request.jwt.claims', true), '') is not null then raise exception 'NATIVE_REFUSED: never through the API' using errcode = '42501'; end if;
  for x in select i.id from pipeline.layer4_review_items i
            where i.status = 'pending' and i.field_code = any (security.aer_review_kinds_v1())
            order by i.created_at, i.id limit v_max loop
    begin
      r := security.aer_decision_adapter_v1(x.id);
    exception when others then
      r := jsonb_build_object('item', x.id, 'outcome', 'error', 'error', left(sqlerrm, 300));
    end;
    v_out := v_out || jsonb_build_array(r);
  end loop;
  return jsonb_build_object('items', jsonb_array_length(v_out),
    'outcomes', (select coalesce(jsonb_object_agg(k, n), '{}'::jsonb) from (select o->>'outcome' k, count(*) n from jsonb_array_elements(v_out) o group by 1) z),
    'results', v_out);
end $function$;
revoke all on function security.aer_decision_adapter_run_v1(int) from public, anon, authenticated, service_role;
comment on function security.aer_decision_adapter_run_v1(int) is 'CF-247 s1778: runs the AER decision adapter over the pending AER items (oldest first), each item on its own; never through the API.';

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by) values
  ('pipeline', 'aer.adapter_batch_items', 'AER decision adapter: items per run', 'The most pending AER items one adapter run decides.', 'number', '200', 1, 2000, 'items', 972, 'CF-247 s1778 (Platform Admin 7 Dec 2026 20:44)', 'Entry requirements', 'security.aer_decision_adapter_run_v1')
on conflict (toolset_key, key) do nothing;
