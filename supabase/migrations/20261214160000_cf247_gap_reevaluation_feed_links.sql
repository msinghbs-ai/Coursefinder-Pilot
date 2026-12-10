-- CF-247 PR G "Gap re-evaluation and feed-proven links" (E-3). APPROVED BY NAME: Platform Admin, 10 Dec 2026 15:28 AEDT (RULE 0), relayed in
-- COORD-20261210-1530-APPROVED-E1E3. Generic engine work: no university, course, address, pattern or year is written here (RULE 0.5, 0.7).
-- Design: admin docs/platform/globaled-pim/v7.2/GAP-REEVALUATION-AND-FEED-LINKS.md.
--
-- (a) Gap re-evaluation. A brain item that gave up (pipeline.brain_gap_progress state 'exception') stayed given up when its cause changed, and a gap
--     whose playbook solved it stayed open. Now, inside the existing hourly brain tick (no new job, G1):
--     - security.gap_cause_changed_at_v1(provider, module) is the latest change to what a gap depends on: the university's mapping versions and active
--       modules, its calendar decisions and intake calendar sources, the reader rules that apply to its module (its own, its country's and global), and
--       the confirmed reader build;
--     - security.gap_reevaluate_v1 requeues a given-up item whose cause changed after it gave up (or after its last requeue), with a receipt
--       (recovery_actions rule gap_reevaluate), at most brain.reevaluate_batch a run; and closes an open gap whose playbook has solved it, with a receipt;
--     - the playbook steps count attempts, the wait timer and earlier advances from the latest requeue (guarded edits of security.brain_tick_v1 and
--       security.brain_governed_classes_v1); each attempt keeps its running number (the unique attempt index is unchanged).
--     A gap is never closed only because its cause went quiet: the playbook decides, as before.
-- (b) Feed-proven links (Mandate M2). security.official_link_admit_v1 looked only at stored pages captured for the course itself. Now, after its own
--     pass, security.feed_link_admit_v1 also admits a course's official link from any own-site stored copy (captured for the university, for example its
--     own course data feed) whose page_text_v1 reading on the same bytes prints exactly one CRICOS code, held by exactly one active course of the
--     university that has no active official link. The link address is the copy's own address when the copy is a page (it has a title or headings);
--     for a data copy (no title, no headings) it is made by the university's reader rule all.feed_page_template ([pattern, replacement], registered
--     here with no value), and must stay on the university's own host. With no rule, a data copy attaches nothing (a gap, never a data address).
--     Domestic addresses are refused as before; every link is logged (pilot_write_v1) and reversible.
-- Guards: each live body is md5-checked first (read 10 Dec 2026 16:00 AEDT); each edit point is found exactly once. G1: no new job (the brain tick and
-- the official-link-admit target run them). G2: brain.reevaluate_batch, batch.feed_link_scan. New table pipeline.feed_link_scan_state (one row) and
-- index reader_job_results_route_recorded_idx, so each run checks only new readings. G3: no consumer object. No spend. Nothing dropped.
-- live md5 before: security.brain_tick_v1 feb43c7f6329de4e187e4fb74e4f73c3; security.brain_governed_classes_v1 f728514620f9648caf36042fb9c6bf71;
--   security.official_link_admit_v1 ccc28ca3c2b1c3dad14ff961db4a1121.
-- Replaces: security.brain_tick_v1, security.brain_governed_classes_v1, security.official_link_admit_v1 (in place: re-evaluation, attempts from the
--   latest requeue, the feed-proven link pass)
-- Retires: nothing
set local lock_timeout = '5s';  -- fixed: lock wait for the function replaces

-- G2
insert into pipeline.platform_toolset_settings(toolset_key, key, label, help, kind, value, min_value, max_value, unit, section, used_by, sort, reason)
values
 ('pipeline', 'brain.reevaluate_batch', 'Brain: given-up items re-evaluated per run',
  'Each hourly brain run looks at up to this many given-up items, and requeues those whose cause (mapping, calendar, reader rules, confirmed build) changed after they gave up; it also closes up to this many open gaps whose playbook solved them.',
  'number', to_jsonb(50), 1, 1000, 'items', 'Brain', 'security.gap_reevaluate_v1', 3710, 'CF-247 PR G (Platform Admin approval 10 Dec 2026 15:28)'),
 ('pipeline', 'batch.feed_link_scan', 'Official links: page readings checked per run for university-wide copies',
  'Each official-link run checks this many new page_text readings (oldest first, from where the last run stopped) for a stored copy captured for the university that proves exactly one course by its CRICOS code.',
  'number', to_jsonb(500), 10, 5000, 'readings', 'Links', 'security.feed_link_admit_v1', 3711, 'CF-247 PR G (Platform Admin approval 10 Dec 2026 15:28)')
