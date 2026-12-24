-- CF-247 s2176 Untether-Core (COORD-S1 release 168 item 2; release 169 §5(2)): UniFinder authors academic entry table mappings as drafts. Untether-Core
-- is a §6 name of V743-UNTETHER-PROGRAMME, approved by name 20 Dec 2026 22:55 and in the "Two-day marathon" approval of 21 Dec 2026 22:26.
--   * An entry run (UniFinder field entry, which already proposes aer rule values: security.unifinder_record_v1 takes aer keys for it) now reads the
--     university's entry source pages, registered and aer.sources (s2175), not superseded, own site, with a page text reading on the same bytes,
--     instead of its course pages (security.unifinder_run_v1). Its bundle lists each entry source with the mapping the container reads it by today
--     (security.unifinder_settings_v1).
--   * Its answer may carry aer_mapping_proposals: [{evidence_id, mapping, quote}]. Each is checked (an entry source page of the run; the mapping passes
--     security.aer_table_mapping_save_v1's own shape check, run and rolled back; the quote is printed on that page) and kept ONLY as a draft in the new
--     table pipeline.aer_mapping_drafts. No draft is read: the container reads pipeline.aer_table_mappings only.
--   * security.aer_mapping_draft_decide_v1(draft, 'promote' | 'refuse', reason): COORD-S1 (a direct database session) promotes a draft into
--     pipeline.aer_table_mappings (security.aer_table_mapping_save_v1, state trial, logged) or refuses it. The service role, and so UniFinder, cannot
--     decide (no self-approval, release 168 "COORD-S1 qualifies UniFinder's AER drafts"). A promoted mapping is read by the next Admit now aer read,
--     whose rows still go through Layer 4 and the native adapter with D-R3 unchanged (release 169 §3).
--   * Prompt wording is not code: COORD-S1 sets a new UniFinder prompt version (security.unifinder_prompt_set_v1) that asks for aer_mapping_proposals.
--     UniFinder still runs only once the Platform Admin's paste file PASTE-20261210-unifinder-route.sql adds unifinder_v1 to reader_jobs_route_check
--     (S1-Build NEEDS-PA 22 Dec 06:22); until then security.unifinder_run_v1 refuses ROUTE_NOT_ENABLED, as before.
--   * Live definitions edited (read 24 Dec 2026 21:55 AEDT; the migration stops if any differs):
--       security.unifinder_record_v1(uuid,text,jsonb,text) md5 38047611ec8e0dc59daa1e4eacb14a94
--       security.unifinder_run_v1()                          md5 8fb4f6b39d771157b1785d3c2e5a856d
--       security.unifinder_settings_v1(uuid[])               md5 a7b568fd3583c618d0d9e66d6f65e03b
-- No catalogue value: no university, address, country, qualification, minimum, year, model id or prompt wording. G3 untouched. Nothing dropped or
-- deleted. No job (the existing unifinder-runner target is unchanged). No setting. Spend: none added (the run's existing caps apply).
-- Replaces: nothing (UniFinder had no way to propose an entry table mapping; mappings were saved only by hand)
-- Retires: nothing
-- Guards: tests/uat/cf-247-s2176-unifinder-aer-mapping-drafts-contract.spec.mjs; rolled-back database test supabase/tests/s2176_unifinder_aer_mapping_drafts.sql

set local lock_timeout = '10s';  -- fixed: lock wait for the function definitions

do $pre$
begin
  if md5(pg_get_functiondef('security.unifinder_record_v1(uuid,text,jsonb,text)'::regprocedure)) <> '38047611ec8e0dc59daa1e4eacb14a94' then
    raise exception 's2176 pre-flight: security.unifinder_record_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.unifinder_run_v1()'::regprocedure)) <> '8fb4f6b39d771157b1785d3c2e5a856d' then
    raise exception 's2176 pre-flight: security.unifinder_run_v1 differs from the definition read'; end if;
  if md5(pg_get_functiondef('security.unifinder_settings_v1(uuid[])'::regprocedure)) <> 'a7b568fd3583c618d0d9e66d6f65e03b' then
    raise exception 's2176 pre-flight: security.unifinder_settings_v1 differs from the definition read'; end if;
  if to_regprocedure('security.aer_rule_sources_sync_v1(uuid)') is null then
    raise exception 's2176 pre-flight: security.aer_rule_sources_sync_v1 (s2175) is not live'; end if;
