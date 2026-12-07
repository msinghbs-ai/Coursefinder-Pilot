-- CF-247 s1801 (S2-Build, 8 Dec 2026; COORD-20261208-420, -422, -423; Platform Admin 8 Dec 2026 06:36 AEDT: "We need to remove any hard coded rules from
--   engine and make it the reader settings and rules. Please make this happen asap."): the reader's vocabularies leave code and become reader rules.
--   1. pipeline.reader_rules (new): one active value per (scope, provider, field, rule_key); scope global (provider null) or provider. A retired value is kept
--      (state retired, retired_at), never deleted. pipeline.reader_rule_keys (new) names each key: label, help, unit, used_by, the kind of value and, for a
--      choice, the values the setter accepts.
--   2. security.reader_rule_v1(provider, field, key, default): the provider row, else the active mapping's rules block (mapping->'rules'->field->key, counted
--      as a provider row, GOLD1), else the global row, else the default.
--   3. security.reader_rule_set_v1(scope, provider, field, key, value, reason): the Platform Admin (or a direct database session); the value is checked against
--      its key; logged in pipeline.admin_control_events (area reader_rules: before, after, reason, reverse). A null value retires a provider row. Global values
--      also show on Settings › Toolsets & limits › Reader rules (toolset reader_rules), where a change there is checked and applied the same way.
--   4. The proof functions read every vocabulary from the rules (R1-R10, E1-E5); the schedule route order (R11) is read by fee-schedule-etl; the AER Layer 4
--      decider (R12) is read by layer4_review_decide_impl. The seeded values equal today's, so nothing changes at deploy.
--   STAYS FIXED (cannot be switched off): the retained hash, the official binding, the international view, the quote on the stored page, the value inside the
--   quote, the level band. Rules only widen or narrow the vocabulary.
--   R10 fees.on_filled, intakes.on_filled and english.on_filled accept only 'hold' (COORD-20261208-423 (3)): the supersede write is its own change when the
--   Platform Admin says yes. english.band_detail accepts only 'lowest_only' and english.sources only 'course_page' (today's only reading paths).
--   R9 intakes.calendar_sources: approved_decision (an approved calendar_qualify_decisions row, today) or rule_qualified (a decision the calendar-qualify rule
--   passed: verdict approved, or held only because it added no new value (reason adds_no_new_value)); never a withdrawn decision.
--   R5 year sources: quote (the year printed in the quote), url_path (the year as a whole path segment of the page address: "/2027/", "/2027?" or a trailing
--   "/2027", today's English check), page_heading (the year in the first reader.page_heading_chars characters of the stored page text), calendar_edition (an
--   approved calendar of that year for the provider). Every source is stored and hashed with the row's evidence; the batch records which one proved the year.
--   No consumer API object is touched (G3).
-- Replaces: security.d74_fee_proofs_v1 (98685c67…), security.d74_intake_proofs_v1 (137251f9…), security.d74_english_proofs_v1 (ba95d9ff…),
--   security.d74_rule_b_v1 (560a9fb7…), security.d74_domestic_course_url_v1 (b946f209…): the same checks, with every vocabulary read from the reader rules;
--   security.d74_fee_batch_v1 (a3320a3c…) and security.d74_intake_batch_v1 (3dc33afe…): one exact replacement each, recording the year source;
--   security.layer4_review_decide_impl (b66f5f99…): one exact replacement of the A3 line (R12).
-- Retires: nothing.
-- New: tables pipeline.reader_rule_keys and pipeline.reader_rules; functions security.reader_rule_v1, security.reader_rule_check_v1,
--   security.reader_rule_apply_v1, security.reader_rule_set_v1, security.reader_rule_regex_v1, security.reader_rule_screen_tg_v1,
--   security.d74_domestic_course_url_v2, security.d74_year_source_v1, security.d74_year_source_evidence_v1, public.svc_reader_rule_v1,
--   public.admin_reader_rules_v1; toolset reader_rules with one setting per shown key; setting pipeline reader.page_heading_chars. Not a scheduled job
--   (G1: no catalogue row). Nothing dropped or deleted.

do $pre$ begin
  if md5(pg_get_functiondef('security.d74_fee_proofs_v1(uuid,uuid,integer)'::regprocedure)) not like '98685c67%' then raise exception 's1801 pre-check: d74_fee_proofs_v1'; end if;
  if md5(pg_get_functiondef('security.d74_intake_proofs_v1(uuid,uuid,integer)'::regprocedure)) not like '137251f9%' then raise exception 's1801 pre-check: d74_intake_proofs_v1'; end if;
  if md5(pg_get_functiondef('security.d74_english_proofs_v1(uuid,uuid,integer)'::regprocedure)) not like 'ba95d9ff%' then raise exception 's1801 pre-check: d74_english_proofs_v1'; end if;
  if md5(pg_get_functiondef('security.d74_rule_b_v1(uuid,integer,text,text,text,date)'::regprocedure)) not like '560a9fb7%' then raise exception 's1801 pre-check: d74_rule_b_v1'; end if;
  if md5(pg_get_functiondef('security.d74_domestic_course_url_v1(text)'::regprocedure)) not like 'b946f209%' then raise exception 's1801 pre-check: d74_domestic_course_url_v1'; end if;
  if md5(pg_get_functiondef('security.d74_fee_batch_v1(uuid,uuid,integer,integer)'::regprocedure)) not like 'a3320a3c%' then raise exception 's1801 pre-check: d74_fee_batch_v1'; end if;
  if md5(pg_get_functiondef('security.d74_intake_batch_v1(uuid,uuid,integer,integer)'::regprocedure)) not like '3dc33afe%' then raise exception 's1801 pre-check: d74_intake_batch_v1'; end if;
  if md5(pg_get_functiondef('security.layer4_review_decide_impl(uuid,text,text,jsonb)'::regprocedure)) not like 'b66f5f99%' then raise exception 's1801 pre-check: layer4_review_decide_impl'; end if;
end $pre$;

-- 1. the rules, as data
create table if not exists pipeline.reader_rule_keys (
  field text not null check (field in ('fees', 'intakes', 'english', 'aer', 'all')),
  rule_key text not null,
  label text not null,
  help text not null,
  value_kind text not null check (value_kind in ('text_list', 'regex_list', 'pattern_list', 'enum', 'enum_list', 'number_pair', 'campus_map')),
  allowed jsonb,
  min_items int not null default 0,
  unit text not null,
  used_by text not null,
  shown boolean not null default true,
  sort int not null default 0,
  change_ref text not null,
  created_at timestamptz not null default now(),
  primary key (field, rule_key)
);
comment on table pipeline.reader_rule_keys is 'CF-247 s1801 (Platform Admin 8 Dec 2026 06:36): every reader rule key: what it governs (label, help, unit, used_by), the kind of value, and for a choice the values the setter accepts. Values are in pipeline.reader_rules.';
alter table pipeline.reader_rule_keys enable row level security;
revoke all on pipeline.reader_rule_keys from anon, authenticated;

create table if not exists pipeline.reader_rules (
  id bigint generated always as identity primary key,
  scope text not null check (scope in ('global', 'provider')),
  provider_id uuid,
  field text not null,
  rule_key text not null,
  value jsonb not null,
  state text not null default 'active' check (state in ('active', 'retired')),
  reason text not null,
  created_by uuid,
  created_at timestamptz not null default now(),
  retired_at timestamptz,
  constraint reader_rules_scope_provider check ((scope = 'global' and provider_id is null) or (scope = 'provider' and provider_id is not null)),
  constraint reader_rules_key_fk foreign key (field, rule_key) references pipeline.reader_rule_keys (field, rule_key)
);
comment on table pipeline.reader_rules is 'CF-247 s1801 (Platform Admin 8 Dec 2026 06:36): the reader''s vocabularies as rules: one active value per scope, provider, field and key (global, or a provider''s own); retired values are kept. Read with security.reader_rule_v1, written with security.reader_rule_set_v1 (logged in admin_control_events, area reader_rules).';
create unique index if not exists reader_rules_one_active on pipeline.reader_rules (scope, coalesce(provider_id, '00000000-0000-0000-0000-000000000000'::uuid), field, rule_key) where state = 'active';
create index if not exists reader_rules_provider_idx on pipeline.reader_rules (provider_id, field, rule_key) where state = 'active';
alter table pipeline.reader_rules enable row level security;
revoke all on pipeline.reader_rules from anon, authenticated;

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('fees', 'allowed_periods', 'Fee periods accepted', 'The fee period the reader gives (fee.period or fee_period) must be one of these, exactly as written, or the row is held FEE_BASIS_UNPROVED.', 'text_list', null, 1, 'periods', 'security.d74_fee_proofs_v1', true, 10, 'R1'),
  ('fees', 'basis_patterns', 'Fee basis wording', 'The fee quote must contain one of these as whole words (regular expression fragments, case ignored; [[:space:]]+ for a space), or the row is held FEE_BASIS_UNPROVED.', 'regex_list', null, 1, 'patterns', 'security.d74_fee_proofs_v1', true, 11, 'R2'),
  ('fees', 'aud_markers', 'Australian dollar markers', 'The amount must follow one of these in the quote (regular expression fragments, case ignored), or the row is held AUD_VALUE_NOT_IN_QUOTE.', 'regex_list', null, 1, 'patterns', 'security.d74_fee_proofs_v1', true, 12, 'R3'),
  ('fees', 'foreign_currency_codes', 'Foreign currency codes', 'A quote naming any of these currency codes is held AUD_VALUE_NOT_IN_QUOTE.', 'text_list', null, 0, 'codes', 'security.d74_fee_proofs_v1', true, 13, 'R4'),
  ('fees', 'year_sources', 'Where a fee''s year may be proved', 'In order: quote, url_path, page_heading, calendar_edition. The year must be in one of these stored sources, or the row is held TARGET_YEAR_UNPROVED; the batch records which proved it.', 'enum_list', '["quote", "url_path", "page_heading", "calendar_edition"]', 1, 'sources', 'security.d74_fee_proofs_v1, security.d74_year_source_v1', true, 14, 'R5'),
  ('fees', 'on_filled', 'A fee already filled', 'hold: a course with an active international fee for the year is held FIELD_ALREADY_FILLED. Superseding needs its own change (Platform Admin).', 'enum', '["hold"]', 0, 'choice', 'security.d74_fee_proofs_v1', true, 15, 'R10'),
  ('fees', 'schedule_routes', 'Fee schedule read routes, in order', 'The routes fee-schedule-etl tries for a registered schedule: direct (a plain read), stored_capture (a stored copy named in the request), firecrawl (an HTML schedule whose site refused the direct read, through the spend gate).', 'enum_list', '["direct", "stored_capture", "firecrawl"]', 1, 'routes', 'fee-schedule-etl', true, 16, 'R11'),
  ('intakes', 'year_sources', 'Where an intake''s year may be proved', 'quote: the dated start must be printed with its year. Another source (url_path, page_heading, calendar_edition) lets a start printed with day and month only pass when that source proves the year.', 'enum_list', '["quote", "url_path", "page_heading", "calendar_edition"]', 1, 'sources', 'security.d74_intake_proofs_v1, security.d74_year_source_v1', true, 20, 'R5'),
  ('intakes', 'date_formats', 'Printed date formats', 'A dated start must appear in its quote in one of these formats (PostgreSQL to_char patterns), or the row is held DATE_NOT_IN_QUOTE.', 'text_list', null, 1, 'formats', 'security.d74_intake_proofs_v1', true, 21, 'R7'),
  ('intakes', 'campus_aliases', 'Campus names as printed', 'A provider''s own map of a printed campus name (lower case) to its campus id, beside the exact name and the words after "University - ". Set per provider.', 'campus_map', null, 0, 'names', 'security.d74_intake_proofs_v1', false, 22, 'R8'),
  ('intakes', 'calendar_sources', 'Calendars Rule B may use', 'approved_decision: an approved calendar decision; rule_qualified: also one held only because it added no new value.', 'enum_list', '["approved_decision", "rule_qualified"]', 1, 'sources', 'security.d74_rule_b_v1', true, 23, 'R9'),
  ('intakes', 'on_filled', 'An intake already filled', 'hold: a course with an active dated intake for the year is held FIELD_ALREADY_FILLED. Superseding needs its own change (Platform Admin).', 'enum', '["hold"]', 0, 'choice', 'security.d74_intake_proofs_v1', true, 24, 'R10'),
  ('english', 'year_sources', 'Where an English page''s year may be proved', 'The reporting year must be in one of these stored sources, or the row is held REPORTING_YEAR_PAGE_UNPROVED.', 'enum_list', '["quote", "url_path", "page_heading", "calendar_edition"]', 1, 'sources', 'security.d74_english_proofs_v1, security.d74_year_source_v1', true, 30, 'E1'),
  ('english', 'on_filled', 'An English requirement already filled', 'hold: a course with an active English requirement is held FIELD_ALREADY_FILLED. Superseding needs its own change (Platform Admin).', 'enum', '["hold"]', 0, 'choice', 'security.d74_english_proofs_v1', true, 31, 'E2'),
  ('english', 'tests', 'English tests named', 'A reader quote must name one of these tests as a whole word.', 'text_list', null, 1, 'tests', 'security.d74_english_proofs_v1', true, 32, 'E3'),
  ('english', 'band_detail', 'Band detail read', 'lowest_only: the overall score and the lowest band.', 'enum', '["lowest_only"]', 0, 'choice', 'security.d74_english_proofs_v1', true, 33, 'E3'),
  ('english', 'quote_len', 'English quote length', 'Shortest and longest English quote accepted, in characters; outside it the row is held IELTS_QUOTE_OUTSIDE_NATIVE_RANGE.', 'number_pair', null, 2, 'characters', 'security.d74_english_proofs_v1', true, 34, 'E4'),
  ('english', 'overall_range', 'Overall score range', 'Lowest and highest overall score accepted; outside it (or a lowest band outside lowest to overall) the row is held IELTS_BAND_OUT_OF_RANGE.', 'number_pair', null, 2, 'band score', 'security.d74_english_proofs_v1', true, 35, 'E4'),
  ('english', 'exclude_patterns', 'Pathway and non-academic wording', 'A quote containing one of these as whole words (regular expression fragments, case ignored) is held IELTS_PATHWAY_OR_NON_ACADEMIC.', 'regex_list', null, 0, 'patterns', 'security.d74_english_proofs_v1', true, 36, 'E4'),
  ('english', 'non_academic_patterns', 'Non-academic test wording', 'A reader quote containing one of these as whole words is held IELTS_OVERALL_UNPROVED.', 'regex_list', null, 0, 'patterns', 'security.d74_english_proofs_v1', true, 37, 'E4'),
  ('english', 'overall_patterns', 'Overall score wording', 'A reader quote must state the overall score in one of these forms ({n} is the score); otherwise IELTS_OVERALL_UNPROVED.', 'pattern_list', null, 1, 'patterns', 'security.d74_english_proofs_v1', true, 38, 'E4'),
  ('english', 'minimum_patterns', 'Lowest band wording', 'A reader quote must state the lowest band in one of these forms ({n} is the band); otherwise IELTS_COMPONENT_MINIMUM_UNPROVED.', 'pattern_list', null, 1, 'patterns', 'security.d74_english_proofs_v1', true, 39, 'E4'),
  ('english', 'sources', 'English reading sources', 'course_page: the course page''s named block or its reader fields.', 'enum_list', '["course_page"]', 1, 'sources', 'security.d74_english_proofs_v1', true, 40, 'E5'),
  ('all', 'domestic_view_patterns', 'Domestic page addresses', 'A page address (without its fragment) matching one of these (regular expressions, case ignored) is a domestic view: DOMESTIC_VIEW_SELECTED.', 'regex_list', null, 0, 'patterns', 'security.d74_domestic_course_url_v1, security.d74_domestic_course_url_v2', true, 50, 'R6'),
  ('aer', 'layer4_decider', 'Who may decide AER Layer 4 items', 'platform_admin: only the Platform Admin; native_rules: also a registered, enabled AER decision adapter (s1778).', 'enum', '["platform_admin", "native_rules"]', 0, 'choice', 'security.layer4_review_decide_impl', true, 60, 'R12')
on conflict (field, rule_key) do nothing;

-- seed = today's values exactly (no behaviour change at deploy)
insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason)
select 'global', null, s.field, s.rule_key, s.value, 'CF-247 s1801 seed: today''s value (Platform Admin 8 Dec 2026 06:36)'
  from (values
    ('fees', 'allowed_periods', '["year", "annual"]'::jsonb),
    ('fees', 'basis_patterns', '["annual", "per[[:space:]]+year", "per[[:space:]]+eftsl"]'::jsonb),
    ('fees', 'aud_markers', '["\\mAUD\\M[[:space:]]*[$]?[[:space:]]*", "\\mA[$][[:space:]]*", "(?<![[:alpha:]])[$][[:space:]]*"]'::jsonb),
    ('fees', 'foreign_currency_codes', '["USD", "NZD", "CAD", "SGD", "EUR", "GBP"]'::jsonb),
    ('fees', 'year_sources', '["quote"]'::jsonb),
    ('fees', 'on_filled', '"hold"'::jsonb),
    ('fees', 'schedule_routes', '["direct", "stored_capture", "firecrawl"]'::jsonb),
    ('intakes', 'year_sources', '["quote"]'::jsonb),
    ('intakes', 'date_formats', '["FMDD FMMonth YYYY", "DD FMMonth YYYY", "FMMonth FMDD, YYYY", "FMDD Mon YYYY", "DD Mon YYYY"]'::jsonb),
    ('intakes', 'campus_aliases', '{}'::jsonb),
    ('intakes', 'calendar_sources', '["approved_decision"]'::jsonb),
    ('intakes', 'on_filled', '"hold"'::jsonb),
    ('english', 'year_sources', '["url_path"]'::jsonb),
    ('english', 'on_filled', '"hold"'::jsonb),
    ('english', 'tests', '["IELTS"]'::jsonb),
    ('english', 'band_detail', '"lowest_only"'::jsonb),
    ('english', 'quote_len', '[8, 400]'::jsonb),
    ('english', 'overall_range', '[4, 9]'::jsonb),
    ('english', 'exclude_patterns', '["ielts general training", "english pathway", "foundation pathway", "english language course"]'::jsonb),
    ('english', 'non_academic_patterns', '["general training"]'::jsonb),
    ('english', 'overall_patterns', '["overall[[:space:]]+(score[[:space:]]+)?(of[[:space:]]+)?{n}(?![.0-9])", "(^|[^.0-9]){n}[[:space:]]+overall\\M"]'::jsonb),
    ('english', 'minimum_patterns', '["no[[:space:]]+band([[:space:]]+score)?[[:space:]]+below[[:space:]]+{n}(?![.0-9])", "minimum[[:space:]]+(score[[:space:]]+)?(of[[:space:]]+)?{n}[[:space:]]+in[[:space:]]+each"]'::jsonb),
    ('english', 'sources', '["course_page"]'::jsonb),
    ('all', 'domestic_view_patterns', '["[?&]studentType=(dom|domestic)(&|$)"]'::jsonb),
    ('aer', 'layer4_decider', '"native_rules"'::jsonb)
  ) s(field, rule_key, value)
 where not exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = s.field and r.rule_key = s.rule_key and r.state = 'active');