on conflict (toolset_key, key) do nothing;

-- the re-evaluation receipts use the existing recovery action ledger
insert into pipeline.recovery_rules(rule_key, symptom, detect, action_kind, action, max_attempts, is_on, reason)
values ('gap_reevaluate', 'gap_cause_changed', jsonb_build_object('kind', 'exception', 'source', 'brain_gap_progress'), 're_step',
        jsonb_build_object('handler', 'security.gap_reevaluate_v1', 'called_by', 'security.brain_tick_v1'), 1, true,
        'CF-247 PR G (a): solved gaps closed and given-up brain items requeued when their cause changed (Platform Admin approval 10 Dec 2026 15:28)')
on conflict (rule_key) do nothing;

insert into pipeline.reader_rule_keys(field, rule_key, label, help, value_kind, min_items, unit, used_by, shown, sort, change_ref)
values ('all', 'feed_page_template', 'Links: course page made from a data copy''s address',
  'Two items, [pattern, replacement]: a course''s official page address made from the address of the university''s own data copy that proves the course (query string removed first). The result must stay on the university''s own host.',
  'text_list', 0, 'items', 'security.feed_link_admit_v1', true, 620, 'CF-247 PR G')
on conflict do nothing;

-- (a) the latest change to what a gap depends on
create or replace function security.gap_cause_changed_at_v1(p_provider uuid, p_module text)
returns timestamptz language sql stable security definer set search_path = '' as $fn$
  select greatest(
    (select max(v.created_at) from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider),
    (select max(v.qualified_at) from pipeline.uni_adapter_mapping_versions v where v.provider_id = p_provider),
    (select max(s.updated_at) from pipeline.mapping_module_state s where s.provider_id = p_provider),
    (select max(greatest(d.decided_at, d.approved_at, d.withdrawn_at)) from pipeline.calendar_qualify_decisions d where d.provider_id = p_provider),
    (select max(greatest(f.decided_at, f.updated_at)) from pipeline.provider_fact_sources f where f.provider_id = p_provider and f.kind = 'intake_calendar'),
    (select max(greatest(r.created_at, r.retired_at)) from pipeline.reader_rules r
      where (r.scope = 'global' or (r.scope = 'provider' and r.provider_id = p_provider))
        and (r.field = p_module or r.field = 'all' or (p_module = 'entry' and r.field = 'aer'))),
    (select max(greatest(r.created_at, r.retired_at)) from pipeline.reader_rules_country r
      join ref.countries c on c.iso_alpha2 = r.country_code join catalogue.providers p on p.country_id = c.id and p.id = p_provider
      where r.field = p_module or r.field = 'all' or (p_module = 'entry' and r.field = 'aer')),
    (select max(b.confirmed_at) from pipeline.reader_build_confirmations b where b.superseded_at is null))
$fn$;
comment on function security.gap_cause_changed_at_v1(uuid, text) is
  'CF-247 PR G (a): the latest change to what a gap of this university and module depends on: mapping versions and active modules, calendar decisions and intake calendar sources, the reader rules for the module (own, country, global), and the confirmed reader build.';
revoke all on function security.gap_cause_changed_at_v1(uuid, text) from public;

-- (a) when a brain item was last requeued by re-evaluation (or never)
create or replace function security.brain_requeued_at_v1(p_gap bigint)
returns timestamptz language sql stable security definer set search_path = '' as $fn$
  select coalesce((select max(e.at) from pipeline.recovery_actions e
                    where e.rule_key = 'gap_reevaluate' and e.scope_key = p_gap::text and e.result->>'outcome' = 'requeued'), '-infinity'::timestamptz)
$fn$;
comment on function security.brain_requeued_at_v1(bigint) is
  'CF-247 PR G (a): the time a brain item was last requeued by gap re-evaluation, or -infinity; attempts, waits and advances count from it.';
revoke all on function security.brain_requeued_at_v1(bigint) from public;

