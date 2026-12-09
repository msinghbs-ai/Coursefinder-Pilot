// Guards: v7.2 PR-A A10 (PR-A approved by name by the Platform Admin 9 Dec 2026 17:45; COORD steer 18:37): closure as a gap controller on the existing completeness ledger (pipeline.course_completeness `missing`): one next action per (course, attribute) for the reporting year, chosen from the last recorded reason and recorded with an input fingerprint, never repeated until an input changes; fees join the absence record (not_published_for_year only from the university's own stored, read and checked year lists); Layer 4 not_offered only when the year lists and the course finder are both checked; online-only proposed through the governed correction, never set; numbers and priorities as settings; on the dispatcher.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261214012000_cf247_pra_a10_gap_controller.sql', 'utf8')
const fn = (name) => {
  const start = migration.indexOf(`create or replace function ${name}(`)
  expect(start, name).toBeGreaterThan(-1)
  return migration.slice(start, migration.indexOf('$function$;', start))
}

test('the work set is the completeness ledger: missing attributes, plus year-bound attributes not admitted for the reporting year', () => {
  const t = fn('security.gap_controller_tick_v1')
  expect(t).toContain('from pipeline.course_completeness cc')
  expect(t).toContain('cross join lateral unnest(cc.missing) a(attribute)')
  expect(t).toContain("join pipeline.closure_fields f on f.active and f.year_list and not (f.attribute = any (cc.missing))")
  expect(t).toContain('v_year integer := security.d74_reporting_year_v1();')
  expect(migration).toMatch(/\('fees','provider_tuition','Tuition fee \(international\)','fees','\{fee,fees,fee_ai_recheck\}',true,1\)/)
})

test('one action per gap from the last recorded reason, in a fixed order', () => {
  const d = fn('security.gap_decide_v1')
  const order = ["v_action := 'resolve'", "v_action := 'held'", "'Reader verdict on the stored page kept'", "v_class := 'not_published_for_year'",
    "v_action := 'refind_page'", 'select * into v_map from pipeline.gap_reason_actions', "v_action := 'capture_needed'", "v_action := 'rule_needed'",
    "v_action := 'queue_read'", "v_action := 'fee_list'"]
  let at = -1
  for (const o of order) { const i = d.indexOf(o); expect(i, o).toBeGreaterThan(at); at = i }
  // a re-read is asked for only when the stored copy has no read on the intended build and mapping
  expect(d).toContain("if v_action = 'queue_read' and v_current then v_action := 'closed'; end if;")
  expect(d).toContain("s.key = 'cycle.intended_reader_build'")
  for (const r of ['OFFICIAL_COURSE_BINDING_MISSING', 'RULE_B_APPROVED_CALENDAR_REQUIRED', 'TARGET_YEAR_UNPROVED', 'QUOTE_NOT_ON_PAGE', 'FEE_BASIS_CONFLICT'])
    expect(migration).toContain(`('${r}',`)
})

test('the fingerprint names every input, and an unchanged gap is only counted (never acted on again)', () => {
  const d = fn('security.gap_decide_v1')
  for (const i of ['v_link.id', 'v_ev.content_hash', 'v_read.reader_build', 'v_read.mv', 'v_ver', 'v_rules', 'v_d74.reason', "p_lists->>'fingerprint'"]) expect(d).toContain(i)
  expect(d).toContain("case when coalesce(v_open.ours, false) then '-' else coalesce(v_open.cls, '-') end")
  const t = fn('security.gap_controller_tick_v1')
  expect(t).toContain("if p.fingerprint is not distinct from d->>'fingerprint' then")
  expect(t).toContain('v_skipped := v_skipped + 1;')
  expect(t).toContain('insert into pipeline.gap_controller_runs(reporting_year, considered, skipped_unchanged, closed, resolved, actions, submissions, ms)')
})