-- G2: the one tuning value the new year source needs
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by) values
  ('pipeline', 'reader.page_heading_chars', 'Reader rules: page heading length', 'A year printed in this many first characters of the stored page text counts as the page heading (year source page_heading).', 'number', '300', 50, 2000, 'characters', 980, 'CF-247 s1801 (Platform Admin 8 Dec 2026 06:36)', 'Reader rules', 'security.d74_year_source_v1')
on conflict (toolset_key, key) do nothing;

-- 2. the reader
create or replace function security.reader_rule_v1(p_provider uuid, p_field text, p_key text, p_default jsonb default null)
returns jsonb
language sql
stable
security definer
set search_path to ''
as $function$
  -- s1801: the provider row, else the active mapping's rules block (mapping->'rules'->field->key, a provider row; GOLD1), else the global row, else the default
  select coalesce(
    (select r.value from pipeline.reader_rules r
      where r.scope = 'provider' and r.provider_id = p_provider and r.field = p_field and r.rule_key = p_key and r.state = 'active'),
    (select m.mapping -> 'rules' -> p_field -> p_key
       from (select security.d74_active_mapping_v1(p_provider, x.module) mapping, x.o
               from unnest(case p_field when 'all' then array['fees', 'intakes', 'english'] else array[p_field] end) with ordinality x(module, o)
              where p_provider is not null and p_field in ('fees', 'intakes', 'english', 'all')) m
      where jsonb_typeof(m.mapping -> 'rules' -> p_field) = 'object' and m.mapping -> 'rules' -> p_field ? p_key
      order by m.o limit 1),
    (select r.value from pipeline.reader_rules r
      where r.scope = 'global' and r.field = p_field and r.rule_key = p_key and r.state = 'active'),
    p_default)