-- (a) attempts of one step made before the latest requeue (they keep their running numbers; only later ones count against max_attempts)
create or replace function security.brain_attempts_before_requeue_v1(p_gap bigint, p_position integer)
returns integer language sql stable security definer set search_path = '' as $fn$
  select count(*)::int from pipeline.recovery_actions e
   where e.rule_key = 'brain_stall_observe' and e.scope_key = p_gap::text and e.result->>'position' = p_position::text
     and e.at <= security.brain_requeued_at_v1(p_gap)
$fn$;
comment on function security.brain_attempts_before_requeue_v1(bigint, integer) is
  'CF-247 PR G (a): the attempts of a brain step made before the item''s latest requeue (not counted against the step''s max_attempts).';
revoke all on function security.brain_attempts_before_requeue_v1(bigint, integer) from public;

-- (a) the re-evaluation run
create or replace function security.gap_reevaluate_v1(p_limit integer)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  v_limit integer := greatest(coalesce(p_limit, 0), 0);
  g record;
  v_closed integer := 0;
  v_requeued integer := 0;
  v_checked integer := 0;
  v_changed timestamptz;
begin
  if v_limit = 0 then return jsonb_build_object('closed', 0, 'requeued', 0, 'checked', 0); end if;
  -- an open gap whose playbook solved it is closed, with a receipt
  for g in select r.id, r.gap_kind, r.module, p.class_key from pipeline.gap_register r join pipeline.brain_gap_progress p on p.gap_id = r.id
            where r.state = 'open' and p.state = 'solved' order by p.finished_at nulls first, r.id limit v_limit for update of r skip locked loop
    update pipeline.gap_register set state = 'closed', last_seen = now() where id = g.id and state = 'open';
    insert into pipeline.recovery_actions(rule_key, scope_key, action, result)
    values ('gap_reevaluate', g.id::text, 'close', jsonb_build_object('gap_id', g.id, 'outcome', 'closed_solved', 'class_key', g.class_key,
            'gap_kind', g.gap_kind, 'module', g.module, 'reverse', 'set the gap state back to open'));
    v_closed := v_closed + 1;
  end loop;
  -- a given-up item whose cause changed after it gave up (or after its last requeue) is requeued, with a receipt
  for g in select r.id, r.provider_id, r.module, p.class_key, p.finished_at from pipeline.gap_register r join pipeline.brain_gap_progress p on p.gap_id = r.id
            where r.state = 'open' and p.state = 'exception'
            order by (select max(e.at) from pipeline.recovery_actions e where e.rule_key = 'gap_reevaluate' and e.scope_key = r.id::text) nulls first, p.finished_at, r.id
            limit v_limit for update of p skip locked loop
    v_checked := v_checked + 1;
    v_changed := security.gap_cause_changed_at_v1(g.provider_id, g.module);
    if v_changed is not null and v_changed > greatest(coalesce(g.finished_at, '-infinity'::timestamptz), security.brain_requeued_at_v1(g.id)) then
      update pipeline.brain_gap_progress set state = 'queued', next_at = now(), finished_at = null where gap_id = g.id and state = 'exception';
      insert into pipeline.recovery_actions(rule_key, scope_key, action, result)
      values ('gap_reevaluate', g.id::text, 'requeue', jsonb_build_object('gap_id', g.id, 'outcome', 'requeued', 'class_key', g.class_key, 'module', g.module,
              'gave_up_at', g.finished_at, 'cause_changed_at', v_changed, 'reverse', 'set the progress state back to exception'));
      v_requeued := v_requeued + 1;
    else
      insert into pipeline.recovery_actions(rule_key, scope_key, action, result)
      values ('gap_reevaluate', g.id::text, 'check', jsonb_build_object('gap_id', g.id, 'outcome', 'unchanged', 'gave_up_at', g.finished_at, 'cause_changed_at', v_changed));
    end if;
  end loop;
  return jsonb_build_object('closed', v_closed, 'requeued', v_requeued, 'checked', v_checked);
end $fn$;
comment on function security.gap_reevaluate_v1(integer) is
  'CF-247 PR G (a): closes open gaps whose playbook solved them and requeues given-up brain items whose cause changed after they gave up, each with a recovery_actions receipt (rule gap_reevaluate); run by the hourly brain tick.';
revoke all on function security.gap_reevaluate_v1(integer) from public;

