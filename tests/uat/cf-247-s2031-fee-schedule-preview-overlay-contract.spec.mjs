// Guards: CF-247 s2031 Engine-FeeSchedulePreviewOverlay (Platform Admin approval by name, 18 Dec 2026, PC-V743-AU53-21 / Admin #3651, #3647 section 2 option b): a fee-list preview takes request-scoped candidate rules and an optional candidate registration, reads only the retained copy, compares through the existing read-only preview, persists nothing and cannot apply; mixed modes, unlisted keys, a changed parent, another document and scope outside the parent are refused; every other mode is unchanged
import fs from 'node:fs'
import { test, expect } from '@playwright/test'
import { transformSync } from 'esbuild'

const S = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const slice = (a, b) => S.slice(S.indexOf(a), S.indexOf(b)).replace(/export function/g, 'function')
const m = new Function(transformSync('const t = (v) => String(v ?? "").trim();\n' + slice('const CODE_CELL', 'const MULTI_CODE_CELL')
  + slice('function schedulesFrom', 'function htmlTextLines') + slice('// CF-247 s2031 Engine-FeeSchedulePreviewOverlay: the fee reader rules', 'async function sha256Hex')
  + slice('export function overlaySchedule', 'async function scheduleReadRules'), { loader: 'ts' }).code
  + '\nreturn { overlayProblem, overlaySchedule, canonicalJson }')()

const parent = { provider_cricos: '012345X', url: 'https://example.edu/fees.pdf', fee_year: 2027, basis: 'annual', label: 'p', fee_period: 'year' }
const regs = { parent_key: { ...m.overlaySchedule({ schedule_key: 'parent_key', ...parent }) } }
const ok = { retained_only: true, storage_path: 'layer2/x.pdf', expected_sha256: 'a'.repeat(64), schedule: 'parent_key' }
const cand = { schedule_key: 'cand_key', ...parent, basis: 'first_year', fee_period: 'first_year', codes: ['000001A'] }

test('s2031: a valid overlay passes; the candidate keeps the register shape', () => {
  expect(m.overlayProblem({ ...ok, rules: { period_patterns: ['first_year=x'] }, registration: cand }, regs)).toBeNull()
  expect(m.overlaySchedule(cand)).toMatchObject({ basis: 'first_year', fee_period: 'first_year', codes: ['000001A'], url: parent.url })
  expect(m.canonicalJson({ b: 1, a: [2, { d: 1, c: 0 }] })).toBe('{"a":[2,{"c":0,"d":1}],"b":1}')
})

test('s2031: unsafe or mixed requests are refused', () => {
  const p = (x) => m.overlayProblem({ ...ok, ...x }, regs)
  expect(m.overlayProblem({ ...ok, retained_only: false, registration: cand }, regs)).toBe('OVERLAY_NEEDS_RETAINED_COPY')
  expect(p({ codes: ['000001A'], registration: cand })).toBe('OVERLAY_MIXED_MODE')
  expect(p({ token: 'x', registration: cand })).toBe('OVERLAY_MIXED_MODE')
  expect(p({ rules: { schedule_routes: ['firecrawl'] } })).toBe('OVERLAY_RULE_NOT_ALLOWED')
  expect(p({ rules: { period_patterns: 'x' } })).toBe('OVERLAY_RULE_VALUE_INVALID')
  expect(p({ registration: { ...cand, held: false } })).toBe('OVERLAY_REGISTRATION_FIELD_NOT_ALLOWED')
  expect(p({ registration: { ...cand, schedule_key: 'parent_key' } })).toBe('OVERLAY_REGISTRATION_IDENTITY_TAKEN')
  expect(p({ registration: { ...cand, url: 'https://example.edu/other.pdf' } })).toBe('OVERLAY_REGISTRATION_NOT_THE_SAME_DOCUMENT')
  expect(p({ registration: { ...cand, codes: [] } })).toBe('OVERLAY_SCOPE_NOT_LISTED')
  const scoped = { parent_key: { ...regs.parent_key, codes: ['000002B'] } }
  expect(m.overlayProblem({ ...ok, registration: cand }, scoped)).toBe('OVERLAY_SCOPE_OUTSIDE_PARENT')
  expect(p({})).toBe('OVERLAY_EMPTY')
})

test('s2031: the overlay never reaches a write and other modes are unchanged', () => {
  const body = S.slice(S.indexOf('      if (overlayMode) {\n        // CF-247 s2031: the existing read'), S.indexOf('      if (mode === "apply") {\n        if (parsed.rows.length'))
  expect(body).toContain('writes: 0'); expect(body).toContain('overlay_digest')
  expect(body).not.toMatch(/c\.rpc|storage\.from|upload/)
  const pre = S.slice(S.indexOf('const { data: preview, error } = await c.rpc("svc_fee_schedule_preview"'), S.indexOf('      if (overlayMode) {\n        // CF-247 s2031: the existing read'))
  expect(pre).not.toMatch(/apply|register/)
  expect(S).toContain('if (mode !== "preview_overlay" && (body.rules !== undefined || body.registration !== undefined || body.expected_parent_digest !== undefined))')
  expect(S).toContain('"OVERLAY_PARENT_CHANGED"')
  expect(S).toContain('await scheduleReadRules(c, sc.provider_cricos, overlayMode ? (body.rules ?? {}) : undefined)')
  expect(S).toContain('p_include_held: mode === "dry_run" })')
  expect(S).toMatch(/const VERSION = "fee-schedule-etl-v0\.9\.(28|29|3[0-9]|4[0-9])";/)  // s2042 bumps the version
  expect(S.slice(S.indexOf('// CF-247 s2031 Engine-FeeSchedulePreviewOverlay: the fee reader rules'), S.indexOf('async function scheduleReadRules'))).not.toMatch(/00026A|sydney|108334C/i)
})
