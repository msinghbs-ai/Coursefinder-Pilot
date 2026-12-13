-- CF-247 s1931 (design change part C, readers that improve themselves; Platform Admin approval by name 12 Dec 2026 07:38 and 07:59, with the
-- ruling: reading rules and mapping versions that pass qualification on the confirmed build switch on automatically, logged and reversible).
-- Replaces: nothing (new step beside the mapping autobuilder s1925; the reader holds READER_NO_FEE_PATTERN, READER_NO_INTAKE_PATTERN and
--           READER_NO_MATCH, recorded by s1924, had no automatic route to a new rule)
-- Retires: nothing
--
-- A university whose bound course pages the reader holds with no fee or intake pattern, or with a pattern that matches nothing, on at least
-- layer3_rules.min_holds courses gets one Layer 3 proposal: up to layer3_rules.sample_pages of those pages' own stored text (and up to
-- layer3_rules.kept_pages pages the current rule already reads, so a replacement never loses one) go to coverage-sweep mode rule_propose, which asks
-- the pinned model of route adapter_builder (data collection denied) for the missing rule and judges the answer with the reader's own functions.
-- Only a block that reads on at least mapping.pattern_min_hits sample pages, in their own words, comes back; it is saved here as a DRAFT mapping
-- (the latest version plus that block). The existing row-level requalification then qualifies it on fresh pages and the auto-switch switches it on.
-- The model proposes rules only, never a value. No university, course, URL, word list, pattern, amount, date or period in this file: the words that
-- choose which lines of a page are sent are the reader rules fees.autobuild_label_patterns, fees.aud_markers and intakes.autobuild_label_patterns.
-- Not a d74_ function: the D74 build key does not move.

insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values ('pipeline', 'layer3_rules.enabled', 'Layer 3 reading rules: switch',
        '1: universities whose pages the reader holds for a missing or unmatched fee or intake rule get a Layer 3 rule proposal; 0: off.',
        'number', to_jsonb(1), 0, 1, 'switch', 'Layer 3 reading rules', 'security.layer3_rule_proposal_tick_v1', 3961, 'CF-247 s1931 (Platform Admin approval 12 Dec 2026 07:38 and 07:59)'),
       ('pipeline', 'layer3_rules.min_holds', 'Layer 3 reading rules: held courses before a proposal',
        'How many of a university''s courses the reader must hold for one field (no rule, or a rule that matches nothing) before Layer 3 proposes a rule.',
        'number', to_jsonb(5), 1, 1000, 'courses', 'Layer 3 reading rules', 'security.layer3_rule_proposal_tick_v1', 3962, 'CF-247 s1931 (Platform Admin approval 12 Dec 2026 07:38 and 07:59)'),
       ('pipeline', 'layer3_rules.window_hours', 'Layer 3 reading rules: holds counted over',
        'The field check ledger holds counted for a proposal are those checked in this many hours.',
        'number', to_jsonb(48), 1, 720, 'hours', 'Layer 3 reading rules', 'security.layer3_rule_proposal_tick_v1', 3963, 'CF-247 s1931 (Platform Admin approval 12 Dec 2026 07:38 and 07:59)'),
       ('pipeline', 'layer3_rules.retry_hours', 'Layer 3 reading rules: wait before proposing again',
        'A university gets another proposal only this many hours after its last one.',
        'number', to_jsonb(24), 1, 720, 'hours', 'Layer 3 reading rules', 'security.layer3_rule_proposal_tick_v1', 3964, 'CF-247 s1931 (Platform Admin approval 12 Dec 2026 07:38 and 07:59)'),
       ('pipeline', 'layer3_rules.text_wait_hours', 'Layer 3 reading rules: wait for page text',
        'When too few held pages have page text, it is asked ($0) and the university is tried again after this many hours.',
        'number', to_jsonb(2), 1, 72, 'hours', 'Layer 3 reading rules', 'security.layer3_rule_proposal_tick_v1', 3965, 'CF-247 s1931 (Platform Admin approval 12 Dec 2026 07:38 and 07:59)'),
       ('pipeline', 'layer3_rules.per_tick', 'Layer 3 reading rules: universities a tick',
        'How many universities get a proposal in one tick (each is one model call on route adapter_builder, inside that route''s daily limits).',
        'number', to_jsonb(2), 1, 20, 'universities', 'Layer 3 reading rules', 'security.layer3_rule_proposal_tick_v1', 3966, 'CF-247 s1931 (Platform Admin approval 12 Dec 2026 07:38 and 07:59)'),
       ('pipeline', 'layer3_rules.sample_pages', 'Layer 3 reading rules: held pages sent',
        'How many held course pages (their stored page text) one proposal sends and judges the answer on.',
        'number', to_jsonb(4), 2, 10, 'pages', 'Layer 3 reading rules', 'security.layer3_rule_proposal_tick_v1; public.svc_layer3_rule_proposal_get_v1', 3967, 'CF-247 s1931 (Platform Admin approval 12 Dec 2026 07:38 and 07:59)'),
       ('pipeline', 'layer3_rules.kept_pages', 'Layer 3 reading rules: pages already read, checked for no loss',
        'How many of the university''s other course pages are checked so a proposed rule never reads differently where the current rule reads.',
        'number', to_jsonb(2), 0, 10, 'pages', 'Layer 3 reading rules', 'security.layer3_rule_proposal_tick_v1', 3968, 'CF-247 s1931 (Platform Admin approval 12 Dec 2026 07:38 and 07:59)'),
       ('pipeline', 'layer3_rules.chars_per_page', 'Layer 3 reading rules: characters of each page sent',
        'The most characters of each sample page sent to the model (the lines printing the target year or the field words, with one line either side).',
        'number', to_jsonb(3000), 500, 20000, 'characters', 'Layer 3 reading rules', 'public.svc_layer3_rule_proposal_get_v1 (coverage-sweep focusText)', 3969, 'CF-247 s1931 (Platform Admin approval 12 Dec 2026 07:38 and 07:59)')