$function$;
comment on function security.reader_rule_v1(uuid, text, text, jsonb) is 'CF-247 s1801: a reader rule''s value for a provider: provider row, else the active mapping''s rules block, else the global row, else the default.';
revoke all on function security.reader_rule_v1(uuid, text, text, jsonb) from public, anon, authenticated;

create or replace function security.reader_rule_regex_v1(p_values jsonb, p_form text)
returns text
language sql
immutable
set search_path to ''
as $function$
  -- s1801: one regular expression from a rule's list. words: \m(a|b)\M from fragments; alternation: (a|b) from fragments; literal_words: \m(a|b)\M from
  -- plain words (escaped). An empty list gives null (no match).
  select case when count(*) = 0 then null
              when p_form = 'alternation' then '(' || string_agg(x, '|' order by o) || ')'
              when p_form = 'literal_words' then '\m(' || string_agg(regexp_replace(x, '([.^$*+?()\[\]{}|\\])', '\\\1', 'g'), '|' order by o) || ')\M'
              else '\m(' || string_agg(x, '|' order by o) || ')\M' end
    from jsonb_array_elements_text(case when jsonb_typeof(p_values) = 'array' then p_values else '[]'::jsonb end) with ordinality t(x, o)
   where btrim(x) <> ''
$function$;
revoke all on function security.reader_rule_regex_v1(jsonb, text) from public, anon, authenticated;