end $pre$;

create table if not exists pipeline.aer_mapping_drafts (
  id uuid primary key default gen_random_uuid(),
  provider_id uuid not null references catalogue.providers(id),
  source_id uuid not null references pipeline.entry_matrix_sources(id),
  evidence_id uuid not null references pipeline.evidence_artifacts(id),
  mapping jsonb not null check (jsonb_typeof(mapping) = 'object'),
  quote text not null check (btrim(quote) <> ''),
  unifinder_run_id bigint references pipeline.unifinder_runs(id),
  state text not null default 'draft' check (state in ('draft', 'promoted', 'refused')),
  decided_by text,
  decided_at timestamptz,
  decision_reason text,
  mapping_id uuid references pipeline.aer_table_mappings(id),
  created_at timestamptz not null default now()
);
comment on table pipeline.aer_mapping_drafts is 'CF-247 s2176 (Untether-Core, COORD-S1 release 168 item 2): academic entry table mappings proposed by UniFinder for an entry source page, each with its quote on that stored page; drafts only, never read by the container; COORD-S1 or a PIM Admin promotes one into pipeline.aer_table_mappings with security.aer_mapping_draft_decide_v1, or refuses it';
create index if not exists aer_mapping_drafts_provider_state_idx on pipeline.aer_mapping_drafts (provider_id, state, created_at);
alter table pipeline.aer_mapping_drafts enable row level security;
revoke all on table pipeline.aer_mapping_drafts from public, anon, authenticated;

