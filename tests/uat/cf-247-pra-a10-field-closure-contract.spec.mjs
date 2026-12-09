// Guards: v7.2 PR-A A10 (PR-A approved by name by the Platform Admin 9 Dec 2026 17:45; user request 16:50): closure, one recorded outcome for every in-scope course and field (admitted, held in Layer 4, or one absence row, fees included); not_published_for_year only from the university's own stored, read and checked year lists; a Layer 4 not_offered item only when both the year list and the course finder are stored and checked; an online-only course proposed to Layer 4 through the governed correction, never set; outcomes resolve when a value is admitted; daily step on the dispatcher, numbers as settings, no catalogue value.
import fs from 'node:fs'
import { expect, test } from '@playwright/test'

const migration = fs.readFileSync('supabase/migrations/20261214012000_cf247_pra_a10_field_closure.sql', 'utf8')
const fn = (name) => {
  const start = migration.indexOf(`create or replace function ${name}(`)
  expect(start, name).toBeGreaterThan(-1)
  return migration.slice(start, migration.indexOf('$function$;', start))
}

test('fees join the absence record with the new class not_published_for_year; every closure field is configuration', () => {
  expect(migration).toContain("values('not_published_for_year','Not published for the year',")
  expect(migration).toContain('alter table pipeline.course_field_absence add column if not exists reporting_year integer;')
  expect(migration).toContain('comment on table pipeline.closure_fields')
  for (const f of ['fees', 'intakes', 'english', 'entry_requirements', 'official_url', 'deadline', 'duration', 'delivery', 'campus', 'description', 'level', 'field_of_study'])
    expect(migration).toMatch(new RegExp(`\\('${f}','[^']+','\\{[^}]*\\}',(true|false),\\d+\\)`))
  expect(migration).toMatch(/\('fees','Tuition fee \(international\)','\{fee,fees,fee_ai_recheck\}',true,1\)/)
})

test('one outcome per course and field in a fixed order: admitted, held, then one absence class', () => {
  const o = fn('security.field_closure_outcomes_v1')
  expect(o).toContain("case when g.admitted then 'admitted'")
  expect(o).toContain("when g.held then 'held'")
  // a reader verdict on the stored page is kept before the year list
  expect(o.indexOf('coalesce(g.open_negative, false) then g.open_class')).toBeLessThan(o.indexOf("then 'not_published_for_year'"))
  expect(o).toContain("when g.year_list and lh.state = 'checked' and g.in_list is false then 'not_published_for_year'")
  expect(o).toContain("when g.field = 'official_url' then 'needs_source_discovery'")
  expect(o).toContain("when g.link_url is null then 'identity_unresolved'")
  expect(o).toContain("else 'evidence_pending' end new_class")
  expect(o).toContain('cross join pipeline.closure_fields f')
  // the reporting year is the existing setting-driven year
  expect(fn('security.field_closure_provider_v1')).toContain('v_year integer := security.d74_reporting_year_v1();')
})

test('a year list closes a course only when every active registration is stored, read in full and names enough courses', () => {
  const l = fn('security.field_closure_year_lists_v1')
  expect(l).toContain("reg.fee_year = p_year and reg.state = 'active' and not reg.capture_only")
  expect(l).toContain("r.route = 'page_text_v1' and r.status = 'ok'")
  expect(l).toContain('r.evidence_sha256 is not distinct from e.content_hash')
  expect(l).toContain("(rd.txt is not null and not rd.truncated) usable")
  const o = fn('security.field_closure_outcomes_v1')
  expect(o).toContain("when exists (select from lists l where not l.usable) then 'unread'")
  expect(o).toContain("security.pipeline_num_v1('closure.list_min_match_percent', 40) then 'thin'")
  // identity from the catalogue (CRICOS, own code); a course with neither is never closed by a list
  expect(o).toContain("case when cardinality(c.cricos || c.own) = 0 then null else")
  expect(o).toContain("ci.scheme = 'provider_course_code'")
})