-- 3. checking and writing
create or replace function security.reader_rule_check_v1(p_field text, p_key text, p_value jsonb, p_provider uuid)
returns void
language plpgsql
stable
security definer
set search_path to ''
as $function$
-- s1801: refuse a value that does not fit its key (kind, accepted choices, at least min_items, regular expressions that compile, campus ids of the provider)
declare k pipeline.reader_rule_keys%rowtype; x text; n int;
begin
  select * into k from pipeline.reader_rule_keys where field = p_field and rule_key = p_key;
  if k.rule_key is null then raise exception 'unknown reader rule %.%', p_field, p_key using errcode = '22023'; end if;
  if p_value is null then raise exception 'a value is needed for %.%', p_field, p_key using errcode = '22023'; end if;
  if k.value_kind = 'enum' then
    if jsonb_typeof(p_value) <> 'string' or not (k.allowed ? (p_value #>> '{}')) then
      raise exception '%.% accepts only %', p_field, p_key, k.allowed using errcode = '22023'; end if;
    return;
  end if;
  if k.value_kind = 'campus_map' then
    if jsonb_typeof(p_value) <> 'object' then raise exception '%.% needs an object of printed name to campus id', p_field, p_key using errcode = '22023'; end if;
    if p_provider is null and p_value <> '{}'::jsonb then raise exception '%.% is set per provider', p_field, p_key using errcode = '22023'; end if;
    for x in select v from jsonb_each_text(p_value) e(nm, v) loop
      if not pg_input_is_valid(x, 'uuid') or not exists (select 1 from catalogue.campuses c where c.id = x::uuid and c.provider_id = p_provider and c.status = 'active') then
        raise exception '%.%: % is not an active campus of this provider', p_field, p_key, x using errcode = '22023'; end if;
    end loop;
    if exists (select 1 from jsonb_object_keys(p_value) nm where nm <> lower(btrim(nm)) or nm = '') then
      raise exception '%.%: printed names are written in lower case, trimmed', p_field, p_key using errcode = '22023'; end if;
    return;
  end if;
  if jsonb_typeof(p_value) <> 'array' then raise exception '%.% needs a list', p_field, p_key using errcode = '22023'; end if;
  n := jsonb_array_length(p_value);
  if n < k.min_items then raise exception '%.% needs at least % value(s)', p_field, p_key, k.min_items using errcode = '22023'; end if;
  if k.value_kind = 'number_pair' then
    if n <> 2 or jsonb_typeof(p_value -> 0) <> 'number' or jsonb_typeof(p_value -> 1) <> 'number' or (p_value ->> 0)::numeric > (p_value ->> 1)::numeric then
      raise exception '%.% needs two numbers, lowest first', p_field, p_key using errcode = '22023'; end if;
    return;
  end if;
  if exists (select 1 from jsonb_array_elements(p_value) e where jsonb_typeof(e) <> 'string' or btrim(e #>> '{}') = '') then
    raise exception '%.%: every value is a non-empty text', p_field, p_key using errcode = '22023'; end if;
  if (select count(distinct e) from jsonb_array_elements_text(p_value) e) <> n then raise exception '%.%: a value is repeated', p_field, p_key using errcode = '22023'; end if;
  if k.value_kind = 'enum_list' then
    if exists (select 1 from jsonb_array_elements_text(p_value) e where not (k.allowed ? e)) then
      raise exception '%.% accepts only %', p_field, p_key, k.allowed using errcode = '22023'; end if;
  elsif k.value_kind in ('regex_list', 'pattern_list') then
    for x in select e from jsonb_array_elements_text(p_value) e loop
      if k.value_kind = 'pattern_list' and strpos(x, '{n}') = 0 then raise exception '%.%: each form names {n}', p_field, p_key using errcode = '22023'; end if;
      begin
        perform '' ~ replace(x, '{n}', '6');
      exception when others then
        raise exception '%.%: % is not a valid regular expression (%)', p_field, p_key, x, sqlerrm using errcode = '22023';
      end;
    end loop;
  elsif k.value_kind = 'text_list' and p_field = 'intakes' and p_key = 'date_formats' then
    for x in select e from jsonb_array_elements_text(p_value) e loop
      if strpos(x, 'YYYY') = 0 or (strpos(x, 'DD') = 0) or (strpos(x, 'Mon') = 0) then
        raise exception '%.%: % must print the day (DD), the month (Month or Mon) and the year (YYYY)', p_field, p_key, x using errcode = '22023'; end if;
    end loop;
  end if;
end $function$;
revoke all on function security.reader_rule_check_v1(text, text, jsonb, uuid) from public, anon, authenticated;

create or replace function security.reader_rule_apply_v1(p_scope text, p_provider uuid, p_field text, p_key text, p_value jsonb, p_reason text, p_actor uuid)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- s1801: retire the active value (kept), write the new one, log before, after, reason and the reverse. A null value retires a provider row only.
declare v_before jsonb; v_id bigint;
begin
  if p_scope not in ('global', 'provider') then raise exception 'scope is global or provider' using errcode = '22023'; end if;
  if (p_scope = 'global') <> (p_provider is null) then raise exception 'a global rule has no provider; a provider rule names one' using errcode = '22023'; end if;
  if p_scope = 'provider' and not exists (select 1 from catalogue.providers p where p.id = p_provider) then raise exception 'unknown provider' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 4 then raise exception 'give a reason (kept in the log)' using errcode = '22023'; end if;
  if p_value is null and p_scope = 'global' then raise exception 'a global rule cannot be removed; set its value' using errcode = '22023'; end if;
  if p_value is not null then perform security.reader_rule_check_v1(p_field, p_key, p_value, p_provider);
  elsif not exists (select 1 from pipeline.reader_rule_keys where field = p_field and rule_key = p_key) then raise exception 'unknown reader rule %.%', p_field, p_key using errcode = '22023';
  end if;
  update pipeline.reader_rules r set state = 'retired', retired_at = now()
   where r.scope = p_scope and r.provider_id is not distinct from p_provider and r.field = p_field and r.rule_key = p_key and r.state = 'active'
  returning r.value into v_before;
  if p_value is not null then
    insert into pipeline.reader_rules (scope, provider_id, field, rule_key, value, reason, created_by)
    values (p_scope, p_provider, p_field, p_key, p_value, btrim(p_reason), p_actor) returning id into v_id;
  end if;
  insert into pipeline.admin_control_events (area, action, target, detail, actor)
  values ('reader_rules', case when p_value is null then 'retire' else 'set' end, p_scope || ':' || coalesce(p_provider::text, '-') || ':' || p_field || '.' || p_key,
          jsonb_build_object('scope', p_scope, 'provider_id', p_provider, 'field', p_field, 'key', p_key, 'before', v_before, 'after', p_value, 'reason', btrim(p_reason),
                             'reverse', jsonb_build_object('scope', p_scope, 'provider_id', p_provider, 'field', p_field, 'key', p_key, 'value', v_before), 'change_ref', 'CF-247 s1801'),
          p_actor);
  return jsonb_build_object('ok', true, 'id', v_id, 'scope', p_scope, 'provider_id', p_provider, 'field', p_field, 'key', p_key, 'before', v_before, 'after', p_value);
end $function$;
revoke all on function security.reader_rule_apply_v1(text, uuid, text, text, jsonb, text, uuid) from public, anon, authenticated;

create or replace function security.reader_rule_set_v1(p_scope text, p_provider uuid, p_field text, p_key text, p_value jsonb, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
-- s1801: the Platform Admin (signed in), or a direct database session with no API claims (configuration by COORD), sets a reader rule. A global value is
-- also written to its setting on Settings › Toolsets & limits › Reader rules (the screen's own trigger does not apply it twice).
declare v_res jsonb;
begin
  if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then
    if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 6 then raise exception 'Platform Admin required' using errcode = '42501'; end if;
  end if;
  v_res := security.reader_rule_apply_v1(p_scope, p_provider, p_field, p_key, p_value, p_reason, auth.uid());
  if p_scope = 'global' then
    perform set_config('reader_rules.applying', '1', true);
    update pipeline.platform_toolset_settings s set value = p_value, reason = btrim(p_reason), updated_by = auth.uid(), updated_at = now()
     where s.toolset_key = 'reader_rules' and s.key = p_field || '.' || p_key;
    perform set_config('reader_rules.applying', '', true);
  end if;
  return v_res;
end $function$;
comment on function security.reader_rule_set_v1(text, uuid, text, text, jsonb, text) is 'CF-247 s1801: set a reader rule (global or a provider''s own) with a reason; checked against its key and logged in admin_control_events (area reader_rules, with the reverse). A null value retires a provider row.';
revoke all on function security.reader_rule_set_v1(text, uuid, text, text, jsonb, text) from public, anon, authenticated;

-- a change made on Settings › Toolsets & limits (admin_toolsets_write) is checked and applied to the global rule the same way
create or replace function security.reader_rule_screen_tg_v1()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
begin
  if coalesce(current_setting('reader_rules.applying', true), '') = '1' then return new; end if;
  perform security.reader_rule_apply_v1('global', null, split_part(new.key, '.', 1), substr(new.key, length(split_part(new.key, '.', 1)) + 2), new.value,
                                        coalesce(nullif(btrim(new.reason), ''), 'Settings › Toolsets & limits'), new.updated_by);
  return new;
end $function$;
revoke all on function security.reader_rule_screen_tg_v1() from public, anon, authenticated;

insert into pipeline.platform_toolsets (key, label, kind, layers, help, sort, reason) values
  ('reader_rules', 'Reader rules (words, formats and routes the reader accepts)', 'platform', array[2, 4],
   'The vocabularies the fee, intake and English readers and the AER decider accept: fee periods and wording, currency markers, date formats, where a year may be proved, domestic page addresses, schedule routes. These are the global values; a university''s own value (or its mapping''s rules block) comes first. The proof checks themselves (stored copy, official page, international view, quote on the page, value in the quote, level band) cannot be switched off.',
   65, 'CF-247 s1801 (Platform Admin 8 Dec 2026 06:36)')
on conflict (key) do nothing;

insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, reason, section, used_by)
select 'reader_rules', k.field || '.' || k.rule_key, k.label, k.help, case when k.value_kind = 'enum' then 'text' else 'list' end, r.value,
       case when k.min_items > 0 then k.min_items end, null, k.unit, k.sort, 'CF-247 s1801 seed: today''s value',
       case k.field when 'fees' then 'Fees' when 'intakes' then 'Intakes' when 'english' then 'English' when 'aer' then 'Entry requirements (AER)' else 'Every field' end, k.used_by
  from pipeline.reader_rule_keys k
  join pipeline.reader_rules r on r.scope = 'global' and r.field = k.field and r.rule_key = k.rule_key and r.state = 'active'
 where k.shown
on conflict (toolset_key, key) do nothing;

create or replace trigger reader_rule_screen_tg
  before update of value on pipeline.platform_toolset_settings
  for each row when (new.toolset_key = 'reader_rules' and new.value is distinct from old.value)
  execute function security.reader_rule_screen_tg_v1();

-- the edge function's read (R11) and a signed read of every rule
create or replace function public.svc_reader_rule_v1(p_provider uuid, p_provider_cricos text, p_field text, p_key text)
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
declare v_provider uuid := p_provider;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if v_provider is null and nullif(btrim(p_provider_cricos), '') is not null then
    select (array_agg(distinct i.provider_id))[1] into v_provider from catalogue.provider_identifiers i
     where upper(btrim(i.identifier)) = upper(btrim(p_provider_cricos)) having count(distinct i.provider_id) = 1;
  end if;
  return jsonb_build_object('provider_id', v_provider, 'field', p_field, 'key', p_key, 'value', security.reader_rule_v1(v_provider, p_field, p_key, null));
end $function$;
comment on function public.svc_reader_rule_v1(uuid, text, text, text) is 'CF-247 s1801: a reader rule''s value for an edge function (service role only), the provider found by id or by its CRICOS provider code.';
revoke all on function public.svc_reader_rule_v1(uuid, text, text, text) from public, anon, authenticated;
grant execute on function public.svc_reader_rule_v1(uuid, text, text, text) to service_role;

create or replace function public.admin_reader_rules_v1()
returns jsonb
language plpgsql
stable
security definer
set search_path to ''
as $function$
begin
  if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 3 then raise exception 'assigned StudySearch role required' using errcode = '42501'; end if;
  return jsonb_build_object('can_manage', security.current_role_rank() >= 6,
    'rules', (select coalesce(jsonb_agg(jsonb_build_object('field', k.field, 'key', k.rule_key, 'label', k.label, 'help', k.help, 'kind', k.value_kind, 'allowed', k.allowed,
                'unit', k.unit, 'used_by', k.used_by, 'ref', k.change_ref,
                'global', (select jsonb_build_object('value', r.value, 'reason', r.reason, 'set_at', r.created_at) from pipeline.reader_rules r
                            where r.scope = 'global' and r.field = k.field and r.rule_key = k.rule_key and r.state = 'active'),
                'providers', (select coalesce(jsonb_agg(jsonb_build_object('provider_id', r.provider_id, 'provider', p.name, 'value', r.value, 'reason', r.reason, 'set_at', r.created_at)
                                                  order by p.name), '[]'::jsonb)
                                from pipeline.reader_rules r left join catalogue.providers p on p.id = r.provider_id
                               where r.scope = 'provider' and r.field = k.field and r.rule_key = k.rule_key and r.state = 'active'))
              order by k.sort), '[]'::jsonb) from pipeline.reader_rule_keys k));
end $function$;
comment on function public.admin_reader_rules_v1() is 'CF-247 s1801: every reader rule with its global value and each provider''s own value. Any StudySearch role; read only.';
revoke all on function public.admin_reader_rules_v1() from public, anon;
grant execute on function public.admin_reader_rules_v1() to authenticated;

-- 4. the readers
create or replace function security.d74_domestic_course_url_v2(p_provider uuid, p_url text)
returns boolean
language sql
stable
security definer
set search_path to ''
as $function$
  -- s1801 (R6): a domestic view by the provider's (or the global) domestic page address patterns
  select coalesce(exists (select 1 from jsonb_array_elements_text(security.reader_rule_v1(p_provider, 'all', 'domestic_view_patterns', null)) x
                           where btrim(x) <> '' and split_part(p_url, '#', 1) ~* x), false)
$function$;
revoke all on function security.d74_domestic_course_url_v2(uuid, text) from public, anon, authenticated;

create or replace function security.d74_domestic_course_url_v1(p_url text)
returns boolean
language sql
stable
set search_path to ''
as $function$
  -- s1801 (R6): the global domestic page address patterns (pipeline.reader_rules)
  select security.d74_domestic_course_url_v2(null, p_url)
$function$;

create or replace function security.d74_year_source_v1(p_provider uuid, p_year integer, p_sources jsonb, p_quote text, p_url text, p_printed text)
returns text
language sql
stable
security definer
set search_path to ''
as $function$
  -- s1801 (R5, E1): the first listed source that proves the year: quote (printed in the quote), url_path (a whole path segment of the address),
  -- page_heading (the first reader.page_heading_chars characters of the stored page text), calendar_edition (an approved calendar of that year)
  select s from jsonb_array_elements_text(case when jsonb_typeof(p_sources) = 'array' then p_sources else '[]'::jsonb end) with ordinality x(s, o)
   where case s
           when 'quote' then coalesce(p_quote ~ ('(^|[^0-9])' || p_year || '([^0-9]|$)'), false)
           when 'url_path' then coalesce(p_url ~ ('/' || p_year || '([/?#]|$)'), false)
           when 'page_heading' then coalesce(left(p_printed, greatest(1, security.pipeline_num_v1('reader.page_heading_chars', 300)::int)) ~ ('(^|[^0-9])' || p_year || '([^0-9]|$)'), false)
           when 'calendar_edition' then exists (select 1 from pipeline.calendar_qualify_decisions d where d.provider_id = p_provider and d.verdict = 'approved'
                                                  and d.withdrawn_at is null and d.edition_year = p_year)
           else false end
   order by o limit 1
$function$;
revoke all on function security.d74_year_source_v1(uuid, integer, jsonb, text, text, text) from public, anon, authenticated;

create or replace function security.d74_year_source_evidence_v1(p_provider uuid, p_field text, p_year integer, p_evidence uuid, p_quote text)
returns text
language sql
stable
security definer
set search_path to ''
as $function$
  -- s1801 (R5): which source proved a written row's year, from the row's own evidence (address and stored page text)
  select security.d74_year_source_v1(p_provider, p_year, security.reader_rule_v1(p_provider, p_field, 'year_sources', null), p_quote, e.source_url,
           (select t.output->>'text' from pipeline.reader_job_item_results t where t.evidence_id = e.id and t.evidence_sha256 = e.content_hash
               and t.route = 'page_text_v1' and t.status = 'ok' order by t.recorded_at desc limit 1))
    from pipeline.evidence_artifacts e where e.id = p_evidence
$function$;
revoke all on function security.d74_year_source_evidence_v1(uuid, text, integer, uuid, text) from public, anon, authenticated;

create or replace function security.d74_fee_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 returns table(evidence_id uuid, row_number bigint, course_id uuid, amount numeric, quote text, sha256 text, reason text)
 language sql
 stable security definer
 set search_path to ''
as $function$
  -- s1801 (Platform Admin 8 Dec 2026 06:36): every vocabulary is a reader rule (security.reader_rule_v1: R1 periods, R2 basis wording, R3 AUD markers,
  -- R4 foreign codes, R5 year sources, R6 domestic addresses, R10 on_filled); the proof checks themselves stay fixed
  with cfg as materialized (
    select array(select jsonb_array_elements_text(security.reader_rule_v1(p_provider, 'fees', 'allowed_periods', null))) periods,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'basis_patterns', null), 'words') basis_rx,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'aud_markers', null), 'alternation') aud_rx,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'fees', 'foreign_currency_codes', null), 'literal_words') foreign_rx,
      security.reader_rule_v1(p_provider, 'fees', 'year_sources', null) year_sources,
      security.reader_rule_v1(p_provider, 'fees', 'on_filled', null) #>> '{}' on_filled
  ), fees as (
    select p.*,p.output->'fee' fee,p.output#>>'{fee,quote}' quote,
      case when p.output#>>'{fee,amount}' ~ '^[0-9]{1,9}([.][0-9]{1,2})?$' then (p.output#>>'{fee,amount}')::numeric end amount
    from security.d74_course_pages_v1(p_provider,p_job) p
    where jsonb_typeof(p.output->'fee')='object'
  )
  select f.evidence_id,1::bigint,f.course_id,f.amount,f.quote,f.content_hash,
    case
      when f.storage_path is null or f.content_hash is null or f.evidence_sha256 is distinct from f.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider,f.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when f.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when f.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      when f.fee->>'year' is distinct from p_year::text
        or security.d74_year_source_v1(p_provider,p_year,cfg.year_sources,f.quote,f.source_url,f.printed) is null then 'TARGET_YEAR_UNPROVED'
      when f.printed is null or not coalesce(security.gdam_printed_v1(f.printed,f.quote),false) then 'QUOTE_NOT_ON_PAGE'
      when f.amount is null or f.amount<=0 or coalesce(f.quote ~* cfg.foreign_rx,false)
        or not coalesce(replace(f.quote,',','') ~* (cfg.aud_rx||replace(trim_scale(f.amount)::text,'.','[.]')||'([.]00)?(?![0-9.])'),false)
        then 'AUD_VALUE_NOT_IN_QUOTE'
      when not (coalesce(f.fee->>'period',f.output->>'fee_period','') = any (cfg.periods))
        or not coalesce(f.quote ~* cfg.basis_rx,false)
        then 'FEE_BASIS_UNPROVED'
      when coalesce(cfg.on_filled,'hold')='hold' and exists(select from catalogue.course_fees row where row.course_id=f.course_id and row.status='active'
        and row.fee_year=p_year and row.audience='international') then 'FIELD_ALREADY_FILLED'
      when band.reason<>'OK' then band.reason
      else 'ROW_VERIFIED'
    end
  from fees f cross join cfg cross join lateral(select security.d74_fee_level_reason_v1(f.course_id,f.amount) reason) band
  order by f.evidence_id