test('actions: stored-copy reads per university, calendar decisions once per university, Layer 4 within a budget', () => {
  const t = fn('security.gap_controller_tick_v1')
  expect(t).toContain("public.svc_ondemand_submit_v1(s.provider_id::uuid, 'fields_v1', v_ids, null, null, v_year,")
  expect(t).toContain("'calendar_decision_needed'")
  expect(t).toContain("security.pipeline_num_v1('gap.layer4_per_run', 40)")
  expect(t).toContain("security.pipeline_num_v1('gap.reads_per_run', 200)")
  // a reader's verified verdict is never overwritten by the controller
  expect(t).toContain("where a.resolved_at is not null or a.reader_version = 'gap-controller-v1'")
})

test('year lists and course finder: stored, read in full and checked before anything is closed or raised', () => {
  const l = fn('security.field_closure_year_lists_v1')
  expect(l).toContain("reg.fee_year = p_year and reg.state = 'active' and not reg.capture_only")
  expect(l).toContain("(rd.txt is not null and not rd.truncated) usable")
  const p = fn('security.gap_provider_lists_v1')
  expect(p).toContain("when exists (select from lists l where not l.usable) then 'unread'")
  expect(p).toContain("security.pipeline_num_v1('gap.list_min_match_percent', 40) then 'thin'")
  expect(p).toContain("security.pipeline_num_v1('gap.finder_min_match_percent', 40) then 'thin'")
  expect(p).toContain('case when cardinality(c.cricos || c.own) = 0 then null else')
  const t = fn('security.gap_controller_tick_v1')
  expect(t).toContain("if (d->>'in_list')::boolean is false and (d->>'in_finder')::boolean is false and d->>'link_url' is not null and v_l4_left > 0 then")
  expect(t).toContain("perform security.flag_raise_v1('course', p.course_id::text, p.provider_id, 'official_url', 'not_offered',")
})

test('online only: a Layer 4 proposal naming the governed correction, nothing set directly', () => {
  const t = fn('security.gap_controller_tick_v1')
  expect(t).toContain("'international', 'online_only_own_page'")
  expect(t).toContain("'route', 'security.course_fact_correct_v1', 'kind', 'open_to_international', 'value', false")
  expect(migration).not.toMatch(/update\s+catalogue\.courses/i)
})

test('priority, read path, dispatcher, settings; no catalogue value; nothing dropped', () => {
  const t = fn('security.gap_controller_tick_v1')
  for (const k of ['gap.priority_title_words', 'gap.priority_entry_countries', 'gap.priority_tiers']) expect(t).toContain(`'${k}'`)
  for (const k of ['gap.pairs_per_run', 'gap.recheck_hours', 'gap.run_seconds', 'gap.reads_per_run', 'gap.list_min_match_percent', 'gap.own_code_min_chars',
    'gap.finder_max_age_days', 'gap.finder_min_match_percent', 'gap.finder_seen_slack_hours', 'gap.layer4_per_run', 'gap.priority_title_words',
    'gap.priority_entry_countries', 'gap.priority_tiers']) expect(migration).toContain(`('pipeline','${k}',`)
  expect(migration).toContain("'gap.priority_title_words','Gap controller: priority title words',\n  'Words that put a course first (student demand), matched as whole words in its title. Set by COORD; empty means no title priority.',\n  'list','[]'::jsonb")
  expect(fn('security.gap_closure_summary_v1')).toContain("g3.act in ('queue_read', 'refind_page', 'fee_list', 'calendar_decision', 'capture_needed', 'rule_needed')")
  expect(fn('security.gap_closure_course_v1')).toContain("'next_action', st.action")
  expect(migration).toContain("values('gap-controller',null,'select security.gap_controller_tick_v1()',md5('select security.gap_controller_tick_v1()'),")
  expect(migration).toContain("values('gap-controller','Platform upkeep',")
  expect(migration).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
  expect(migration).not.toMatch(/https?:\/\//)
  expect(migration).not.toMatch(/\b\d{6}[0-9A-Z]\b/)
  expect(migration).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