-- (b) where the feed-proven link pass stopped (the page_text readings it has checked), and the index it reads by
create table if not exists pipeline.feed_link_scan_state (
  id integer primary key default 1 check (id = 1),
  last_recorded_at timestamptz not null default '-infinity',
  last_run_at timestamptz,
  last_result jsonb
);
comment on table pipeline.feed_link_scan_state is 'CF-247 PR G (b): one row: the recorded_at of the last page_text_v1 reading security.feed_link_admit_v1 checked, so each run checks only new readings (batch.feed_link_scan).';
insert into pipeline.feed_link_scan_state(id) values (1) on conflict do nothing;
create index if not exists reader_job_results_route_recorded_idx on pipeline.reader_job_results (route, recorded_at);

-- (b) official links proven by a stored copy captured for the university (for example its course data feed)
create or replace function security.feed_link_admit_v1(p_limit integer default null)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
declare
  v_scan integer := greatest(10, coalesce(p_limit, security.pipeline_num_v1('batch.feed_link_scan', 500)::integer));
  v_mark timestamptz; v_next timestamptz; v_scanned integer;
  c record; v_link uuid; v_src uuid; v_ev bigint; v_url text; v_rule jsonb;
  v_out jsonb := '[]'::jsonb; v_n integer := 0; v_gap integer := 0;