on conflict (toolset_key, key) do nothing;

create table if not exists pipeline.layer3_rule_proposals (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null,
  base_version integer not null,
  reporting_year integer not null,
  fields text[] not null,
  holds jsonb not null default '{}'::jsonb,
  samples jsonb not null default '[]'::jsonb,
  state text not null default 'queued',
  answer jsonb,
  checks jsonb,
  saved_version integer,
  model text,
  cost numeric not null default 0,
  created_at timestamptz not null default now(),
  answered_at timestamptz
);
comment on table pipeline.layer3_rule_proposals is 'CF-247 s1931: one Layer 3 reading rule proposal per university and try: the reader holds that started it, the stored pages sent, the model''s answer, the reader''s own checks of it on those pages, and the draft mapping version saved (if any). Proposals only: never a value.';
create index if not exists layer3_rule_proposals_provider_idx on pipeline.layer3_rule_proposals (provider_id, created_at desc);
alter table pipeline.layer3_rule_proposals enable row level security;
revoke all on pipeline.layer3_rule_proposals from public, anon, authenticated;

create or replace function security.layer3_rule_proposal_tick_v1()
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
-- CF-247 s1931: the scheduled step (rollup target layer3-rule-proposal): pick held universities, choose their sample pages, send one proposal each
declare
  v_year integer := security.d74_reporting_year_v1();
  v_min integer := greatest(1, security.pipeline_num_v1('layer3_rules.min_holds', 5)::integer);
  v_hits integer := greatest(2, security.pipeline_num_v1('mapping.pattern_min_hits', 2)::integer);
  v_n integer := greatest(2, security.pipeline_num_v1('layer3_rules.sample_pages', 4)::integer);
  v_kept integer := greatest(0, security.pipeline_num_v1('layer3_rules.kept_pages', 2)::integer);
  r record; v_id uuid; v_fields text[]; v_held jsonb; v_keep jsonb; v_ask uuid[]; v_out jsonb := '[]'::jsonb;
