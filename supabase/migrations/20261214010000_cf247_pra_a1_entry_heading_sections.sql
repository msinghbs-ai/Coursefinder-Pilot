-- CF-247 v7.2 PR-A A1 (Platform Admin, approved by name 9 Dec 2026 15:05 and 17:45 AEDT; admin docs/platform/globaled-pim/v7.2/PR-PLAN.md;
--   closes ADMITTANCE-FLOW G2 and PLATFORM-WIDE-ITEMS P1). The deterministic entry reader did not read plain sentence blocks printed under a course
--   page's own entry heading ("Admission criteria", "Academic entry requirements"), so Federation 085622M, VU 116634B, VU 0101340 and CSU 120702E
--   read as no_reading. AER v1 is frozen (Decision 276), so this is an AER v2 layout, heading_section (coverage-sweep aer-table-map.ts
--   aerHeadingSectionRead), wired end to end:
--   - reader rule aer.heading_sections (field aer, value kind text_list, written "role=phrase" as intakes.period_aliases is): the university's own
--     headings (start=, start_prefix=, stop=), connectors (or=, and=), kind phrases (kind:<kind>=), skip phrases (skip=), audience= and max_lines=.
--     security.aer_heading_section_mapping_v1 turns the list into the reader's heading_section mapping. Registered here with NO value: COORD sets
--     each university's value with security.reader_rule_set_v1 after deploy. A missing value means the university is not read (a gap), never a
--     built-in default. security.reader_rule_check_v1 refuses a pair it cannot read and a list that is not a well-formed mapping
--     (security.aer_heading_section_problem_v1). Field aer and kind text_list are used because widening the key table's check constraints would need
--     an "alter table ... drop constraint", which the deploy refuses.
--   - security.aer_section_sweep_v1 (rollup target aer-section-read on the workflow dispatcher; no new cron job, D82): collects the answers of
--     earlier calls, sends the next stored course pages of universities with a value to coverage-sweep mode aer_section_read (stored copies only,
--     no Firecrawl, no model: $0), and proposes. Sizes and switches are settings (G2).
--   - security.aer_section_record_v1 records each read in pipeline.aer_section_reads (new): one row per course, stored copy and rule value.
--   - security.aer_section_propose_v1 raises a Layer 4 course_entry_first_read item per read with rows (reader aer_section), its rows written
--     'proposed' with the item's id, exactly as the deterministic reader's items are; approval in Layer 4 admits them through the existing path
--     (security.course_entry_review_apply_v1). Only active rows of kind prior_qualification or minimum_grade count as the course already having
--     academic entry rows, so a course that holds only a lead-in sentence is still proposed.
--   - Never admitted by the machine: every item carries layer3_state.decider = person, and security.aer_machine_check_v1 now refuses such an item
--     (rule person_decides) before any other check.
-- Replaces: security.reader_rule_check_v1 as live on 9 Dec 2026 (prosrc md5 af92ac363d2c7895edf4097319788ae2);
--   security.aer_machine_check_v1 as live on 9 Dec 2026 (prosrc md5 ba7e0887e171a0e93474af2edab016f7).
-- Retires: nothing.
-- G1: one rollup target (aer-section-read), catalogued; no cron job. G2: every size, switch and time is a setting (pipeline toolset).
-- G3: no consumer object. Rule 0: no university, heading, word or course in this file. Nothing dropped or deleted. No spend.
set local lock_timeout = '5s';  -- fixed: lock wait for the function replace

-- 1. the reader rule key (field aer, value kind text_list of "role=phrase"), no value

insert into pipeline.reader_rule_keys (field, rule_key, label, help, value_kind, allowed, min_items, unit, used_by, shown, sort, change_ref) values
  ('aer', 'heading_sections', 'Entry sentence blocks on course pages',
   'The university''s own course-page entry block, written "role=phrase": start= a heading that opens the block; start_prefix= a line opening that opens it and names the applicant pathway; stop= a heading that closes it; kind:prior_qualification= (or minimum_grade, subject_prerequisite, portfolio_interview, work_experience, general_note) a phrase that makes a line a row of that kind, the first kind listed winning; or= and and= a line that only joins two requirements; skip= a phrase of lines that are not academic entry (English test lines); audience= all, international or domestic; max_lines= lines read under one heading. At least one start, stop and kind. Each line under the block holding a kind phrase is proposed as a course entry row in Layer 4, quoted from the page; a person decides. Set per university; no value means the university is not read.',
   'text_list', null, 3, 'pairs', 'security.aer_section_sweep_v1 (coverage-sweep mode aer_section_read), security.aer_heading_section_mapping_v1', true, 90, 'v7.2 PR-A A1')
on conflict (field, rule_key) do nothing;