begin
  select s.last_recorded_at into v_mark from pipeline.feed_link_scan_state s where s.id = 1 for update;
  -- the next readings to check, oldest first, from where the last run stopped
  select max(z.recorded_at), count(*) into v_next, v_scanned from (
    select r.recorded_at from pipeline.reader_job_results r
     where r.route = 'page_text_v1' and r.recorded_at > coalesce(v_mark, '-infinity'::timestamptz) order by r.recorded_at limit v_scan) z;
  for c in
    with copies as materialized (
      select e.id evidence_id, e.source_url, e.content_hash, e.captured_at, e.storage_path,
             pipeline.evidence_provider_v1(e.entity_id, e.metadata, e.id) provider_id, r.output o,
             array(select distinct upper(x->>'code') from jsonb_array_elements(case when jsonb_typeof(r.output->'codes') = 'array' then r.output->'codes' else '[]'::jsonb end) x
                    where coalesce(x->>'kind', 'cricos') = 'cricos' and nullif(btrim(x->>'code'), '') is not null) codes
        from pipeline.reader_job_results r
        join pipeline.evidence_artifacts e on e.id = r.evidence_id and e.content_hash is not distinct from r.evidence_sha256 and e.storage_path is not null
       where r.route = 'page_text_v1' and r.recorded_at > coalesce(v_mark, '-infinity'::timestamptz) and r.recorded_at <= v_next
         and r.status = 'ok' and jsonb_typeof(r.output->'codes') = 'array' and jsonb_array_length(r.output->'codes') >= 1
         and not exists (select 1 from catalogue.courses co where co.id = e.entity_id)),  -- copies captured for a course are official_link_admit_v1's
    one as (
      select cp.*, (select min(cr.course_id::text)::uuid from catalogue.course_registrations cr join catalogue.courses c2 on c2.id = cr.course_id
                     where c2.provider_id = cp.provider_id and c2.lifecycle_status = 'active' and lower(cr.scheme) = 'cricos'
                       and upper(btrim(cr.registration_code)) = cp.codes[1]
                    having count(distinct cr.course_id) = 1) course_id
        from copies cp
       where cardinality(cp.codes) = 1 and cp.provider_id is not null
         and security.provider_page_host_v1(cp.provider_id, cp.source_url) = 'own'
         and not security.d74_domestic_course_url_v2(cp.provider_id, cp.source_url))
    select distinct on (one.course_id) one.* from one
     where one.course_id is not null
       and not exists (select 1 from catalogue.course_links l where l.course_id = one.course_id and l.link_type = 'official_course' and l.status = 'active')
     order by one.course_id, one.captured_at desc nulls last
  loop
    -- the link address: the copy's own address when it is a page; for a data copy, the university's rule (all.feed_page_template)
    if nullif(btrim(c.o->>'title'), '') is not null or jsonb_array_length(case when jsonb_typeof(c.o->'headings') = 'array' then c.o->'headings' else '[]'::jsonb end) > 0 then
      v_url := btrim(c.source_url);
    else
      v_rule := security.reader_rule_v1(c.provider_id, 'all', 'feed_page_template', null);
      v_url := null;
      if jsonb_typeof(v_rule) = 'array' and jsonb_array_length(v_rule) = 2 then
        begin
          v_url := regexp_replace(regexp_replace(btrim(c.source_url), '[?#].*$', ''), v_rule->>0, v_rule->>1);
          if v_url = regexp_replace(btrim(c.source_url), '[?#].*$', '') or security.provider_page_host_v1(c.provider_id, v_url) <> 'own'
             or security.d74_domestic_course_url_v2(c.provider_id, v_url) then v_url := null; end if;
        exception when invalid_regular_expression then v_url := null;
        end;
      end if;
      if v_url is null then v_gap := v_gap + 1; continue; end if;  -- a data copy with no rule attaches nothing (a gap, never a data address)
    end if;
    if exists (select 1 from catalogue.course_links l where l.course_id = c.course_id
                 and lower(regexp_replace(regexp_replace(btrim(l.url), '^https?://(www\.)?', '', 'i'), '[?#].*$', '')) = lower(regexp_replace(regexp_replace(v_url, '^https?://(www\.)?', '', 'i'), '[?#].*$', ''))) then
      continue;
    end if;
    select s.id into v_src from pipeline.sources s where s.provider_id = c.provider_id and s.source_type = 'provider_course_page_sweep' and s.status = 'active' order by s.created_at limit 1;
    begin
      insert into catalogue.course_links (course_id, link_type, url, audience, label, is_primary, status, source_id, evidence_id, confidence, last_verified_at, created_at, updated_at)
      values (c.course_id, 'official_course', v_url, 'international', 'Official provider course page', false, 'active', v_src, c.evidence_id, 1, now(), now(), now())
      returning id into v_link;
    exception when others then
      v_out := v_out || jsonb_build_array(jsonb_build_object('course_id', c.course_id, 'url', v_url, 'refused', left(sqlerrm, 200))); continue;
    end;
    insert into pipeline.admin_control_events(area, action, target, detail, actor)
    values ('course_links', 'official_course_link_insert', v_link::text,
            jsonb_build_object('contract', 'pilot_write_v1', 'by', 'S2-Build feed-link-admit', 'table', 'catalogue.course_links', 'field', 'official_course_url',
                               'write', 'insert', 'row_id', v_link, 'course_id', c.course_id, 'provider_id', c.provider_id, 'source_id', v_src,
                               'after', jsonb_build_object('id', v_link, 'url', v_url, 'status', 'active', 'link_type', 'official_course', 'audience', 'international'),
                               'before', null, 'basis', 'feed_cricos_code', 'cricos', c.codes[1],
                               'evidence', jsonb_build_object('id', c.evidence_id, 'url', c.source_url, 'sha256', c.content_hash, 'captured_at', c.captured_at, 'storage_path', c.storage_path),
                               'decision', 'CF-247 PR G (Mandate M2; Platform Admin approval 10 Dec 2026 15:28)', 'reversible', true,
                               'reverse', jsonb_build_object('link_id', v_link, 'status', 'inactive')), null)
    returning id into v_ev;
    v_n := v_n + 1;
    v_out := v_out || jsonb_build_array(jsonb_build_object('course_id', c.course_id, 'url', v_url, 'basis', 'feed_cricos_code', 'link_id', v_link, 'receipt', v_ev));
  end loop;
  if v_n > 0 then
    perform security.gdam_publish_v1((select array_agg(distinct (x->>'course_id')::uuid) from jsonb_array_elements(v_out) x where x ? 'link_id'), 'courses', 'links');
  end if;
  update pipeline.feed_link_scan_state set last_recorded_at = coalesce(v_next, last_recorded_at), last_run_at = now(),
         last_result = jsonb_build_object('scanned', v_scanned, 'admitted', v_n, 'data_copies_without_rule', v_gap) where id = 1;
  return jsonb_build_object('scanned', v_scanned, 'admitted', v_n, 'data_copies_without_rule', v_gap, 'links', v_out);
end $fn$;
comment on function security.feed_link_admit_v1(integer) is
  'CF-247 PR G (b, Mandate M2): admits a course''s official link from an own-site stored copy captured for the university whose page text prints exactly one CRICOS code held by exactly one active course; a data copy needs the university''s all.feed_page_template rule. Logged (pilot_write_v1) and reversible.';