begin
  if security.pipeline_num_v1('layer3_rules.enabled', 1) < 1 then return jsonb_build_object('enabled', false); end if;
  if not pg_try_advisory_xact_lock(hashtext('layer3-rule-proposal')) then return jsonb_build_object('busy', true); end if;
  for r in
    with holds as (
      select l.provider_id,
             count(distinct l.course_id) filter (where l.field = 'fees' and l.held_reasons && array['READER_NO_FEE_PATTERN', 'READER_NO_MATCH']) fee_n,
             count(distinct l.course_id) filter (where l.field = 'intakes' and l.held_reasons && array['READER_NO_INTAKE_PATTERN', 'READER_NO_MATCH']) int_n
        from pipeline.field_check_ledger l
       where l.outcome = 'held' and l.reporting_year = v_year
         and l.last_checked_at > now() - make_interval(hours => security.pipeline_num_v1('layer3_rules.window_hours', 48)::integer)
       group by l.provider_id)
    select h.provider_id, h.fee_n, h.int_n, lv.version, lv.mapping, lv.state
      from holds h
      join lateral (select v.version, v.mapping, v.state, v.source_ref from pipeline.uni_adapter_mapping_versions v
                     where v.provider_id = h.provider_id order by v.version desc limit 1) lv on true
     where (h.fee_n >= v_min or h.int_n >= v_min)
       -- a draft the autobuilder or Layer 3 saved is waiting for its qualification: no new proposal on top of it
       and not (lv.state = 'draft' and (coalesce(lv.source_ref, '') like 'autobuild:%' or coalesce(lv.source_ref, '') like 'layer3:%'))
       and not exists (select 1 from pipeline.layer3_rule_proposals p where p.provider_id = h.provider_id
                         and p.created_at > now() - make_interval(hours => case when p.state = 'waiting_text'
                                                                               then security.pipeline_num_v1('layer3_rules.text_wait_hours', 2)::integer
                                                                               else security.pipeline_num_v1('layer3_rules.retry_hours', 24)::integer end))
     order by greatest(h.fee_n, h.int_n) desc, h.provider_id
     limit greatest(1, security.pipeline_num_v1('layer3_rules.per_tick', 2)::integer)
  loop
    begin
      v_fields := array_remove(array[case when r.fee_n >= v_min then 'fees' end, case when r.int_n >= v_min then 'intakes' end], null);
      -- held pages: the latest own-host page text of held courses that prints the course's own code and the marker (s1925's page choice)
      select coalesce(jsonb_agg(jsonb_build_object('course_id', z.course_id, 'evidence_id', z.evidence_id, 'role', 'held')), '[]'::jsonb) into v_held
        from (select p.course_id, p.evidence_id
                from security.mapping_autobuild_pages_v1(r.provider_id, r.mapping->'page_view'->>'marker') p
               where exists (select 1 from pipeline.field_check_ledger l where l.course_id = p.course_id and l.reporting_year = v_year and l.outcome = 'held'
                               and l.field = any(v_fields) and l.held_reasons && array['READER_NO_FEE_PATTERN', 'READER_NO_INTAKE_PATTERN', 'READER_NO_MATCH'])
               order by p.captured_at desc nulls last limit v_n) z;
      select coalesce(jsonb_agg(jsonb_build_object('course_id', z.course_id, 'evidence_id', z.evidence_id, 'role', 'kept')), '[]'::jsonb) into v_keep
        from (select p.course_id, p.evidence_id
                from security.mapping_autobuild_pages_v1(r.provider_id, r.mapping->'page_view'->>'marker') p
               where not exists (select 1 from jsonb_array_elements(v_held) x where (x->>'course_id')::uuid = p.course_id)
               order by p.captured_at desc nulls last limit v_kept) z;
      if jsonb_array_length(v_held) < v_hits then
        -- too few held pages with page text: ask it for their latest stored captures ($0, the existing route), try again after the wait
        select array_agg(y.id) into v_ask from (
          select distinct on (l.course_id) e.id
            from pipeline.field_check_ledger l
            join pipeline.evidence_artifacts e on e.entity_id = l.course_id and e.mime_type = 'text/html' and e.storage_path is not null
           where l.provider_id = r.provider_id and l.reporting_year = v_year and l.outcome = 'held' and l.field = any(v_fields)
             and l.held_reasons && array['READER_NO_FEE_PATTERN', 'READER_NO_INTAKE_PATTERN', 'READER_NO_MATCH']
           order by l.course_id, e.captured_at desc nulls last limit v_n * 3) y
         where not exists (select 1 from pipeline.reader_job_results t where t.evidence_id = y.id and t.route = 'page_text_v1' and t.status = 'ok');
        if coalesce(cardinality(v_ask), 0) > 0 then
          perform security.page_text_ensure_v1(r.provider_id, v_ask, 'CF-247 s1931 Layer 3 reading rules: page text of held pages', cardinality(v_ask));
        end if;
        insert into pipeline.layer3_rule_proposals (provider_id, base_version, reporting_year, fields, holds, samples, state, checks)
        values (r.provider_id, r.version, v_year, v_fields, jsonb_build_object('fees', r.fee_n, 'intakes', r.int_n), v_held, 'waiting_text',
                jsonb_build_object('text_asked', coalesce(cardinality(v_ask), 0), 'held_pages_with_text', jsonb_array_length(v_held)))
        returning id into v_id;
        v_out := v_out || jsonb_build_object('provider', r.provider_id, 'proposal', v_id, 'state', 'waiting_text');
        continue;
      end if;
      insert into pipeline.layer3_rule_proposals (provider_id, base_version, reporting_year, fields, holds, samples, state)
      values (r.provider_id, r.version, v_year, v_fields, jsonb_build_object('fees', r.fee_n, 'intakes', r.int_n), v_held || v_keep, 'sent')
      returning id into v_id;
      perform pipeline.svc_pilot_submit_nonce('coverage-sweep', jsonb_build_object('mode', 'rule_propose', 'proposal_id', v_id));
      v_out := v_out || jsonb_build_object('provider', r.provider_id, 'proposal', v_id, 'state', 'sent', 'fields', to_jsonb(v_fields));
    exception when others then
      insert into pipeline.layer3_rule_proposals (provider_id, base_version, reporting_year, fields, state, checks)
      values (r.provider_id, r.version, v_year, coalesce(v_fields, '{}'), 'error', jsonb_build_object('sqlstate', sqlstate, 'message', left(sqlerrm, 500)));
      v_out := v_out || jsonb_build_object('provider', r.provider_id, 'error', left(sqlerrm, 200));
    end;
  end loop;
  return jsonb_build_object('proposals', v_out);