$function$;

create or replace function security.d74_intake_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 returns table(evidence_id uuid, row_number bigint, course_id uuid, campus_id uuid, start_date date, intake_label text, quote text, sha256 text, reason text)
 language sql
 stable security definer
 set search_path to ''
as $function$
  -- s1801 (Platform Admin 8 Dec 2026 06:36): every vocabulary is a reader rule (R5 year sources, R6 domestic addresses, R7 date formats, R8 campus
  -- aliases, R10 on_filled); the proof checks themselves stay fixed
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'intakes', 'date_formats', null) date_formats,
      security.reader_rule_v1(p_provider, 'intakes', 'year_sources', null) year_sources,
      coalesce(security.reader_rule_v1(p_provider, 'intakes', 'campus_aliases', null), '{}'::jsonb) campus_aliases,
      security.reader_rule_v1(p_provider, 'intakes', 'on_filled', null) #>> '{}' on_filled
  ), pages as (select * from security.d74_course_pages_v1(p_provider,p_job)), reads as (
    select p.*,r.fact,r.ordinal,
      case when pg_input_is_valid(r.fact->>'date','date') then (r.fact->>'date')::date end read_date
    from pages p cross join lateral jsonb_array_elements(  -- s1767 (D80): calendar-default rows when the page prints none
      security.d74_calendar_intakes_v1(security.d74_active_mapping_v1(p_provider,'intakes'),p_year,p.output)) with ordinality r(fact,ordinal)
  ), scoped as (
    select r.*,location.id campus_id
    from reads r cross join cfg left join lateral (
      select (array_agg(c.id))[1] id from catalogue.campuses c
      where c.provider_id=p_provider and c.status='active' and nullif(btrim(r.fact->>'campus'),'') is not null
        and (lower(btrim(c.name))=lower(btrim(r.fact->>'campus')) or
          c.id::text = cfg.campus_aliases->>lower(btrim(r.fact->>'campus')) or  -- s1801 (R8): the provider's printed campus names
          regexp_replace(c.name,'^[^-]+ - ','') is distinct from c.name and  -- fixed: a register name "University - Campus" keeps the campus words
          array(select t from regexp_split_to_table(lower(regexp_replace(c.name,'^[^-]+ - ','')),'[^[:alnum:]]+') t
            where t<>'' order by t)=array(select t from regexp_split_to_table(lower(r.fact->>'campus'),'[^[:alnum:]]+') t
            where t<>'' order by t))
      having count(*)=1
    ) location on true
  )
  select r.evidence_id,r.ordinal,r.course_id,r.campus_id,r.read_date,
    coalesce(nullif(btrim(r.fact->>'period'),''),to_char(r.read_date,'FMMonth')),r.fact->>'quote',r.content_hash,
    case
      when r.storage_path is null or r.content_hash is null or r.evidence_sha256 is distinct from r.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider,r.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when r.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when r.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      when r.read_date is null or extract(year from r.read_date)<>p_year or r.fact->>'year' is distinct from p_year::text
        then 'TARGET_YEAR_UNPROVED'
      when r.fact->>'kind' = 'calendar_default' then coalesce(  -- s1767 (D80): proven on the stored calendar evidence
        security.d74_calendar_default_v1(p_provider,p_year,r.fact)->>'reason',
        case when coalesce(cfg.on_filled,'hold')='hold' and exists(select from catalogue.course_intakes i where i.course_id=r.course_id and i.status='active'
          and i.intake_year=p_year and i.start_date is not null) then 'FIELD_ALREADY_FILLED' else 'ROW_VERIFIED' end)
      when r.printed is null or not coalesce(security.gdam_printed_v1(r.printed,r.fact->>'quote'),false) then 'QUOTE_NOT_ON_PAGE'
      when nullif(btrim(r.fact->>'campus'),'') is not null and r.campus_id is null then 'CAMPUS_UNPROVED'
      when r.fact->>'kind' is distinct from 'dated' then coalesce(  -- s1760 (Charter 4): the approved calendar proves the named period or month
        security.d74_rule_b_v1(p_provider,p_year,r.fact->>'kind',r.fact->>'period',r.fact->>'quote',r.read_date)->>'reason',
        case when coalesce(cfg.on_filled,'hold')='hold' and exists(select from catalogue.course_intakes i where i.course_id=r.course_id and i.status='active'
          and i.intake_year=p_year and i.start_date is not null) then 'FIELD_ALREADY_FILLED' else 'ROW_VERIFIED' end)
      -- s1801 (R7, R5): the start printed in one of the date formats; a start printed without its year passes only when another listed source proves the year
      when not (exists(select from jsonb_array_elements_text(cfg.date_formats) fmt
                        where coalesce(security.gdam_printed_v1(r.fact->>'quote',to_char(r.read_date,fmt)),false))
             or (security.d74_year_source_v1(p_provider,p_year,cfg.year_sources-'quote',r.fact->>'quote',r.source_url,r.printed) is not null
                 and exists(select from jsonb_array_elements_text(cfg.date_formats) fmt
                             where coalesce(security.gdam_printed_v1(r.fact->>'quote',
                               to_char(r.read_date,btrim(regexp_replace(fmt,'[[:space:],]*YYYY','','g')))),false))))
        then 'DATE_NOT_IN_QUOTE'
      when coalesce(cfg.on_filled,'hold')='hold' and exists(select from catalogue.course_intakes i where i.course_id=r.course_id and i.status='active'
        and i.intake_year=p_year and i.start_date is not null) then 'FIELD_ALREADY_FILLED'
      else 'ROW_VERIFIED'
    end
  from scoped r cross join cfg order by r.evidence_id,r.ordinal