revoke all on function security.feed_link_admit_v1(integer) from public;

-- guarded in-place edits
do $do$
declare
  v_def text; v_n int;
  edits jsonb := jsonb_build_array(
    jsonb_build_object('fn', 'security.brain_tick_v1()', 'md5', 'feb43c7f6329de4e187e4fb74e4f73c3', 'pairs', jsonb_build_array(
      jsonb_build_array('      when next_attempt>=work.max_attempts then ''exception'' else ''retry'' end;',
        '      when next_attempt-security.brain_attempts_before_requeue_v1(work.gap_id,work.position)>=work.max_attempts then ''exception'' else ''retry'' end;  -- CF-247 PR G: from the latest requeue'),
      jsonb_build_array('  checked_count := checked_count + security.brain_governed_work_v1(batch_size-checked_count);',
        '  perform security.gap_reevaluate_v1(security.pipeline_num_v1(''brain.reevaluate_batch'',50)::integer);  -- CF-247 PR G (a): solved gaps closed, changed causes requeued
  checked_count := checked_count + security.brain_governed_work_v1(batch_size-checked_count);'))),
    jsonb_build_object('fn', 'security.brain_governed_classes_v1(integer,text[])', 'md5', 'f728514620f9648caf36042fb9c6bf71', 'pairs', jsonb_build_array(
      jsonb_build_array('          and e.scope_key=a.gap_id::text and e.result->>''position''=step.position::text and e.result->>''outcome''=''advance'')',
        '          and e.scope_key=a.gap_id::text and e.result->>''position''=step.position::text and e.result->>''outcome''=''advance''
          and e.at>security.brain_requeued_at_v1(a.gap_id))  -- CF-247 PR G: a requeued item starts again from its first step'),
      jsonb_build_array('    select count(*)+1,min(e.at) into step_attempt,wait_since from pipeline.recovery_actions e',
        '    select count(*)+1,min(e.at) filter (where e.at>security.brain_requeued_at_v1(item.gap_id)) into step_attempt,wait_since from pipeline.recovery_actions e  -- CF-247 PR G'),
      jsonb_build_array('then coalesce(wait_since,now()) else item.opened_at end)',
        'then coalesce(wait_since,now()) else greatest(item.opened_at,security.brain_requeued_at_v1(item.gap_id)) end)'),
      jsonb_build_array('      else case when step_attempt<item.max_attempts then ''retry'' else ''exception'' end end;',
        '      else case when step_attempt-security.brain_attempts_before_requeue_v1(item.gap_id,item.position)<item.max_attempts then ''retry'' else ''exception'' end end;  -- CF-247 PR G'))),
    jsonb_build_object('fn', 'security.official_link_admit_v1(integer)', 'md5', 'ccc28ca3c2b1c3dad14ff961db4a1121', 'pairs', jsonb_build_array(
      jsonb_build_array('  return jsonb_build_object(''admitted'', v_n, ''layer4'', v_l4, ''links'', v_out);',
        '  -- CF-247 PR G (b, Mandate M2): then courses proven by a stored copy captured for the university (for example its course data feed)
  return jsonb_build_object(''admitted'', v_n, ''layer4'', v_l4, ''links'', v_out, ''feed'', security.feed_link_admit_v1(null));'))));
  ed jsonb; pr jsonb;
begin
  for ed in select * from jsonb_array_elements(edits) loop
    if (select md5(prosrc) from pg_proc where oid = (ed->>'fn')::regprocedure) <> ed->>'md5' then
      raise exception 'PR G: % is not the expected live body', ed->>'fn';
    end if;
    v_def := pg_get_functiondef((ed->>'fn')::regprocedure);
    for pr in select * from jsonb_array_elements(ed->'pairs') loop
      v_n := (length(v_def) - length(replace(v_def, pr->>0, ''))) / length(pr->>0);
      if v_n <> 1 then raise exception 'PR G: an edit of % is found % times, not once', ed->>'fn', v_n; end if;
      v_def := replace(v_def, pr->>0, pr->>1);
    end loop;
    execute v_def;
    if position('CF-247 PR G' in (select prosrc from pg_proc where oid = (ed->>'fn')::regprocedure)) = 0 then
      raise exception 'PR G: % did not take the edit', ed->>'fn';
    end if;
  end loop;
end
$do$;