-- 2. the list as the reader's mapping, and the check: a heading_section mapping, as aer-table-map.ts aerTableMappingProblem checks it
create or replace function security.aer_heading_section_mapping_v1(p_list jsonb)
returns jsonb
language sql
immutable
set search_path to ''
as $function$
  with x as (
    select o, lower(btrim(split_part(e, '=', 1))) r, btrim(substr(e, strpos(e, '=') + 1)) v
      from jsonb_array_elements_text(case when jsonb_typeof(p_list) = 'array' then p_list else '[]'::jsonb end) with ordinality t(e, o)
     where strpos(e, '=') > 0),
  k as (select substr(r, 6) kind, min(o) o, jsonb_agg(v order by o) contains from x where r like 'kind:%' group by substr(r, 6))
  select jsonb_strip_nulls(jsonb_build_object(
    'shape', 'heading_section',
    'audience', (select v from x where r = 'audience' order by o limit 1),
    'skip_text_contains', (select jsonb_agg(v order by o) from x where r = 'skip'),
    'section', jsonb_build_object(
      'start', (select jsonb_agg(v order by o) from x where r = 'start'),
      'start_prefix', (select jsonb_agg(v order by o) from x where r = 'start_prefix'),
      'stop', (select jsonb_agg(v order by o) from x where r = 'stop'),
      'kinds', (select jsonb_agg(jsonb_build_object('kind', kind, 'contains', contains) order by o) from k),
      'connectors', jsonb_build_object('or', (select jsonb_agg(v order by o) from x where r = 'or'), 'and', (select jsonb_agg(v order by o) from x where r = 'and')),
      'max_lines', (select case when v ~ '^[0-9]+$' then to_jsonb(v::int) else to_jsonb(v) end from x where r = 'max_lines' order by o limit 1))))
$function$;
comment on function security.aer_heading_section_mapping_v1(jsonb) is
  'v7.2 PR-A A1: the reader rule aer.heading_sections ("role=phrase" pairs) as the AER v2 heading_section mapping the coverage-sweep reader takes (aer-table-map.ts AerTableMapping).';
revoke all on function security.aer_heading_section_mapping_v1(jsonb) from public, anon, authenticated;
grant execute on function security.aer_heading_section_mapping_v1(jsonb) to service_role;