$function$;

create or replace function security.d74_english_proofs_v1(p_provider uuid, p_job uuid, p_year integer)
 returns table(evidence_id uuid, row_number bigint, course_id uuid, overall numeric, minimum_band numeric, quote text, sha256 text, reason text)
 language sql
 stable security definer
 set search_path to ''
as $function$
  -- s1752 (ENG-110, COORD-324): the complete named block of the retained page text is preferred (its numbers come from the words naming them);
  -- the fields_v1 reading is kept only when complete (overall and lowest band); a cut or partly labelled block is held IELTS_BLOCK_INCOMPLETE
  -- s1801 (Platform Admin 8 Dec 2026 06:36; E1-E5): every vocabulary and range is a reader rule; the proof checks themselves stay fixed
  with cfg as materialized (
    select security.reader_rule_v1(p_provider, 'english', 'year_sources', null) year_sources,
      security.reader_rule_v1(p_provider, 'english', 'on_filled', null) #>> '{}' on_filled,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'tests', null), 'literal_words') tests_rx,
      security.reader_rule_v1(p_provider, 'english', 'band_detail', null) #>> '{}' band_detail,
      security.reader_rule_v1(p_provider, 'english', 'quote_len', null) quote_len,
      security.reader_rule_v1(p_provider, 'english', 'overall_range', null) overall_range,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'exclude_patterns', null), 'words') exclude_rx,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'non_academic_patterns', null), 'words') non_academic_rx,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'overall_patterns', null), 'alternation') overall_rx,
      security.reader_rule_regex_v1(security.reader_rule_v1(p_provider, 'english', 'minimum_patterns', null), 'alternation') minimum_rx,
      coalesce(security.reader_rule_v1(p_provider, 'english', 'sources', null), '[]'::jsonb) sources
  ), pages as (
    select p.*,security.ielts_named_block_v1(p.printed) block from security.d74_course_pages_v1(p_provider,p_job) p
  ), readings as (
    select p.*,
      case when p.block->>'complete'='true' then 'block'
           when jsonb_typeof(p.output->'ielts')='object' and p.output#>>'{ielts,overall}' ~ '^[0-9]([.][05])?$'
            and p.output#>>'{ielts,lowest_band}' ~ '^[0-9]([.][05])?$' then 'reader'
           when p.block is not null or jsonb_typeof(p.output->'ielts')='object' then 'incomplete' end source
    from pages p
  ), chosen as (
    select r.*,
      case r.source when 'block' then r.block->>'quote' when 'reader' then r.output#>>'{ielts,quote}' else coalesce(r.block->>'quote',r.output#>>'{ielts,quote}') end quote,
      case r.source when 'block' then (r.block->>'overall')::numeric
        when 'reader' then (r.output#>>'{ielts,overall}')::numeric end overall,
      case r.source when 'block' then (r.block->>'lowest')::numeric
        when 'reader' then (r.output#>>'{ielts,lowest_band}')::numeric end minimum_band
    from readings r where r.source is not null
  ), patterns as (
    select r.*,replace(trim_scale(overall)::text,'.','[.]')
      ||case when trunc(overall)=overall then '([.]0)?' else '' end overall_number,
      replace(trim_scale(minimum_band)::text,'.','[.]')
      ||case when trunc(minimum_band)=minimum_band then '([.]0)?' else '' end minimum_number
    from chosen r
  )
  select e.evidence_id,1::bigint,e.course_id,e.overall,e.minimum_band,e.quote,e.content_hash,
    case
      when e.storage_path is null or e.content_hash is null or e.evidence_sha256 is distinct from e.content_hash
        then 'RETAINED_HASH_MISMATCH'
      when security.d74_domestic_course_url_v2(p_provider,e.source_url) then 'DOMESTIC_VIEW_SELECTED'
      when e.bound is distinct from true then 'OFFICIAL_COURSE_BINDING_MISSING'
      when e.output->'international_view' is distinct from 'true'::jsonb then 'INTERNATIONAL_VIEW_UNPROVED'
      when security.d74_year_source_v1(p_provider,p_year,cfg.year_sources,e.quote,e.source_url,e.printed) is null then 'REPORTING_YEAR_PAGE_UNPROVED'
      when not (cfg.sources ? 'course_page') or cfg.band_detail is distinct from 'lowest_only' then 'ENGLISH_SOURCE_NOT_ALLOWED'
      when e.source='incomplete' then 'IELTS_BLOCK_INCOMPLETE'
      when cfg.quote_len is null or length(coalesce(e.quote,'')) not between (cfg.quote_len->>0)::numeric and (cfg.quote_len->>1)::numeric
        then 'IELTS_QUOTE_OUTSIDE_NATIVE_RANGE'
      when e.printed is null or not coalesce(security.gdam_printed_v1(e.printed,e.quote),false) then 'QUOTE_NOT_ON_PAGE'
      when coalesce(e.quote ~* cfg.exclude_rx,false) then 'IELTS_PATHWAY_OR_NON_ACADEMIC'
      when cfg.overall_range is null or e.overall is null or e.overall not between (cfg.overall_range->>0)::numeric and (cfg.overall_range->>1)::numeric
        or e.minimum_band is null or e.minimum_band not between (cfg.overall_range->>0)::numeric and e.overall then 'IELTS_BAND_OUT_OF_RANGE'
      when e.source='reader' and not coalesce(e.quote ~* cfg.tests_rx and not coalesce(e.quote ~* cfg.non_academic_rx,false) and
        e.quote ~* replace(cfg.overall_rx,'{n}',e.overall_number),false)
        then 'IELTS_OVERALL_UNPROVED'
      when e.source='reader' and not coalesce(e.quote ~* replace(cfg.minimum_rx,'{n}',e.minimum_number),false) then 'IELTS_COMPONENT_MINIMUM_UNPROVED'
      when coalesce(cfg.on_filled,'hold')='hold' and exists(select from catalogue.course_english_requirements r where r.course_id=e.course_id and r.status='active')
        then 'FIELD_ALREADY_FILLED'
      else 'ROW_VERIFIED'
    end
  from patterns e cross join cfg order by e.evidence_id
$function$;

-- R9: the calendars Rule B may use
do $p$
declare d text := pg_get_functiondef('security.d74_rule_b_v1(uuid,integer,text,text,text,date)'::regprocedure); k int;
  o1 text := $o$  if not exists (select from pipeline.calendar_qualify_decisions d where d.provider_id = p_provider and d.verdict = 'approved'
                   and d.withdrawn_at is null and d.edition_year = p_year) then$o$;
  n1 text := $n$  -- s1801 (R9): the calendars Rule B may use are a reader rule (intakes.calendar_sources: approved_decision, rule_qualified)
  v_sources := coalesce(security.reader_rule_v1(p_provider, 'intakes', 'calendar_sources', null), '[]'::jsonb);
  if not exists (select from pipeline.calendar_qualify_decisions d where d.provider_id = p_provider and d.withdrawn_at is null and d.edition_year = p_year
                   and (d.verdict = 'approved' and (v_sources ? 'approved_decision' or v_sources ? 'rule_qualified')
                        or v_sources ? 'rule_qualified' and d.verdict = 'held' and d.reason = 'adds_no_new_value')) then$n$;
  o2 text := $o$     where d.provider_id = p_provider and d.verdict = 'approved' and d.withdrawn_at is null and d.edition_year = p_year
       and pg_input_is_valid(q->>'date', 'date')$o$;
  n2 text := $n$     where d.provider_id = p_provider and d.withdrawn_at is null and d.edition_year = p_year
       and (d.verdict = 'approved' and (v_sources ? 'approved_decision' or v_sources ? 'rule_qualified')
            or v_sources ? 'rule_qualified' and d.verdict = 'held' and d.reason = 'adds_no_new_value')
       and pg_input_is_valid(q->>'date', 'date')$n$;
  o3 text := $o$  m record;
begin$o$;
  n3 text := $n$  m record;
  v_sources jsonb;
begin$n$;
begin
  k := (length(d) - length(replace(d, o1, ''))) / length(o1); if k <> 1 then raise exception 's1801: rule_b anchor 1 found % times', k; end if;
  k := (length(d) - length(replace(d, o2, ''))) / length(o2); if k <> 1 then raise exception 's1801: rule_b anchor 2 found % times', k; end if;
  k := (length(d) - length(replace(d, o3, ''))) / length(o3); if k <> 1 then raise exception 's1801: rule_b anchor 3 found % times', k; end if;
  execute replace(replace(replace(d, o1, n1), o2, n2), o3, n3);
end $p$;

-- R5: the batches record which source proved the year
do $p$
declare d text := pg_get_functiondef('security.d74_fee_batch_v1(uuid,uuid,integer,integer)'::regprocedure); k int;
  o text := $o$jsonb_build_object('fee_year',p_year,'amount',item.amount,'currency_code','AUD','basis','annual','audience','international','fee_type','provider_current_tuition','status','active'));$o$;
  n text := $n$jsonb_build_object('fee_year',p_year,'amount',item.amount,'currency_code','AUD','basis','annual','audience','international','fee_type','provider_current_tuition','status','active')
      ||jsonb_build_object('year_source',security.d74_year_source_evidence_v1(p_provider,'fees',p_year,item.evidence_id,item.quote)));  -- s1801 (R5)$n$;
