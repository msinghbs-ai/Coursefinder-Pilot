// Guards: CF-247 s2327 Cycle-UpdateAllFields steps 1 to 3 (UPDATE-CYCLE-V743.md): what is due and why, one look for each address, the next year's address as a proposal; ships off
import { test, expect } from '@playwright/test'
import { readFileSync, readdirSync } from 'node:fs'

const file = readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2327_cycle_due_and_look.sql'))
const sql = readFileSync(`supabase/migrations/${file}`, 'utf8')
const body = (name) => {
  const at = sql.indexOf(`create function security.${name}(`)
  expect(at, name).toBeGreaterThan(-1)
  return sql.slice(at, sql.indexOf('end $function$;', at) > -1 ? sql.indexOf('$function$;', sql.indexOf('$function$', at) + 10) : undefined)
}

test('ships off: the switch is 0, every step that acts refuses while it is, and no job is made', () => {
  expect(sql).toMatch(/'cycle\.update_on'[^\n]*'number', '0', 0, 1/)
  for (const f of ['cycle_look_start_v1', 'cycle_look_step_v1', 'cycle_hand_over_v1']) {
    expect(body(f)).toContain("security.pipeline_num_v1('cycle.update_on', 0) < 1")
    expect(body(f)).toContain("coalesce(auth.role(), '') <> 'service_role'")
  }
  expect(sql).not.toMatch(/cron\.schedule|cron\.alter_job|rollup_targets/i)
})

test('every time is a setting, for each field of the cycle', () => {
  for (const f of ['links', 'fees', 'fees_season', 'intakes', 'deadline', 'english', 'entry_wording', 'aer', 'award', 'award_closing', 'description']) expect(sql, f).toContain(`('cycle.days.${f}',`)
  expect(body('cycle_field_days_v1')).toContain("security.pipeline_num_v1('cycle.days.'")
  expect(body('cycle_due_v1')).not.toMatch(/interval '\d+/)
})

test('the due read writes nothing and reads the page and the document a value rests on', () => {
  const b = body('cycle_due_v1')
  expect(b).toContain('language sql stable')
  expect(b).not.toMatch(/\b(insert into|update pipeline|update catalogue|delete from)\b/)
  for (const r of ['CLOSED_SINCE', 'NEW_COPY_STORED', 'TIME_PASSED']) expect(b).toContain(`'${r}'`)
  for (const t of ['course_fees', 'course_intakes', 'course_english_requirements', 'course_entry_requirements', 'provider_entry_matrix']) expect(b).toContain(`catalogue.${t}`)
})

test('the same bytes or the same text stop the look; a changed page is bound only when it proves its course', () => {
  const b = body('cycle_look_step_v1')
  expect(b.indexOf("'SAME_BYTES'")).toBeGreaterThan(-1)
  expect(b.indexOf("'SAME_BYTES'")).toBeLessThan(b.indexOf("'SAME_TEXT'"))
  expect(b.indexOf("'SAME_TEXT'")).toBeLessThan(b.indexOf('security.course_page_rebind_v2('))
  expect(b).toMatch(/g\.evidence_id = v_new\.id and g\.identity_basis is not null\) then raise exception/)
  expect(b).toContain("'NEW_COPY_NOT_PROVED: '")
})

test('a later stored copy counts only in the same view, and a copy that shows another view stays out', () => {
  expect(body('cycle_due_v1')).toContain('security.cycle_copy_usable_v1(p_provider, a.url, a.evidence_id, x.id)')
  const m = body('cycle_copy_made_v1')
  for (const w of ['page_actions', 'request_cookie', 'page_format', 'read_via']) expect(m).toContain(w)
  const b = body('cycle_look_step_v1')
  expect(b).toMatch(/\(v_made->>'rendered'\)::boolean and w\.request_cookie is null then 'firecrawl'/)
  expect(b.indexOf("'NEW_COPY_SHOWS_LESS: '")).toBeGreaterThan(-1)
  expect(b.indexOf("'NEW_COPY_SHOWS_LESS: '")).toBeLessThan(b.indexOf('security.course_page_rebind_v2('))
})

test("the next year's address is a proposal: listed by the university, on its own site, never fetched", () => {
  const b = body('cycle_next_address_v1')
  expect(b).toContain('pipeline.site_map_returns')
  expect(b).toContain("security.provider_page_host_v1(v_p, c.url) is not distinct from 'own'")
  expect(b).not.toMatch(/capture|submit|fee_schedule_register|rebind/)
})

test('no catalogue row is written, nothing is dropped or deleted, and no table is open', () => {
  expect(sql).not.toMatch(/\b(insert into|update|delete from) (catalogue|scholarship|api|search)\./)
  expect(sql.replace(/^\s*--.*$/gm, '')).not.toMatch(/\b(drop|truncate|delete from|create temp)\b/i)
  expect(sql).toContain('revoke all on pipeline.cycle_look_runs, pipeline.cycle_looks, pipeline.cycle_due_lines, pipeline.cycle_address_proposals from public, anon, authenticated')
  for (const t of ['cycle_look_runs', 'cycle_looks', 'cycle_due_lines', 'cycle_address_proposals']) expect(sql).toContain(`alter table pipeline.${t} enable row level security`)
})