create or replace function security.unifinder_record_v1(p_evidence uuid, p_status text, p_output jsonb, p_error text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  r pipeline.unifinder_runs; a jsonb := p_output->'answer'; v_cost numeric := coalesce((p_output->>'cost')::numeric, 0);
  v_patch jsonb; v_rules jsonb := '{}'::jsonb; v_ok int := 0; v_bad jsonb := '[]'::jsonb; p jsonb; k record; v_text text;
  v_base jsonb; v_new jsonb; v_save jsonb; v_cal int := 0;
  v_src uuid; v_ev uuid; v_maps int := 0;  -- s2176
begin
  select * into r from pipeline.unifinder_runs u where u.anchor_evidence_id = p_evidence and u.state = 'submitted' order by u.id desc limit 1 for update;
  if r.id is null then return jsonb_build_object('ok', false, 'reason', 'NO_SUBMITTED_RUN'); end if;
  if p_status <> 'ok' or jsonb_typeof(a) <> 'object' then
    update pipeline.unifinder_runs set state = 'failed', cost_usd = v_cost, finished_at = now(), result = jsonb_build_object('error', left(coalesce(p_error, 'no answer'), 300)) where id = r.id;
    insert into pipeline.admin_control_events(area, action, target, detail)
    values ('unifinder', 'run_failed', 'unifinder_runs:' || r.id, jsonb_build_object('provider_id', r.provider_id, 'field', r.field, 'error', left(coalesce(p_error, 'no answer'), 300), 'cost_usd', v_cost));
    return jsonb_build_object('ok', true, 'state', 'failed');
  end if;
  -- the block: for the run's field only, an object
  v_patch := case when jsonb_typeof(a->'mapping_patch') = 'object' and jsonb_typeof(a->'mapping_patch'->r.field) = 'object' then a->'mapping_patch'->r.field end;
  if jsonb_typeof(a->'mapping_patch') = 'object' and exists (select from jsonb_object_keys(a->'mapping_patch') kk where kk <> r.field) then
    v_bad := v_bad || jsonb_build_array(jsonb_build_object('mapping_patch', 'only the run''s field may be changed'));
  end if;
  -- the rule proposals: registered keys of the field (or all), values of the key's kind, quotes printed on the run's stored page texts
  for p in select value from jsonb_array_elements(case when jsonb_typeof(a->'rule_proposals') = 'array' then a->'rule_proposals' else '[]'::jsonb end) loop
    select rk.field, rk.rule_key, rk.value_kind into k from pipeline.reader_rule_keys rk
     where rk.rule_key = p->>'rule_key' and rk.field = coalesce(p->>'field', r.field)
       and (rk.field = r.field or rk.field = 'all' or (r.field = 'entry' and rk.field = 'aer')) limit 1;
    if k.rule_key is null then v_bad := v_bad || jsonb_build_array(jsonb_build_object('rule_key', p->>'rule_key', 'why', 'not a registered key of this field')); continue; end if;
    if jsonb_typeof(p->'value') <> 'array' or jsonb_array_length(p->'value') = 0
       or exists (select from jsonb_array_elements(p->'value') x where jsonb_typeof(x) <> 'string' or btrim(x #>> '{}') = '') then
      v_bad := v_bad || jsonb_build_array(jsonb_build_object('rule_key', k.rule_key, 'why', 'value is not a list of words')); continue;
    end if;
    if k.value_kind in ('regex_list', 'pattern_list') then
      begin
        perform '' ~* (x #>> '{}') from jsonb_array_elements(p->'value') x;
      exception when invalid_regular_expression then
        v_bad := v_bad || jsonb_build_array(jsonb_build_object('rule_key', k.rule_key, 'why', 'a pattern does not compile')); continue;
      end;
    end if;
    select t.output->>'text' into v_text from pipeline.reader_job_results t join pipeline.evidence_artifacts e on e.id = t.evidence_id
     where t.evidence_id = (case when pg_input_is_valid(p->>'evidence_id', 'uuid') then (p->>'evidence_id')::uuid end)
       and r.pages ? (p->>'evidence_id') and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 is not distinct from e.content_hash
     order by t.recorded_at desc limit 1;
    if v_text is null or not security.gdam_printed_v1(v_text, p->>'quote') then
      v_bad := v_bad || jsonb_build_array(jsonb_build_object('rule_key', k.rule_key, 'why', 'its quote is not printed on one of the run''s stored pages')); continue;
    end if;
    v_rules := v_rules || jsonb_build_object(k.field, coalesce(v_rules->k.field, '{}'::jsonb) || jsonb_build_object(k.rule_key, p->'value'));
    v_ok := v_ok + 1;
  end loop;
  -- calendar proposals: logged for COORD and Layer 4 only
  for p in select value from jsonb_array_elements(case when jsonb_typeof(a->'calendar_proposals') = 'array' then a->'calendar_proposals' else '[]'::jsonb end) loop
    insert into pipeline.admin_control_events(area, action, target, detail)
    values ('unifinder', 'calendar_proposal', 'provider:' || r.provider_id, jsonb_build_object('run', r.id, 'proposal', p, 'note', 'a proposal only; a person decides'));
    v_cal := v_cal + 1;
  end loop;
  -- CF-247 s2176 (release 168 item 2): an entry run may propose academic entry table mappings. Each proposal names an entry source page of the run
  -- (its stored copy is one of the run's pages), a mapping that passes security.aer_table_mapping_save_v1's own shape check (run and rolled back here),
  -- and a quote printed on that page. An accepted proposal is kept as a draft only (pipeline.aer_mapping_drafts); COORD-S1 or a PIM Admin promotes it
  -- with security.aer_mapping_draft_decide_v1. Nothing here writes pipeline.aer_table_mappings, so no container read uses a draft.
  if r.field = 'entry' then
    for p in select value from jsonb_array_elements(case when jsonb_typeof(a->'aer_mapping_proposals') = 'array' then a->'aer_mapping_proposals' else '[]'::jsonb end) loop
      v_src := null; v_ev := null; v_text := null;
      select s.id, s.evidence_id into v_src, v_ev from pipeline.entry_matrix_sources s
       where s.provider_id = r.provider_id and s.status <> 'inactive' and r.pages ? (p->>'evidence_id')
         and s.evidence_id = (case when pg_input_is_valid(p->>'evidence_id', 'uuid') then (p->>'evidence_id')::uuid end)
       order by s.rank nulls last, s.id limit 1;
      if v_src is null then v_bad := v_bad || jsonb_build_array(jsonb_build_object('aer_mapping', p->>'evidence_id', 'why', 'not an entry source page of the run')); continue; end if;
      if jsonb_typeof(p->'mapping') is distinct from 'object' then
        v_bad := v_bad || jsonb_build_array(jsonb_build_object('aer_mapping', p->>'evidence_id', 'why', 'mapping is not an object')); continue; end if;
      select t.output->>'text' into v_text from pipeline.reader_job_results t join pipeline.evidence_artifacts e on e.id = t.evidence_id
       where t.evidence_id = v_ev and t.route = 'page_text_v1' and t.status = 'ok' and t.evidence_sha256 is not distinct from e.content_hash
       order by t.recorded_at desc limit 1;
      if v_text is null or coalesce(btrim(p->>'quote'), '') = '' or not security.gdam_printed_v1(v_text, p->>'quote') then
        v_bad := v_bad || jsonb_build_array(jsonb_build_object('aer_mapping', p->>'evidence_id', 'why', 'its quote is not printed on that stored page')); continue; end if;
      begin
        perform security.aer_table_mapping_save_v1(r.provider_id, v_src, null, p->'mapping', 'CF-247 s2176 shape check (rolled back)', 'unifinder-check');
        raise exception 'S2176_SHAPE_OK';
      exception when others then
        if sqlerrm <> 'S2176_SHAPE_OK' then
          v_bad := v_bad || jsonb_build_array(jsonb_build_object('aer_mapping', p->>'evidence_id', 'why', left(sqlerrm, 200))); continue; end if;
      end;
      insert into pipeline.aer_mapping_drafts (provider_id, source_id, evidence_id, mapping, quote, unifinder_run_id)
      values (r.provider_id, v_src, v_ev, p->'mapping', p->>'quote', r.id);
      v_maps := v_maps + 1;
    end loop;
  end if;
  if v_patch is null and v_ok = 0 and v_maps > 0 then
    update pipeline.unifinder_runs set state = 'draft_saved', cost_usd = v_cost, finished_at = now(),
           result = jsonb_build_object('rules_accepted', 0, 'block_changed', false, 'aer_mapping_drafts', v_maps, 'refused_parts', v_bad, 'calendar_proposals', v_cal) where id = r.id;
    insert into pipeline.admin_control_events(area, action, target, detail)
    values ('unifinder', 'aer_mapping_drafts_saved', 'provider:' || r.provider_id, jsonb_build_object('run', r.id, 'provider_id', r.provider_id, 'field', r.field,
            'aer_mapping_drafts', v_maps, 'cost_usd', v_cost, 'note', 'drafts only: COORD-S1 or a PIM Admin promotes each with security.aer_mapping_draft_decide_v1'));
    return jsonb_build_object('ok', true, 'state', 'draft_saved', 'aer_mapping_drafts', v_maps);
  end if;
  if v_patch is null and v_ok = 0 then
    update pipeline.unifinder_runs set state = 'no_proposal', cost_usd = v_cost, finished_at = now(),
           result = jsonb_build_object('refused_parts', v_bad, 'calendar_proposals', v_cal) where id = r.id;
    insert into pipeline.admin_control_events(area, action, target, detail)
    values ('unifinder', 'run_no_proposal', 'unifinder_runs:' || r.id, jsonb_build_object('provider_id', r.provider_id, 'field', r.field, 'refused_parts', v_bad, 'cost_usd', v_cost));
    return jsonb_build_object('ok', true, 'state', 'no_proposal');
  end if;
  -- the draft: the latest version, with the field's block replaced and the accepted rules inside its own rules block
  select x.mapping into v_base from pipeline.uni_adapter_mapping_versions x where x.provider_id = r.provider_id and x.state <> 'retired' order by x.version desc limit 1;
  v_new := coalesce(v_base, '{}'::jsonb);
  if v_patch is not null then v_new := v_new || jsonb_build_object(r.field, v_patch); end if;
  for k in select key field, value v from jsonb_each(v_rules) loop
    v_new := jsonb_set(v_new, '{rules}', coalesce(v_new->'rules', '{}'::jsonb), true);
    v_new := jsonb_set(v_new, array['rules', k.field], coalesce(v_new->'rules'->k.field, '{}'::jsonb) || k.v, true);
  end loop;
  begin
    v_save := security.uni_adapter_mapping_save_v1(r.provider_id, v_new, 'draft',
      jsonb_build_object('unifinder', jsonb_build_object('run', r.id, 'job', r.job_id, 'field', r.field, 'prompt_version', p_output->>'prompt_version',
                         'prompt_sha256', p_output->>'prompt_sha256', 'rules_accepted', v_ok, 'refused_parts', v_bad, 'sample', r.sample)),
      'CF-247 PR I UniFinder draft for ' || r.field || ' (run ' || r.id || ')', 'unifinder:' || r.id);
  exception when others then
    update pipeline.unifinder_runs set state = 'save_refused', cost_usd = v_cost, finished_at = now(), result = jsonb_build_object('error', left(sqlerrm, 300), 'refused_parts', v_bad) where id = r.id;
    insert into pipeline.admin_control_events(area, action, target, detail)
    values ('unifinder', 'run_save_refused', 'unifinder_runs:' || r.id, jsonb_build_object('provider_id', r.provider_id, 'field', r.field, 'error', left(sqlerrm, 300), 'cost_usd', v_cost));
    return jsonb_build_object('ok', true, 'state', 'save_refused');
  end;
  update pipeline.unifinder_runs set state = 'draft_saved', draft_version = (v_save->>'version')::int, cost_usd = v_cost, finished_at = now(),
         result = jsonb_build_object('rules_accepted', v_ok, 'block_changed', v_patch is not null, 'aer_mapping_drafts', v_maps, 'refused_parts', v_bad, 'calendar_proposals', v_cal, 'check', v_save->'check') where id = r.id;
  insert into pipeline.admin_control_events(area, action, target, detail)
  values ('unifinder', 'draft_saved', 'provider:' || r.provider_id, jsonb_build_object('run', r.id, 'provider_id', r.provider_id, 'field', r.field,
          'draft_version', (v_save->>'version')::int, 'rules_accepted', v_ok, 'block_changed', v_patch is not null, 'cost_usd', v_cost,
          'note', 'a draft only: the requalify workflow qualifies it and autoswitch decides switch-on', 'reverse', 'retire the draft version'));
  return jsonb_build_object('ok', true, 'state', 'draft_saved', 'version', (v_save->>'version')::int);
end $function$
;

create or replace function security.unifinder_run_v1()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_lane jsonb := security.unifinder_lane_v1();
  v_spent numeric; v_cap numeric := security.pipeline_num_v1('unifinder.daily_cap_usd', 2);
  v_per int := security.pipeline_num_v1('unifinder.calls_per_university', 1)::int;
  v_size int := security.pipeline_num_v1('unifinder.sample_pages', 12)::int;
  c record; v_cands uuid[]; v_failed uuid[]; v_pick jsonb; v_anchor uuid; v_base int; v_anchors uuid[] := '{}'; v_n int := 0; v_done jsonb := '{}'::jsonb;
  v_sub jsonb;
begin
  if not pg_try_advisory_xact_lock(hashtext('unifinder_run_v1')) then return jsonb_build_object('busy', true); end if;
  if v_lane ? 'refused' then return jsonb_build_object('refused', v_lane->>'refused'); end if;
  if position('unifinder_v1' in coalesce(pg_get_constraintdef((select oid from pg_constraint where conrelid = 'pipeline.reader_jobs'::regclass and conname = 'reader_jobs_route_check')), '')) = 0 then
    return jsonb_build_object('refused', 'ROUTE_NOT_ENABLED');
  end if;
  select coalesce(sum(u.cost_usd), 0) into v_spent from pipeline.unifinder_runs u
   where u.created_at >= date_trunc('day', now() at time zone 'Australia/Melbourne') at time zone 'Australia/Melbourne';  -- fixed: the day is the Melbourne day
  if v_spent >= v_cap then return jsonb_build_object('refused', 'UNIFINDER_DAILY_CAP', 'spent', v_spent, 'cap', v_cap); end if;
  for c in select * from security.unifinder_candidates_v1(security.pipeline_num_v1('unifinder.universities_per_run', 3)::int * 5) loop
    exit when v_n >= security.pipeline_num_v1('unifinder.universities_per_run', 3)::int * v_per;
    continue when coalesce((v_done->>c.provider_id::text)::int, 0) >= v_per;
    -- the university's own stored copies with a page_text reading on the same bytes
    -- s2176: an entry run reads the university's entry source pages (registered and aer.sources, not superseded), not its course pages
    if c.field = 'entry' then
      perform security.aer_rule_sources_sync_v1(c.provider_id);
      select array_agg(distinct s.evidence_id) into v_cands from pipeline.entry_matrix_sources s join pipeline.evidence_artifacts e on e.id = s.evidence_id
       where s.provider_id = c.provider_id and s.status <> 'inactive' and e.storage_path is not null
         and security.provider_page_host_v1(c.provider_id, s.url) = 'own'
         and exists (select from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'page_text_v1' and x.status = 'ok'
                      and x.evidence_sha256 is not distinct from e.content_hash and nullif(x.output->>'text', '') is not null);
    else
    select array_agg(e.id) into v_cands from pipeline.evidence_artifacts e
     where e.storage_path is not null and pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) = c.provider_id
       and security.provider_page_host_v1(c.provider_id, e.source_url) = 'own'
       and exists (select from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'page_text_v1' and x.status = 'ok'
                    and x.evidence_sha256 is not distinct from e.content_hash and nullif(x.output->>'text', '') is not null);
    end if;
    continue when coalesce(cardinality(v_cands), 0) = 0;
    -- pages that failed before for this field on the same base version, on unchanged bytes
    select max(x.version) into v_base from pipeline.uni_adapter_mapping_versions x where x.provider_id = c.provider_id and x.state <> 'retired';
    select array_agg(distinct (pid)::uuid) into v_failed from pipeline.unifinder_runs u cross join lateral jsonb_array_elements_text(u.pages) pid
     where u.provider_id = c.provider_id and u.field = c.field and u.base_version is not distinct from v_base and u.state in ('no_proposal', 'save_refused', 'failed')
       and exists (select from pipeline.evidence_artifacts e where e.id = pid::uuid and e.captured_at <= u.created_at);
    if c.field = 'entry' then  -- s2176: the entry pages themselves (no study-level strata), in a fixed order, less those that failed before
      v_pick := jsonb_build_object('pages', coalesce((select jsonb_agg(q.x order by q.x) from (select x from unnest(v_cands) x
                                    where x <> all (coalesce(v_failed, '{}'::uuid[])) order by x limit v_size) q), '[]'::jsonb), 'make_up', 'entry sources (s2176)');
    else
      v_pick := security.field_sample_pick_v1(c.provider_id, array[c.field], v_cands, v_failed, v_size);
    end if;
    continue when jsonb_array_length(v_pick->'pages') = 0;
    v_anchor := (select (x #>> '{}')::uuid from jsonb_array_elements(v_pick->'pages') x
                  where (x #>> '{}')::uuid <> all (v_anchors) order by x #>> '{}' limit 1);
    continue when v_anchor is null;
    insert into pipeline.unifinder_runs(provider_id, field, anchor_evidence_id, pages, sample, base_version)
    values (c.provider_id, c.field, v_anchor, v_pick->'pages', v_pick - 'pages', v_base);
    v_anchors := v_anchors || v_anchor;
    v_done := v_done || jsonb_build_object(c.provider_id::text, coalesce((v_done->>c.provider_id::text)::int, 0) + 1);
    v_n := v_n + 1;
  end loop;
  if v_n = 0 then return jsonb_build_object('submitted', 0, 'reason', 'no candidate with stored own-site page text'); end if;
  -- a reader version of its own per run, so an earlier read of the same anchor page is never reused for a new authoring call
  v_sub := public.svc_ondemand_submit_v1(null, 'unifinder_v1', v_anchors, null, null, null, 'CF-247 PR I UniFinder runner',
                                         'unifinder-v1-' || to_char(clock_timestamp() at time zone 'UTC', 'YYYYMMDDHH24MISS'), null);
  update pipeline.unifinder_runs set state = 'submitted', job_id = nullif(v_sub->'jobs'->>0, '')::uuid where anchor_evidence_id = any (v_anchors) and state = 'submitting';
  insert into pipeline.admin_control_events(area, action, target, detail)
  values ('unifinder', 'run_submitted', coalesce(v_sub->'jobs'->>0, 'none'), jsonb_build_object('runs', v_n, 'anchors', to_jsonb(v_anchors), 'submit', v_sub - 'mappings', 'spent_today', v_spent));
  return jsonb_build_object('submitted', v_n, 'job', v_sub->'jobs'->0);
end $function$
;

create or replace function security.unifinder_settings_v1(p_ids uuid[])
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select jsonb_build_object('unifinder_by_evidence', coalesce(jsonb_object_agg(r.anchor_evidence_id::text, jsonb_build_object(
           'provider', coalesce(p.display_name, btrim(split_part(p.canonical_name, ';', 1))), 'country', c.iso_alpha2, 'field', r.field,
           'current', jsonb_build_object('block', v.mapping->r.field, 'rules', v.mapping->'rules'->r.field, 'version', v.version),
           'rule_keys', (select coalesce(jsonb_agg(jsonb_build_object('field', k.field, 'rule_key', k.rule_key, 'value_kind', k.value_kind, 'help', k.help) order by k.field, k.rule_key), '[]'::jsonb)
                           from pipeline.reader_rule_keys k where k.field = r.field or k.field = 'all' or (r.field = 'entry' and k.field = 'aer')),
           -- s2176: an entry run's pages are entry sources; each with the mapping the container reads it by today (none: null)
           'entry_sources', case when r.field = 'entry' then (select coalesce(jsonb_agg(jsonb_build_object('source_id', s.id, 'evidence_id', s.evidence_id, 'url', s.url,
                              'mapping', m.mapping, 'mapping_version', m.version, 'mapping_state', m.state) order by s.rank nulls last, s.id), '[]'::jsonb)
                       from pipeline.entry_matrix_sources s
                       left join lateral (select m0.mapping, m0.version, m0.state from pipeline.aer_table_mappings m0
                                           where m0.provider_id = s.provider_id and m0.state <> 'retired' and (m0.source_id = s.id or (m0.source_id is null and s.url like m0.url_like))
                                           order by (m0.source_id = s.id) desc nulls last, m0.version desc limit 1) m on true
                      where s.provider_id = r.provider_id and s.status <> 'inactive' and r.pages ? s.evidence_id::text) end,
           'parts', (select coalesce(jsonb_agg(jsonb_build_object('evidence_id', e.id, 'url', e.source_url, 'title', t.output->>'title',
                              'text', left(t.output->>'text', security.pipeline_num_v1('unifinder.page_chars', 12000)::int)) order by e.id), '[]'::jsonb)
                       from jsonb_array_elements_text(r.pages) pid join pipeline.evidence_artifacts e on e.id = pid::uuid
                       join lateral (select x.output from pipeline.reader_job_results x where x.evidence_id = e.id and x.route = 'page_text_v1' and x.status = 'ok'
                                      and x.evidence_sha256 is not distinct from e.content_hash and nullif(x.output->>'text', '') is not null
                                     order by x.recorded_at desc limit 1) t on true))), '{}'::jsonb))
    from pipeline.unifinder_runs r
    join catalogue.providers p on p.id = r.provider_id left join ref.countries c on c.id = p.country_id
    left join lateral (select x.version, x.mapping from pipeline.uni_adapter_mapping_versions x where x.provider_id = r.provider_id and x.state <> 'retired'
                        order by x.version desc limit 1) v on true
   where r.anchor_evidence_id = any (p_ids) and r.state in ('submitting', 'submitted')
$function$
;

create or replace function security.aer_mapping_draft_decide_v1(p_draft uuid, p_decision text, p_reason text)
returns jsonb language plpgsql security definer set search_path to '' as $function$
-- CF-247 s2176 (release 168 item 2): COORD-S1 (a direct database session with no API claims) or a signed-in PIM Admin decides a UniFinder entry
-- mapping draft. promote: saved into pipeline.aer_table_mappings through security.aer_table_mapping_save_v1 (its shape check again; state trial), and
-- read by the next Admit now aer read, whose rows still go through Layer 4 and the native adapter. refuse: kept with the reason. The service role
-- (and so UniFinder) cannot decide: no self-approval.
declare d pipeline.aer_mapping_drafts; v_by text; v_save jsonb;
begin
  if nullif(current_setting('request.jwt.claims', true), '') is not null or nullif(current_setting('request.jwt.claim.role', true), '') is not null then
    if auth.uid() is null or coalesce(security.current_role_rank(), 0) < 5 then raise exception 'COORD-S1 or a PIM Admin required' using errcode = '42501'; end if;
    v_by := 'admin:' || auth.uid()::text;
  else
    v_by := 'coord-session:' || current_user;
  end if;
  if p_decision not in ('promote', 'refuse') then raise exception 'INVALID_INPUT: decision is promote or refuse' using errcode = '22023'; end if;
  if length(btrim(coalesce(p_reason, ''))) < 4 then raise exception 'INVALID_INPUT: give a reason (kept)' using errcode = '22023'; end if;
  select * into d from pipeline.aer_mapping_drafts where id = p_draft for update;
  if d.id is null then raise exception 'INVALID_INPUT: unknown draft' using errcode = '22023'; end if;
  if d.state <> 'draft' then raise exception 'INVALID_INPUT: the draft is already %', d.state using errcode = '22023'; end if;
  if p_decision = 'promote' then
    v_save := security.aer_table_mapping_save_v1(d.provider_id, d.source_id, null, d.mapping,
                'UniFinder draft ' || d.id || ' (run ' || coalesce(d.unifinder_run_id::text, '-') || ') promoted: ' || btrim(p_reason), v_by);
    update pipeline.aer_mapping_drafts set state = 'promoted', decided_by = v_by, decided_at = now(), decision_reason = btrim(p_reason),
           mapping_id = (v_save->>'id')::uuid where id = d.id;
  else
    update pipeline.aer_mapping_drafts set state = 'refused', decided_by = v_by, decided_at = now(), decision_reason = btrim(p_reason) where id = d.id;
  end if;
  insert into pipeline.admin_control_events(area, action, target, detail)
  values ('unifinder', 'aer_mapping_draft_' || p_decision, 'aer_mapping_drafts:' || d.id,
          jsonb_build_object('draft', d.id, 'provider_id', d.provider_id, 'source_id', d.source_id, 'run', d.unifinder_run_id, 'by', v_by, 'reason', btrim(p_reason),
                             'mapping', v_save, 'reverse', case when p_decision = 'promote' then 'retire the mapping version' else 'none' end));
  return jsonb_build_object('ok', true, 'draft', d.id, 'state', case when p_decision = 'promote' then 'promoted' else 'refused' end, 'mapping', v_save);
end $function$;

comment on function security.aer_mapping_draft_decide_v1(uuid, text, text) is 'CF-247 s2176 (Untether-Core, release 168 item 2): COORD-S1 or a PIM Admin promotes a UniFinder entry mapping draft into pipeline.aer_table_mappings (trial) or refuses it; the service role cannot (no self-approval)';
revoke all on function security.aer_mapping_draft_decide_v1(uuid, text, text) from public, anon, authenticated, service_role;

do $rb$
begin
  if to_regclass('pipeline.aer_mapping_drafts') is null then raise exception 's2176 read-back: pipeline.aer_mapping_drafts is missing'; end if;
  if position('aer_mapping_proposals' in pg_get_functiondef('security.unifinder_record_v1(uuid,text,jsonb,text)'::regprocedure)) = 0 then
    raise exception 's2176 read-back: security.unifinder_record_v1 is not the s2176 definition'; end if;
  if position('entry sources (s2176)' in pg_get_functiondef('security.unifinder_run_v1()'::regprocedure)) = 0 then
    raise exception 's2176 read-back: security.unifinder_run_v1 is not the s2176 definition'; end if;
  if position('''entry_sources''' in pg_get_functiondef('security.unifinder_settings_v1(uuid[])'::regprocedure)) = 0 then
    raise exception 's2176 read-back: security.unifinder_settings_v1 is not the s2176 definition'; end if;
  if has_function_privilege('service_role', 'security.aer_mapping_draft_decide_v1(uuid,text,text)', 'execute') then
    raise exception 's2176 read-back: the service role can decide a draft'; end if;
end $rb$;
