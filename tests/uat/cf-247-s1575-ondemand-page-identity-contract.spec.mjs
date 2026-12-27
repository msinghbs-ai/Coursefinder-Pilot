// Guards: CF-247 s1575 (Stage 4b Murdoch trial finding, Platform Admin direction 3 Dec 2026 13:15 AEDT; identity option (a)): the OnDemand engine fetches only
// the university's own course pages (the mapping's url_pattern), reads every CRICOS code a page gives for itself, and a course's own code read on its own
// bound page is recorded (pipeline.page_identity_reads) and accepted by C28 beside the page basis cricos_code_on_page; identity records are not changed.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import { pathToFileURL } from 'node:url'

const MIG = fs.readFileSync('supabase/migrations/20261213041000_cf247_s1575_ondemand_page_identity.sql', 'utf8')
const W = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')

test('the migration applies only on the expected live definitions and changes no identity record', () => {
  for (const m of ['547282668e3af9d9cabbe7b3d1b435ae', '23f1b8f7e508d8d931fd38458c8559b5', '1e5bc1326c7953eaead502985db18a77']) expect(MIG).toContain(m)
  expect(MIG).toMatch(/^-- Replaces: /m)
  expect(MIG).toMatch(/^-- Retires: /m)
  expect(MIG).toContain('comment on table pipeline.page_identity_reads is')
  expect(MIG).not.toMatch(/update\s+pipeline\.coverage_course_pages/i)
  expect(MIG).not.toMatch(/update\s+catalogue\.courses/i)
  expect(MIG).toContain("'reason', 'fee_row_by_cricos_read_on_page'")
  expect(MIG).toContain("r.code = v_code and r.page_url = v_url")
  expect(MIG).toContain("security.pipeline_num_v1('ondemand.page_identity_max_age_days', 30)")
  expect(MIG).toContain("and x->>'page_url' = g.url")
  expect(MIG).toContain("'in_pattern', coalesce(v_pat is not null and g.url ~* v_pat, false)")
})

test('the worker fetches only in-pattern pages and proves the course\'s own code', () => {
  expect(W).toContain('if (!fee && it.url && !it.in_pattern) { bump("held:url_outside_mapping"); continue }')
  expect(W).toContain('const codes = readCricosCodes(raw, text, nx.mapping, Number(nx.cricos_window) || 400);')
  expect(W).toContain('page_code: code, page_url: String(it.url || ""), page_storage_path: pagePath,')
})

test('readCricosCodes: pattern, meta tag and a label with help text between it and the code', async () => {
  const od = await import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)  // pure module; Node 22 strips its types
  const m = { patterns: { cricos: 'CRICOS code[^0-9]{0,40}([0-9]{6}[A-Za-z])' } }
  const help = 'The Commonwealth Register of Institutions and Courses for Overseas Students lists every course an international student may study'
  const raw = `<meta name="cricos" content="119111E"><dt>CRICOS code <span class="tip">${help}</span></dt><dd>119111E</dd><footer>CRICOS Provider Code 00125J</footer>`
  const text = od.plainText(raw)
  expect(od.readCricos(text, m)).toBeNull()  // the trial's failure: help text longer than the pattern's window
  expect(od.readCricosCodes(raw, text, m, 400)).toEqual(['119111E'])
  expect(od.readCricosCodes('', od.plainText(`<dt>CRICOS code <span>${help}</span></dt><dd>119111E</dd>`), m, 400)).toEqual(['119111E'])
  expect(od.readCricosCodes('', 'CRICOS Provider Code 00125J', m, 400)).toEqual([])
  expect(od.readCricosCodes('', 'CRICOS code: 012345A, 067890B', m, 400)).toEqual(['012345A'])
})

// CF-247 s2211 Binding-SharedPageOwnCode (release 288 §1, QA-Untether-Tests): the label window's every code-shaped token is kept beside the codes, whatever
// stands between them; cricos and cricos_codes read as before
test('a single CRICOS label keeps every code-shaped token of its window in fields_v1 cricos_label_list; cricos and cricos_codes unchanged', async () => {
  const od = await import(pathToFileURL('supabase/functions/coverage-sweep/ondemand.ts').href)
  for (const separator of [', ', ' and ', '\n', ' | ', ' / ', ' & ', '; ', ' or ', ' - ', ' ', ' (', ',\n']) {
    const line = 'CRICOS: 012345A' + separator + '067890B'
    const fields = od.readFields(line, {}, 2027, null, line)
    expect.soft(fields.cricos, line).toBe('012345A')
    expect.soft(fields.cricos_codes, line).toEqual(['012345A'])
    expect.soft(fields.cricos_label_list, line).toEqual(['012345A', '067890B'])
  }
  const one = 'CRICOS: 012345A,\nDuration 3 years'
  expect(od.readFields(one, {}, 2027, null, one).cricos_label_list).toEqual(['012345A'])
  expect(od.readCricosCodes('', 'CRICOS Code: 0123456, 0123457, 0123456', {}, 400, { every: true })).toEqual(['0123456', '0123457'])
  expect(od.readCricosCodes('', 'CRICOS Provider Code 0012345', {}, 400, { every: true })).toEqual([])
})