end
$function$;
revoke all on function security.layer3_rule_proposal_tick_v1() from public, anon, authenticated;

create or replace function public.svc_layer3_rule_proposal_get_v1(p_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public
as $function$
-- CF-247 s1931: what coverage-sweep mode rule_propose needs for one proposal: the university, the target year, the latest mapping, the sample pages'
-- own stored text, the pinned model of route adapter_builder, and the configured words that choose which lines are sent (reader rules)
declare p pipeline.layer3_rule_proposals; v_map jsonb; v_model jsonb; v_focus text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into p from pipeline.layer3_rule_proposals where id = p_id and state = 'sent';
  if p.id is null then return null; end if;
  select v.mapping into v_map from pipeline.uni_adapter_mapping_versions v where v.provider_id = p.provider_id and v.version = p.base_version;
  v_model := security.adapter_builder_model_for_v1(p.provider_id);
  select string_agg(x, '|') into v_focus from unnest(array[
    security.mapping_autobuild_alt_v1(security.reader_rule_v1(p.provider_id, 'fees', 'autobuild_label_patterns', '[]'::jsonb)),
    security.mapping_autobuild_alt_v1(security.reader_rule_v1(p.provider_id, 'fees', 'aud_markers', '[]'::jsonb)),
    security.mapping_autobuild_alt_v1(security.reader_rule_v1(p.provider_id, 'intakes', 'autobuild_label_patterns', '[]'::jsonb))]) x where x is not null;
  return jsonb_build_object(
    'id', p.id, 'provider_id', p.provider_id, 'year', p.reporting_year, 'fields', to_jsonb(p.fields), 'mapping', coalesce(v_map, '{}'::jsonb),
    'provider_name', (select coalesce(pr.display_name, pr.canonical_name) from catalogue.providers pr where pr.id = p.provider_id),
    'min_hits', greatest(2, security.pipeline_num_v1('mapping.pattern_min_hits', 2)::integer),
    'chars_per_page', security.pipeline_num_v1('layer3_rules.chars_per_page', 3000)::integer,
    'focus', v_focus, 'model', v_model->>'model', 'model_profile', v_model->>'code',
    'samples', coalesce((select jsonb_agg(jsonb_build_object('course_id', s->>'course_id', 'evidence_id', s->>'evidence_id', 'role', s->>'role',
                                                             'code', (select cr.registration_code from catalogue.course_registrations cr
                                                                       where cr.course_id = (s->>'course_id')::uuid and lower(cr.scheme) = 'cricos' limit 1),
                                                             'text', (select t.output->>'text' from pipeline.reader_job_results t
                                                                       where t.evidence_id = (s->>'evidence_id')::uuid and t.route = 'page_text_v1' and t.status = 'ok'
                                                                       order by t.recorded_at desc limit 1)))
                           from jsonb_array_elements(p.samples) s), '[]'::jsonb));
end
$function$;
revoke all on function public.svc_layer3_rule_proposal_get_v1(uuid) from public, anon, authenticated;
grant execute on function public.svc_layer3_rule_proposal_get_v1(uuid) to service_role;

create or replace function public.svc_layer3_rule_proposal_record_v1(p_id uuid, p_result jsonb, p_cost numeric, p_model text)
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public
as $function$
-- CF-247 s1931: record the answer and the reader's checks; save the blocks the checks kept as a DRAFT mapping (the latest version plus those blocks)
declare p pipeline.layer3_rule_proposals; v_latest record; v_map jsonb; v_b jsonb := coalesce(p_result->'blocks', '{}'::jsonb); v_save jsonb; v_state text;
begin
  if current_user <> 'postgres' and coalesce(auth.role(), '') <> 'service_role' then raise exception 'service_role required' using errcode = '42501'; end if;
  select * into p from pipeline.layer3_rule_proposals where id = p_id and state = 'sent' for update;
  if p.id is null then return jsonb_build_object('ok', false, 'reason', 'NOT_SENT'); end if;
  select v.version, v.mapping into v_latest from pipeline.uni_adapter_mapping_versions v where v.provider_id = p.provider_id order by v.version desc limit 1;
  if p_result ? 'error' then v_state := 'error';
  elsif not (v_b ? 'fee' or v_b ? 'intakes') then v_state := 'nothing_kept';
  elsif v_latest.version <> p.base_version then v_state := 'superseded';  -- a newer version arrived meanwhile: nothing is saved on top of it
  else
    v_map := v_latest.mapping;
    if v_b ? 'fee' then
      v_map := jsonb_set(v_map, '{patterns}', coalesce(v_map->'patterns', '{}'::jsonb) || jsonb_build_object('fee', v_b->'fee'->>'pattern'));
      v_map := jsonb_set(v_map, '{fee}', coalesce(v_map->'fee', '{}'::jsonb) || jsonb_build_object('period', v_b->'fee'->>'period'));
    end if;
    if v_b ? 'intakes' then
      v_map := jsonb_set(v_map, '{patterns}', coalesce(v_map->'patterns', '{}'::jsonb) || jsonb_build_object('intakes',
                 (select coalesce(jsonb_agg(distinct x), '[]'::jsonb) from jsonb_array_elements(
                    case when jsonb_typeof(v_map->'patterns'->'intakes') = 'array' then v_map->'patterns'->'intakes' else '[]'::jsonb end || (v_b->'intakes')) x)));
    end if;
    begin
      v_save := security.uni_adapter_mapping_save_v1(p.provider_id, v_map, 'draft',
                  jsonb_build_object('layer3', jsonb_build_object('proposal', p.id, 'base_version', p.base_version, 'year', p.reporting_year,
                                                                   'hits', p_result->'hits', 'blocks', v_b, 'model', p_model)),
                  'CF-247 s1931 Layer 3 reading rules (Platform Admin approval 12 Dec 2026 07:38 and 07:59): '
                    || concat_ws(' and ', case when v_b ? 'fee' then 'fee' end, case when v_b ? 'intakes' then 'intake' end)
                    || ' rule proposed from the university''s stored pages and read by the reader on them; draft only, qualification and switching on are separate steps',
                  'layer3:' || p.id);
      v_state := 'drafted';
    exception when others then
      v_state := 'save_refused';
      p_result := p_result || jsonb_build_object('save_error', left(sqlerrm, 300));
    end;
  end if;
  update pipeline.layer3_rule_proposals
     set state = v_state, answer = p_result->'answer', checks = p_result - 'answer', model = p_model, cost = coalesce(p_cost, 0), answered_at = now(),
         saved_version = (v_save->>'version')::integer
   where id = p.id;
  return jsonb_build_object('ok', true, 'state', v_state, 'saved_version', (v_save->>'version')::integer);
end
$function$;
revoke all on function public.svc_layer3_rule_proposal_record_v1(uuid, jsonb, numeric, text) from public, anon, authenticated;
grant execute on function public.svc_layer3_rule_proposal_record_v1(uuid, jsonb, numeric, text) to service_role;

-- G1: the scheduled step, in the second scheduler lane
insert into pipeline.rollup_targets (target_code, legacy_job, call_sql, call_md5, schedule, rollup_group, priority, enabled, mode, expected_ms, max_age, note)
values ('layer3-rule-proposal', null, 'select security.layer3_rule_proposal_tick_v1()', md5('select security.layer3_rule_proposal_tick_v1()'), '11-59/15 * * * *', 'B', 7, true, 'live',
        20000, interval '2 hours',
        'CF-247 s1931 (Platform Admin approval 12 Dec 2026 07:38 and 07:59, part C): Layer 3 proposes missing or unmatched fee and intake rules from stored pages; the reader judges them; drafts only.')
on conflict (target_code) do nothing;
insert into pipeline.automation_catalogue (jobname, area, sort, label, description, control_rank, batch_editable, layer23_stage)
values ('layer3-rule-proposal', 'Platform upkeep', 34, 'Layer 3 reading rules: propose rules where the reader holds pages',
        'Every 15 minutes: for universities whose course pages the reader holds with no fee or intake rule, or a rule that matches nothing, sends a few of those pages'' stored text to the pinned model of route adapter_builder, checks the proposed rule with the reader''s own functions on those pages, and saves only what reads as a draft mapping; requalification and the auto-switch decide the rest.',
        6, true, null)
on conflict (jobname) do nothing;