test('not offered: both sources stored and checked; raised through flag_raise_v1 (official_url, not_offered); a person decides', () => {
  const p = fn('security.field_closure_provider_v1')
  expect(p).toContain("if v_list = 'checked' and v_finder = 'checked' and coalesce(p_not_offered_budget, 0) > 0 then")
  expect(p).toContain('where o.in_list is false and o.in_finder is false and o.link_url is not null')
  expect(p).toContain("perform security.flag_raise_v1('course', r.course_id::text, p_provider, 'official_url', 'not_offered',")
  expect(p).toContain("continue when v_flag.state = 'raised' or v_flag.input_mark is not distinct from v_mark and v_flag.state is not null;")
  const o = fn('security.field_closure_outcomes_v1')
  expect(o).toContain("pl.status = 'read' and coalesce(pl.links_found, 0) > 0")
  expect(o).toContain("security.pipeline_num_v1('closure.finder_min_match_percent', 40) then 'thin'")
  expect(o).toContain("security.pipeline_num_v1('closure.finder_max_age_days', 45)")
})

test('online only on its own page: a Layer 4 proposal naming the governed correction, nothing set directly', () => {
  const p = fn('security.field_closure_provider_v1')
  expect(p).toContain("'international', 'online_only_own_page'")
  expect(p).toContain("'route', 'security.course_fact_correct_v1', 'kind', 'open_to_international', 'value', false")
  expect(p).not.toMatch(/update\s+catalogue\.courses/i)
  expect(p).not.toMatch(/security\.course_fact_correct_v1\(/)
})

test('outcomes resolve when a value is admitted; closure rows are rewritten only when they change', () => {
  const p = fn('security.field_closure_provider_v1')
  expect(p).toContain("where o.outcome = 'admitted' and a.course_id = o.course_id and a.field = o.field and a.resolved_at is null")
  expect(p).toContain("'closure-v1'")
  expect(p).toContain('where o.write_row')
})

test('read path for reports and the Portal: per provider and field, per course with the source document', () => {
  const s = fn('security.field_closure_summary_v1')
  expect(s).toContain('count(*) filter (where not g.adm and g.hld) held')
  expect(s).toContain('no_outcome')
  const c = fn('security.field_closure_course_v1')
  expect(c).toContain("'source', case when a.evidence_id is null then null")
  expect(c).toContain("'latest_fee_year'")
  for (const f of ['public.admin_field_closure_v1', 'public.admin_field_closure_course_v1']) expect(fn(f)).toContain("coalesce(security.current_role_rank(), 0) < 3")
})

test('G1/G2: a catalogued dispatcher target with no number in its command; every number a setting; no catalogue value; nothing dropped', () => {
  expect(migration).toContain("values('field-closure',null,'select security.field_closure_tick_v1()',md5('select security.field_closure_tick_v1()'),")
  expect(migration).toContain("insert into pipeline.automation_catalogue(jobname,area,sort,label,description,control_rank,batch_editable,layer23_stage)\nvalues('field-closure',")
  expect(migration).not.toMatch(/cron\.(schedule|alter_job)\s*\(/)
  for (const k of ['closure.providers_per_run', 'closure.rerun_hours', 'closure.run_seconds', 'closure.list_min_match_percent', 'closure.own_code_min_chars',
    'closure.finder_max_age_days', 'closure.finder_min_match_percent', 'closure.finder_seen_slack_hours', 'closure.not_offered_per_run', 'closure.online_only_per_run']) {
    expect(migration).toContain(`('pipeline','${k}',`)
    expect(migration).toContain(`security.pipeline_num_v1('${k}',`)
  }
  expect(migration).not.toMatch(/https?:\/\/(?!\S*example)/)
  expect(migration).not.toMatch(/\b\d{6}[0-9A-Z]\b/) // no CRICOS code
  expect(migration).not.toMatch(/^\s*(drop|delete|truncate)\b/im)
})