create or replace function security.aer_heading_section_problem_v1(p jsonb)
returns text
language plpgsql
immutable
set search_path to ''
as $function$
declare
  -- fixed: mapping shape bounds, the same as aer-table-map.ts (1 to 20 phrases of 2 to 120 characters; 1 to 10 kinds; 1 to 40 lines; skip phrases 4 to 120)
  k jsonb;
  ok_list constant text := 'select jsonb_typeof($1) = ''array'' and jsonb_array_length($1) between $2 and 20
    and not exists (select 1 from jsonb_array_elements($1) e where jsonb_typeof(e) <> ''string'' or length(btrim(e #>> ''{}'')) < $3 or length(e #>> ''{}'') > 120)';
  v boolean;
begin
  if p is null or jsonb_typeof(p) <> 'object' then return 'the value is a mapping object'; end if;
  if p->>'shape' is distinct from 'heading_section' then return 'shape is heading_section'; end if;
  if jsonb_typeof(p->'section') is distinct from 'object' then return 'heading_section needs section'; end if;
  execute ok_list into v using p->'section'->'start', 1, 2;
  if not coalesce(v, false) then return 'section.start is a list of 1 to 20 headings (2 to 120 characters)'; end if;
  if p->'section' ? 'start_prefix' then
    execute ok_list into v using p->'section'->'start_prefix', 1, 2;
    if not coalesce(v, false) then return 'section.start_prefix is a list of 1 to 20 phrases'; end if;
  end if;
  execute ok_list into v using p->'section'->'stop', 1, 2;
  if not coalesce(v, false) then return 'section.stop is a list of 1 to 20 headings'; end if;
  if jsonb_typeof(p->'section'->'kinds') is distinct from 'array' or jsonb_array_length(p->'section'->'kinds') not between 1 and 10 then
    return 'section.kinds are 1 to 10 of {kind, contains}'; end if;
  for k in select e from jsonb_array_elements(p->'section'->'kinds') e loop
    if jsonb_typeof(k) <> 'object' or coalesce(k->>'kind', '') not in ('minimum_grade', 'subject_prerequisite', 'portfolio_interview', 'prior_qualification', 'work_experience', 'general_note') then
      return 'section.kinds are 1 to 10 of {kind, contains}'; end if;
    execute ok_list into v using k->'contains', 1, 2;
    if not coalesce(v, false) then return 'section.kinds are 1 to 10 of {kind, contains}'; end if;
  end loop;
  if p->'section' ? 'connectors' then
    if jsonb_typeof(p->'section'->'connectors') <> 'object' then return 'section.connectors.or and .and are phrase lists'; end if;
    if p->'section'->'connectors' ? 'or' then execute ok_list into v using p->'section'->'connectors'->'or', 1, 2;
      if not coalesce(v, false) then return 'section.connectors.or and .and are phrase lists'; end if; end if;
    if p->'section'->'connectors' ? 'and' then execute ok_list into v using p->'section'->'connectors'->'and', 1, 2;
      if not coalesce(v, false) then return 'section.connectors.or and .and are phrase lists'; end if; end if;
  end if;
  if p->'section' ? 'max_lines' and not (jsonb_typeof(p->'section'->'max_lines') = 'number' and (p->'section'->>'max_lines')::numeric between 1 and 40
                                         and (p->'section'->>'max_lines')::numeric = trunc((p->'section'->>'max_lines')::numeric)) then
    return 'section.max_lines is 1 to 40'; end if;
  if p ? 'skip_text_contains' then
    execute ok_list into v using p->'skip_text_contains', 0, 4;
    if not coalesce(v, false) then return 'skip_text_contains is a list of up to 20 phrases (4 to 120 characters)'; end if;
  end if;
  if p ? 'audience' and coalesce(p->>'audience', '') not in ('international', 'domestic', 'all') then return 'audience is international, domestic or all'; end if;
  return null;
end $function$;
comment on function security.aer_heading_section_problem_v1(jsonb) is
  'v7.2 PR-A A1: null when the value is a well-formed AER v2 heading_section mapping (reader rule aer.heading_sections through security.aer_heading_section_mapping_v1), else what is wrong; the same checks as coverage-sweep aer-table-map.ts aerTableMappingProblem.';
revoke all on function security.aer_heading_section_problem_v1(jsonb) from public, anon, authenticated;
grant execute on function security.aer_heading_section_problem_v1(jsonb) to service_role;

do $m$
declare
  d text; d2 text;
  -- reader_rule_check_v1: aer.heading_sections is "role=phrase" pairs that make a well-formed heading_section mapping
  c_old constant text := $o$  elsif k.value_kind = 'text_list' and p_field = 'intakes' and p_key = 'period_aliases' then  -- s1841$o$;
  c_new constant text := $o$  elsif k.value_kind = 'text_list' and p_field = 'aer' and p_key = 'heading_sections' then  -- v7.2 PR-A A1
    for x in select e from jsonb_array_elements_text(p_value) e loop
      if strpos(x, '=') = 0 or btrim(substr(x, strpos(x, '=') + 1)) = ''
         or lower(btrim(split_part(x, '=', 1))) !~ '^(start|start_prefix|stop|or|and|skip|audience|max_lines|kind:[a-z_]+)$' then
        raise exception '%.%: % must be written "role=phrase" (start, start_prefix, stop, kind:<kind>, or, and, skip, audience, max_lines)', p_field, p_key, x using errcode = '22023'; end if;
    end loop;
    x := security.aer_heading_section_problem_v1(security.aer_heading_section_mapping_v1(p_value));
    if x is not null then raise exception '%.%: %', p_field, p_key, x using errcode = '22023'; end if;
  elsif k.value_kind = 'text_list' and p_field = 'intakes' and p_key = 'period_aliases' then  -- s1841$o$;
  -- aer_machine_check_v1: a read its reader leaves to a person is never admitted by the machine rule
  m_old constant text := $o$  if i.status <> 'pending' then return jsonb_build_object('ok', false, 'rule', 'item_not_pending', 'reason', 'The item is ' || i.status || '.', 'next_action', 'Nothing to do.'); end if;$o$;
  m_new constant text := $o$  if i.status <> 'pending' then return jsonb_build_object('ok', false, 'rule', 'item_not_pending', 'reason', 'The item is ' || i.status || '.', 'next_action', 'Nothing to do.'); end if;
  -- v7.2 PR-A A1: a read whose reader leaves every decision to a person (layer3_state.decider = person, the heading_section reader) is never admitted here
  if coalesce(i.layer3_state->>'decider', '') = 'person' then
    return jsonb_build_object('ok', false, 'rule', 'person_decides', 'reason', 'The reader that made this read leaves the decision to a person.', 'next_action', function_fail);
  end if;$o$;
begin
  if (select md5(prosrc) from pg_proc where oid = 'security.reader_rule_check_v1(text,text,jsonb,uuid)'::regprocedure) <> 'af92ac363d2c7895edf4097319788ae2' then
    raise exception 'security.reader_rule_check_v1 is not the definition this change replaces';
  end if;
  d := pg_get_functiondef('security.reader_rule_check_v1(text,text,jsonb,uuid)'::regprocedure);
  if (length(d) - length(replace(d, c_old, ''))) / length(c_old) <> 1 then raise exception 'reader_rule_check_v1: anchor not found once'; end if;
  execute replace(d, c_old, c_new);

  if (select md5(prosrc) from pg_proc where oid = 'security.aer_machine_check_v1(uuid)'::regprocedure) <> 'ba7e0887e171a0e93474af2edab016f7' then
    raise exception 'security.aer_machine_check_v1 is not the definition this change replaces';
  end if;
  d2 := pg_get_functiondef('security.aer_machine_check_v1(uuid)'::regprocedure);
  if (length(d2) - length(replace(d2, m_old, ''))) / length(m_old) <> 1 then raise exception 'aer_machine_check_v1: anchor not found once'; end if;
  execute replace(d2, m_old, m_new);
end $m$;

-- 3. settings (G2)
insert into pipeline.platform_toolset_settings (toolset_key, key, label, help, kind, value, min_value, max_value, unit, sort, section, used_by, reason) values
  ('pipeline', 'aer_section.sweep_on', 'Entry sentence blocks: reading on', '1 sends stored course pages of universities with an aer.heading_sections value to the heading_section reader; 0 stops sending (answers already sent are still collected and proposed).', 'number', '1', 0, 1, 'switch', 3710, 'AER', 'security.aer_section_sweep_v1 (rollup target aer-section-read)', 'v7.2 PR-A A1'),
  ('pipeline', 'batch.aer_section_read', 'Entry sentence blocks: pages a call', 'Stored course pages sent to the reader in one call.', 'number', '40', 1, 40, 'pages', 3711, 'AER', 'security.aer_section_sweep_v1', 'v7.2 PR-A A1'),
  ('pipeline', 'aer_section.sweep_calls', 'Entry sentence blocks: calls a run', 'Reader calls one run of the rollup target sends.', 'number', '2', 0, 10, 'calls', 3712, 'AER', 'security.aer_section_sweep_v1', 'v7.2 PR-A A1'),
  ('pipeline', 'aer_section.sweep_max_open', 'Entry sentence blocks: calls open at once', 'No new call is sent while this many calls have not answered.', 'number', '4', 1, 20, 'calls', 3713, 'AER', 'security.aer_section_sweep_v1', 'v7.2 PR-A A1'),
  ('pipeline', 'aer_section.call_lost_minutes', 'Entry sentence blocks: a call is lost after', 'A call with no answer after this long is recorded lost; its pages are sent again.', 'number', '15', 5, 240, 'minutes', 3714, 'AER', 'security.aer_section_sweep_v1', 'v7.2 PR-A A1'),
  ('pipeline', 'aer_section.propose_on', 'Entry sentence blocks: proposing on', '1 raises Layer 4 items from recorded reads; 0 records only.', 'number', '1', 0, 1, 'switch', 3715, 'AER', 'security.aer_section_propose_v1', 'v7.2 PR-A A1'),
  ('pipeline', 'aer_section.propose_per_run', 'Entry sentence blocks: items a run', 'Layer 4 items one run raises at most.', 'number', '50', 1, 500, 'items', 3716, 'AER', 'security.aer_section_propose_v1', 'v7.2 PR-A A1'),
  ('pipeline', 'aer_section.propose_max_pending', 'Entry sentence blocks: items waiting at most', 'No new item is raised while this many of this reader''s items wait in Layer 4.', 'number', '400', 1, 5000, 'items', 3717, 'AER', 'security.aer_section_propose_v1', 'v7.2 PR-A A1'),
  ('pipeline', 'aer_section.row_confidence', 'Entry sentence blocks: confidence of a proposed row', 'The confidence written on each proposed row (a person decides every item).', 'number', '0.9', 0, 1, 'ratio', 3718, 'AER', 'security.aer_section_propose_v1', 'v7.2 PR-A A1')
on conflict (toolset_key, key) do nothing;

-- 4. the reads and the calls
create table if not exists pipeline.aer_section_reads (
  course_id uuid not null,
  evidence_id uuid not null,
  rule_md5 text not null,
  extractor text not null,
  chars integer,
  sha256 text,
  rows jsonb not null default '[]'::jsonb,
  dropped jsonb not null default '[]'::jsonb,
  stats jsonb not null default '{}'::jsonb,
  reason text,
  read_error text,
  read_at timestamptz not null default now(),
  outcome text,
  outcome_at timestamptz,
  review_item_id uuid,
  primary key (course_id, evidence_id, rule_md5)
);
comment on table pipeline.aer_section_reads is 'v7.2 PR-A A1: one read of a stored course page by the heading_section reader (coverage-sweep aer_section_read) with the university''s aer.heading_sections value (rule_md5): the rows it found (each quoted from the page), the lines it dropped and why, and the outcome of proposing it (proposed, no_row, has_rows, pending_item, locked, provider_hidden, no_bound_page, page_changed, held_over_row_limit, read_error).';
create index if not exists aer_section_reads_open_idx on pipeline.aer_section_reads (read_at) where outcome is null;
alter table pipeline.aer_section_reads enable row level security;
revoke all on pipeline.aer_section_reads from anon, authenticated;

create table if not exists pipeline.aer_section_sweep_calls (
  request_id bigint primary key,
  course_ids jsonb not null default '[]'::jsonb,
  status text not null default 'sent',
  sent_at timestamptz not null default now(),
  collected_at timestamptz,
  pages integer,
  rows integer
);
comment on table pipeline.aer_section_sweep_calls is 'v7.2 PR-A A1: each call security.aer_section_sweep_v1 sends to coverage-sweep mode aer_section_read (net request id), and what its answer recorded (sent, ok, failed, lost, wrong_reader).';
alter table pipeline.aer_section_sweep_calls enable row level security;
revoke all on pipeline.aer_section_sweep_calls from anon, authenticated;

-- 5. record
create or replace function security.aer_section_record_v1(p_pages jsonb)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_pages int := 0; v_rows int := 0; p jsonb; x jsonb; v_keep jsonb; v_drop jsonb; v_n int;
  v_kinds constant text[] := array['minimum_grade', 'subject_prerequisite', 'portfolio_interview', 'prior_qualification', 'work_experience', 'general_note'];  -- fixed: the reader's kinds (aer-table-map.ts AER_SECTION_KINDS)
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if jsonb_typeof(p_pages) <> 'array' then raise exception 'p_pages must be an array'; end if;
  for p in select * from jsonb_array_elements(p_pages) loop
    continue when coalesce(p->>'course_id', '') = '' or coalesce(p->>'evidence_id', '') = '' or coalesce(p->>'rule_md5', '') = '';
    if not exists (select 1 from pipeline.coverage_course_pages g where g.course_id = (p->>'course_id')::uuid and g.evidence_id = (p->>'evidence_id')::uuid) then continue; end if;
    if p ? 'error' then
      continue when p->>'error' = 'call_time_used';  -- the worker ran out of time for this page: it is sent again
      insert into pipeline.aer_section_reads (course_id, evidence_id, rule_md5, extractor, read_error, outcome, outcome_at)
      values ((p->>'course_id')::uuid, (p->>'evidence_id')::uuid, p->>'rule_md5', coalesce(p->>'extractor', 'unknown'), left(p->>'error', 160), 'read_error', now())
      on conflict do nothing;
      get diagnostics v_n = row_count; v_pages := v_pages + v_n;
      continue;
    end if;
    -- a row is kept only with a kind the reader knows, a quote of 1 to 300 characters and an audience the catalogue holds; any other is dropped by name
    v_keep := '[]'::jsonb; v_drop := case when jsonb_typeof(p->'dropped') = 'array' then p->'dropped' else '[]'::jsonb end;
    for x in select * from jsonb_array_elements(case when jsonb_typeof(p->'rows') = 'array' then p->'rows' else '[]'::jsonb end) loop
      if coalesce(x->>'kind', '') = any (v_kinds) and length(coalesce(x->>'quote', '')) between 1 and 300 and coalesce(x->>'audience', 'all') in ('international', 'domestic', 'all') then
        v_keep := v_keep || jsonb_build_array(x);
      else
        v_drop := v_drop || jsonb_build_array(jsonb_build_object('reason', 'row_not_recordable', 'quote', left(coalesce(x->>'quote', ''), 300)));
      end if;
    end loop;
    insert into pipeline.aer_section_reads (course_id, evidence_id, rule_md5, extractor, chars, sha256, rows, dropped, stats, reason, outcome, outcome_at)
    values ((p->>'course_id')::uuid, (p->>'evidence_id')::uuid, p->>'rule_md5', coalesce(p->>'extractor', 'unknown'), (p->>'chars')::int, p->>'sha256',
            v_keep, v_drop, case when jsonb_typeof(p->'stats') = 'object' then p->'stats' else '{}'::jsonb end, left(p->>'reason', 300),
            case when jsonb_array_length(v_keep) = 0 then 'no_row' end, case when jsonb_array_length(v_keep) = 0 then now() end)
    on conflict do nothing;
    get diagnostics v_n = row_count; v_pages := v_pages + v_n;
    if v_n > 0 then v_rows := v_rows + jsonb_array_length(v_keep); end if;
  end loop;
  return jsonb_build_object('pages', v_pages, 'rows', v_rows);
end $function$;
comment on function security.aer_section_record_v1(jsonb) is
  'v7.2 PR-A A1: records the heading_section reader''s answers (coverage-sweep aer_section_read) in pipeline.aer_section_reads, once per course, stored copy and rule value.';
revoke all on function security.aer_section_record_v1(jsonb) from public, anon, authenticated;
grant execute on function security.aer_section_record_v1(jsonb) to service_role;

-- 6. propose (Layer 4; never admitted here)
create or replace function security.aer_section_propose_v1()
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_ext constant text := 'aer-section-v1';  -- fixed: the reader version (aer-table-map.ts AER_SECTION_READER); a new version ships with its own change
  v_on int := security.pipeline_num_v1('aer_section.propose_on', 1)::int;
  v_cap int := security.pipeline_num_v1('aer_section.propose_max_pending', 400)::int;
  v_per int := security.pipeline_num_v1('aer_section.propose_per_run', 50)::int;
  v_conf numeric := security.pipeline_num_v1('aer_section.row_confidence', 0.9);
  v_pending int; v_room int; v_done int := 0; v_checked int := 0; v_out jsonb := '{}'::jsonb;
  pg record; g record; x jsonb; v_outcome text; v_max int; v_ids uuid[]; v_id uuid; v_review uuid; v_shared jsonb;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if v_on <> 1 then return jsonb_build_object('held', 'propose_off'); end if;
  select count(*) into v_pending from pipeline.layer4_review_items where field_code = 'course_entry_first_read' and status = 'pending' and proposed_value->>'reader' = 'aer_section';
  v_room := least(v_per, v_cap - v_pending);
  if v_room <= 0 then return jsonb_build_object('held', 'pending_cap', 'pending', v_pending); end if;
  for pg in select a.course_id, a.evidence_id, a.rule_md5, a.rows, a.dropped, a.stats, c.provider_id
              from pipeline.aer_section_reads a join catalogue.courses c on c.id = a.course_id and c.lifecycle_status = 'active'
             where a.outcome is null and jsonb_array_length(a.rows) > 0 order by a.read_at loop
    exit when v_done >= v_room;
    v_checked := v_checked + 1; v_outcome := null;
    if exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = pg.course_id and l.field in ('entry_requirements', 'all')) then v_outcome := 'locked';
    elsif exists (select 1 from security.provider_hidden_v1 h where h.provider_id = pg.provider_id) then v_outcome := 'provider_hidden';
    -- only academic entry rows count: a course holding only a lead-in sentence (a general note) is still proposed
    elsif exists (select 1 from catalogue.course_entry_requirements r where r.course_id = pg.course_id and r.status = 'active' and r.kind in ('prior_qualification', 'minimum_grade')) then v_outcome := 'has_rows';
    elsif exists (select 1 from pipeline.layer4_review_items r where r.entity_type = 'course' and r.entity_id = pg.course_id and r.field_code = 'course_entry_first_read' and r.status = 'pending') then v_outcome := 'pending_item';
    end if;
    if v_outcome is null then
      select p.provider_id, p.identity_basis, p.url, p.evidence_id, e.captured_at into g
        from pipeline.coverage_course_pages p left join pipeline.evidence_artifacts e on e.id = p.evidence_id
       where p.course_id = pg.course_id and p.status = 'bound' order by p.bound_at desc nulls last limit 1;
      if g.evidence_id is null then v_outcome := 'no_bound_page';
      elsif g.evidence_id is distinct from pg.evidence_id then v_outcome := 'page_changed';
      else
        v_max := security.course_entry_max_rows_v1(pg.provider_id);
        if jsonb_array_length(pg.rows) > v_max then v_outcome := 'held_over_row_limit'; end if;
      end if;
    end if;
    if v_outcome is not null then
      update pipeline.aer_section_reads set outcome = v_outcome, outcome_at = now() where course_id = pg.course_id and evidence_id = pg.evidence_id and rule_md5 = pg.rule_md5;
      v_out := jsonb_set(v_out, array[v_outcome], to_jsonb(coalesce((v_out->>v_outcome)::int, 0) + 1));
      continue;
    end if;
    v_shared := security.course_entry_shared_page_v1(pg.course_id);
    v_ids := '{}';
    for x in select * from jsonb_array_elements(pg.rows) loop
      insert into catalogue.course_entry_requirements(course_id, kind, audience, description, quote, source_url, evidence_id, confidence, as_at, status, provenance)
      values (pg.course_id, x->>'kind', coalesce(x->>'audience', 'all'), left(coalesce(x->>'description', x->>'quote'), 300), x->>'quote', g.url, pg.evidence_id, v_conf,
              coalesce(g.captured_at::date, current_date), 'proposed',
              jsonb_build_object('reader', 'aer_section', 'extractor', v_ext, 'rule', 'aer.heading_sections', 'rule_md5', pg.rule_md5, 'field', 'entry_requirements')
              || jsonb_strip_nulls(jsonb_build_object('pathway', x->>'pathway', 'joined_by', x->>'joined_by')))
      returning id into v_id;
      v_ids := v_ids || v_id;
    end loop;
    insert into pipeline.layer4_review_items(entity_type, entity_id, field_code, evidence_id, before_value, proposed_value, layer2_state, layer3_state, status, escalation_reason, change_control_ref)
    values ('course', pg.course_id, 'course_entry_first_read', pg.evidence_id,
            jsonb_build_object('active_rows', (select count(*) from catalogue.course_entry_requirements r where r.course_id = pg.course_id and r.status = 'active')),
            jsonb_build_object('reader', 'aer_section', 'extractor', v_ext, 'url', g.url, 'rows', cardinality(v_ids), 'limit', v_max, 'dropped', pg.dropped, 'notes', '[]'::jsonb,
              'sample', (select jsonb_agg(jsonb_build_object('id', r.id, 'kind', r.kind, 'audience', r.audience, 'description', r.description, 'quote', r.quote) order by r.kind)
                           from catalogue.course_entry_requirements r where r.id = any (v_ids))),
            jsonb_build_object('source', 'entry sentence block reader (AER v2 heading_section)', 'page', g.url, 'identity_basis', g.identity_basis,
                               'identity_admitted', security.coverage_identity_allowed(pg.provider_id, g.identity_basis, 'entry_requirements'),
                               'shared_page', v_shared, 'rule', 'aer.heading_sections', 'rule_md5', pg.rule_md5, 'stats', pg.stats),
            jsonb_build_object('reader', 'aer_section', 'extractor', v_ext, 'decider', 'person'),
            'pending', 'Course entry requirements read from the page''s own entry block by the heading_section reader (' || v_ext || '): a person decides; the machine never admits this read',
            'v7.2 PR-A A1')
    returning id into v_review;
    update catalogue.course_entry_requirements set provenance = provenance || jsonb_build_object('review_item_id', v_review) where id = any (v_ids);
    update pipeline.aer_section_reads set outcome = 'proposed', outcome_at = now(), review_item_id = v_review
     where course_id = pg.course_id and evidence_id = pg.evidence_id and rule_md5 = pg.rule_md5;
    v_done := v_done + 1;
  end loop;
  return jsonb_build_object('proposed', v_done, 'checked', v_checked, 'not_proposed', v_out, 'pending_before', v_pending);
end $function$;
comment on function security.aer_section_propose_v1() is
  'v7.2 PR-A A1: raises one Layer 4 course_entry_first_read item (reader aer_section, decider person) per recorded heading_section read with rows; its rows are written proposed with the item''s id, so approval in Layer 4 admits them through the existing path. Only active prior_qualification or minimum_grade rows count as the course already having academic entry rows.';
revoke all on function security.aer_section_propose_v1() from public, anon, authenticated;
grant execute on function security.aer_section_propose_v1() to service_role;

-- 7. the run (collect, send, propose), on the workflow dispatcher; p_provider scopes an on-demand run to one university
create or replace function security.aer_section_sweep_v1(p_provider uuid default null)
returns jsonb
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_ext constant text := 'aer-section-v1';  -- fixed: the reader version the worker must answer with
  v_on int := security.pipeline_num_v1('aer_section.sweep_on', 1)::int;
  v_calls int := security.pipeline_num_v1('aer_section.sweep_calls', 2)::int;
  v_max_open int := security.pipeline_num_v1('aer_section.sweep_max_open', 4)::int;
  v_lost int := security.pipeline_num_v1('aer_section.call_lost_minutes', 15)::int;
  v_per int := security.pipeline_num_v1('batch.aer_section_read', 40)::int;
  c record; resp record; v_body jsonb; v_rec jsonb; v_open int; v_n int; v_sent int := 0; v_got int := 0; v_open_ids uuid[]; v_items jsonb; v_pages jsonb; v_id bigint; i int;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  if security.maintenance_hold_v1() then return jsonb_build_object('held', 'maintenance'); end if;
  if not pg_try_advisory_xact_lock(hashtext('cf247.aer_section_sweep')) then return jsonb_build_object('skipped', 'another run is in progress'); end if;
  -- 1. collect the answers of earlier calls
  for c in select * from pipeline.aer_section_sweep_calls where collected_at is null order by sent_at loop
    select r.status_code, r.timed_out, r.error_msg, r.content::text as content into resp from net._http_response r where r.id = c.request_id;
    if not found then
      if c.sent_at < now() - make_interval(mins => v_lost) then update pipeline.aer_section_sweep_calls set collected_at = now(), status = 'lost' where request_id = c.request_id; end if;
      continue;
    end if;
    begin
      if resp.timed_out or resp.error_msg is not null or resp.status_code >= 300 then raise exception 'call failed'; end if;
      v_body := regexp_replace(resp.content, '(?<!\\)\\u0000', '', 'g')::jsonb;  -- a NUL escape cannot be cast to jsonb (as aer_det_sweep_v1)
      if v_body->>'reader' is distinct from v_ext then
        update pipeline.aer_section_sweep_calls set collected_at = now(), status = 'wrong_reader' where request_id = c.request_id; continue;
      end if;
      select coalesce(jsonb_agg(p || jsonb_build_object('extractor', v_ext)), '[]'::jsonb) into v_pages from jsonb_array_elements(coalesce(v_body->'pages', '[]'::jsonb)) p;
      v_rec := security.aer_section_record_v1(v_pages);
      update pipeline.aer_section_sweep_calls set collected_at = now(), status = 'ok', pages = (v_rec->>'pages')::int, rows = (v_rec->>'rows')::int where request_id = c.request_id;
      v_got := v_got + 1;
    exception when others then
      update pipeline.aer_section_sweep_calls set collected_at = now(), status = 'failed' where request_id = c.request_id;
    end;
  end loop;
  -- 2. send the next stored pages: the bound stored page of an active course of a university with an aer.heading_sections value, not yet read with
  --    this copy and this value, whose course has no active academic entry row and no Layer 4 entry read waiting
  select count(*) into v_open from pipeline.aer_section_sweep_calls where collected_at is null;
  v_n := least(v_calls, v_max_open - v_open);
  if v_on = 1 and v_n > 0 then
    select coalesce(array_agg(x::uuid), '{}') into v_open_ids from pipeline.aer_section_sweep_calls o, jsonb_array_elements_text(o.course_ids) x where o.collected_at is null;
    with prov0 as materialized (
      select pr.id provider_id, security.reader_rule_v1(pr.id, 'aer', 'heading_sections', null) v
        from catalogue.providers pr
       where (p_provider is null or pr.id = p_provider)
         and (exists (select 1 from pipeline.reader_rules r where r.scope = 'provider' and r.provider_id = pr.id and r.field = 'aer' and r.rule_key = 'heading_sections' and r.state = 'active')
              or exists (select 1 from pipeline.reader_rules r where r.scope = 'global' and r.field = 'aer' and r.rule_key = 'heading_sections' and r.state = 'active'))),
    prov as materialized (
      select p0.provider_id, security.aer_heading_section_mapping_v1(p0.v) mapping, md5(p0.v::text) rule_md5
        from prov0 p0
       where jsonb_typeof(p0.v) = 'array' and security.aer_heading_section_problem_v1(security.aer_heading_section_mapping_v1(p0.v)) is null),
    cand as (
      select g.course_id, g.evidence_id, e.storage_path, p.mapping v, p.rule_md5
        from prov p
        join catalogue.courses c2 on c2.provider_id = p.provider_id and c2.lifecycle_status = 'active'
        join pipeline.coverage_course_pages g on g.course_id = c2.id and g.status = 'bound' and g.evidence_id is not null
        join pipeline.evidence_artifacts e on e.id = g.evidence_id and e.storage_path is not null
       where not (g.course_id = any (v_open_ids))
         and not exists (select 1 from pipeline.manual_locks l where l.entity = 'course' and l.entity_id = g.course_id and l.field in ('entry_requirements', 'all'))
         and not exists (select 1 from catalogue.course_entry_requirements r where r.course_id = g.course_id and r.status = 'active' and r.kind in ('prior_qualification', 'minimum_grade'))
         and not exists (select 1 from pipeline.layer4_review_items r where r.entity_type = 'course' and r.entity_id = g.course_id and r.field_code = 'course_entry_first_read' and r.status = 'pending')
         and not exists (select 1 from pipeline.aer_section_reads d where d.course_id = g.course_id and d.evidence_id = g.evidence_id and d.rule_md5 = p.rule_md5))
    select coalesce(jsonb_agg(jsonb_build_object('course_id', t.course_id, 'evidence_id', t.evidence_id, 'storage_path', t.storage_path, 'mapping', t.v, 'rule_md5', t.rule_md5)
                              order by t.course_id), '[]'::jsonb) into v_items
      from (select * from cand order by course_id limit v_per * v_n) t;
    for i in 0 .. v_n - 1 loop
      exit when i * v_per >= jsonb_array_length(v_items);
      select coalesce(jsonb_agg(e.item), '[]'::jsonb) into v_pages from jsonb_array_elements(v_items) with ordinality e(item, o) where e.o > i * v_per and e.o <= (i + 1) * v_per;
      v_id := pipeline.svc_pilot_submit_nonce('coverage-sweep', jsonb_build_object('mode', 'aer_section_read', 'items', v_pages));
      insert into pipeline.aer_section_sweep_calls (request_id, course_ids, status) values (v_id, (select coalesce(jsonb_agg(p->>'course_id'), '[]'::jsonb) from jsonb_array_elements(v_pages) p), 'sent');
      v_sent := v_sent + 1;
    end loop;
  end if;
  -- 3. propose what has been read
  return jsonb_build_object('collected', v_got, 'calls_sent', v_sent, 'open_calls', v_open, 'propose', security.aer_section_propose_v1());
end $function$;
comment on function security.aer_section_sweep_v1(uuid) is
  'v7.2 PR-A A1: the entry sentence block run (rollup target aer-section-read): collects answers of coverage-sweep aer_section_read, sends the next stored course pages of universities with an aer.heading_sections value (stored copies only, $0), and proposes to Layer 4. p_provider scopes an on-demand run to one university.';
revoke all on function security.aer_section_sweep_v1(uuid) from public, anon, authenticated;
grant execute on function security.aer_section_sweep_v1(uuid) to service_role;

-- 8. the dispatcher row (G1), catalogued; no cron job
insert into pipeline.rollup_targets (target_code, legacy_job, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, max_age, note)
values ('aer-section-read', null, 'select security.aer_section_sweep_v1()', md5('select security.aer_section_sweep_v1()'),
        '*/10 * * * *', 'A', 33, true, 'live', 30000, interval '1 hour',
        'v7.2 PR-A A1: entry sentence blocks on stored course pages (AER v2 heading_section) for universities with an aer.heading_sections value; proposals to Layer 4 only; $0.')
on conflict do nothing;
insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('aer-section-read', 'AER', 28, 'Entry sentence blocks from stored course pages',
        'Reads the entry block a university prints on its course pages (its own headings, set as the reader rule aer.heading_sections) from the stored copy, and proposes each requirement line to Layer 4 for a person; nothing is admitted by the machine.',
        6, true, null)
on conflict do nothing;

insert into pipeline.component_register (kind, name, layer, area, purpose, status, replaces, introduced_in, note) values
  ('table', 'pipeline.aer_section_reads', 'L3 read', 'AER', 'Heading_section reads of stored course pages and their proposal outcome', 'active', '{}'::text[], 'v7.2 PR-A A1', 'Platform Admin 9 Dec 2026 17:45'),
  ('table', 'pipeline.aer_section_sweep_calls', 'L3 read', 'AER', 'Calls to coverage-sweep aer_section_read and their answers', 'active', '{}'::text[], 'v7.2 PR-A A1', 'Platform Admin 9 Dec 2026 17:45'),
  ('function', 'security.aer_section_sweep_v1', 'L3 read', 'AER', 'Entry sentence block run: collect, send, propose', 'active', '{}'::text[], 'v7.2 PR-A A1', 'Platform Admin 9 Dec 2026 17:45'),
  ('function', 'security.aer_section_record_v1', 'L3 read', 'AER', 'Records heading_section reads', 'active', '{}'::text[], 'v7.2 PR-A A1', 'Platform Admin 9 Dec 2026 17:45'),
  ('function', 'security.aer_section_propose_v1', 'L4 admit', 'AER', 'Raises Layer 4 course entry items from heading_section reads (person decides)', 'active', '{}'::text[], 'v7.2 PR-A A1', 'Platform Admin 9 Dec 2026 17:45'),
  ('function', 'security.aer_heading_section_problem_v1', 'L3 read', 'AER', 'Checks a heading_section mapping (reader rule aer.heading_sections)', 'active', '{}'::text[], 'v7.2 PR-A A1', 'Platform Admin 9 Dec 2026 17:45'),
  ('job', 'aer-section-read', 'L3 read', 'AER', 'Rollup target: entry sentence blocks, every 10 minutes', 'active', '{}'::text[], 'v7.2 PR-A A1', 'Platform Admin 9 Dec 2026 17:45'),
  ('setting', 'reader_rules.aer.heading_sections', 'L3 read', 'AER', 'Reader rule: a university''s course-page entry block (heading_section mapping)', 'active', '{}'::text[], 'v7.2 PR-A A1', 'Platform Admin 9 Dec 2026 17:45')
on conflict do nothing;