begin
  k := (length(d) - length(replace(d, o, ''))) / length(o); if k <> 1 then raise exception 's1801: fee batch anchor found % times', k; end if;
  execute replace(d, o, n);
end $p$;

do $p$
declare d text := pg_get_functiondef('security.d74_intake_batch_v1(uuid,uuid,integer,integer)'::regprocedure); k int;
  o text := $o$jsonb_build_object('intake_year',p_year,'intake_label',item.intake_label,'campus_id',item.campus_id,'start_date',item.start_date,'status','active'));$o$;
  n text := $n$jsonb_build_object('intake_year',p_year,'intake_label',item.intake_label,'campus_id',item.campus_id,'start_date',item.start_date,'status','active')
      ||jsonb_build_object('year_source',security.d74_year_source_evidence_v1(p_provider,'intakes',p_year,item.evidence_id,item.quote)));  -- s1801 (R5)$n$;
begin
  k := (length(d) - length(replace(d, o, ''))) / length(o); if k <> 1 then raise exception 's1801: intake batch anchor found % times', k; end if;
  execute replace(d, o, n);
end $p$;

-- R12: who may decide AER Layer 4 items is a reader rule (aer.layer4_decider)
do $p$
declare d text := pg_get_functiondef('security.layer4_review_decide_impl(uuid,text,text,jsonb)'::regprocedure); k int;
  o text := $o$    if v_rank<6 and not security.aer_decision_adapter_caller_v1() then raise exception$o$;
  n text := $n$    -- s1801 (R12): native_rules lets the registered adapter decide; platform_admin keeps AER decisions to the Platform Admin (aer.layer4_decider)
    if v_rank<6 and not (security.aer_decision_adapter_caller_v1()
        and security.reader_rule_v1(case when v_item.entity_type = 'provider' then v_item.entity_id
                                         else (select c.provider_id from catalogue.courses c where c.id = v_item.entity_id) end,
                                    'aer', 'layer4_decider', null) #>> '{}' = 'native_rules') then raise exception$n$;
begin
  k := (length(d) - length(replace(d, o, ''))) / length(o); if k <> 1 then raise exception 's1801: A3 anchor found % times', k; end if;
  execute replace(d, o, n);
end $p$;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, introduced_in, note) values
  ('table', 'pipeline.reader_rules', 'Layer 2', 'Reader', 'The reader''s vocabularies as rules, global or per provider (Platform Admin 8 Dec 2026 06:36)', 'active', 's1801', 'COORD-20261208-420'),
  ('table', 'pipeline.reader_rule_keys', 'Layer 2', 'Reader', 'Every reader rule key: label, help, unit, used_by, kind and accepted values', 'active', 's1801', 'COORD-20261208-420'),
  ('function', 'security.reader_rule_v1', 'Layer 2', 'Reader', 'A reader rule''s value: provider row, mapping rules block, global row, default', 'active', 's1801', 'COORD-20261208-420'),
  ('function', 'security.reader_rule_set_v1', 'Layer 2', 'Reader', 'Set a reader rule with a reason, checked and logged with its reverse', 'active', 's1801', 'COORD-20261208-420'),
  ('function', 'public.admin_reader_rules_v1', 'Layer 2', 'Reader', 'Signed read of every reader rule and each provider''s own value', 'active', 's1801', 'COORD-20261208-420'),
  ('function', 'public.svc_reader_rule_v1', 'Layer 2', 'Reader', 'A reader rule for an edge function (fee-schedule-etl route order, R11)', 'active', 's1801', 'COORD-20261208-423')
on conflict do nothing;
