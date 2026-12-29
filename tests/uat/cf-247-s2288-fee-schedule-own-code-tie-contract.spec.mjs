// Guards: CF-247 s2288 FeeSchedule-OwnCodeProvedByCoursePage (COORD-S1 release 476 section 1): a list row that carries only the university's own course code belongs to the one course whose own
// bound page prints that code beside its registry code. Source contract (no database); the rolled-back proof is supabase/tests/s2288_fee_schedule_own_code_tie.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'

const PARTS = 'tests/fixtures/migration-parts/reader_build_20261230b/', part = (n) => fs.readFileSync(PARTS + fs.readdirSync(PARTS).find((f) => f.includes(n)), 'utf8')
const M = part('_s2288_'), G = part('_s2238_'), BUILD = fs.readFileSync(`supabase/migrations/${fs.readdirSync('supabase/migrations').find((f) => f.includes('reader_build_20261230b'))}`, 'utf8')
const IDX = fs.readFileSync('supabase/functions/fee-schedule-etl/index.ts', 'utf8')
const md5 = (t) => crypto.createHash('md5').update(t).digest('hex')
const before = G.match(/FUNCTION public\.svc_fee_schedule_apply_verified_v1\([\s\S]*?AS \$function\$([\s\S]*?)\$function\$/)[1]
const pairs = [...M.matchAll(/a := \$a\$([\s\S]*?)\$a\$;\n\s+b := \$b\$([\s\S]*?)\$b\$;/g)]
let now = before
for (const [, a, b] of pairs) { expect(now.split(a).length).toBe(2); now = now.replace(a, () => b) }

test('the part is in the build file byte for byte; five places of the verified apply change and nothing else', () => {
  expect(BUILD).toContain(M); expect(BUILD).toContain(': 4 approved parts'); expect(pairs).toHaveLength(5)
  expect(M.slice(M.indexOf('do $pre$'), M.indexOf('end $pre$;'))).toContain(md5(before)); expect(M.slice(M.indexOf('do $post$'))).toContain(md5(now))
})

test('own-code rows only for such a list, proved again from the stored pages before the write, and the proof is on the receipt', () => {
  expect(now).toContain("v_own := reg.row_code = 'own_code';"); expect(now).toContain("'OWN_CODE_ROWS_NEED_OWN_CODE_LIST'"); expect(now).toContain("'OWN_CODE_MISSING_ON_ROW'")
  const prove = now.indexOf('security.fee_schedule_own_code_rows_v1(fee_source.provider_id, p_rows, coalesce(v_list_text'), write = now.indexOf('native_result:=')
  expect(prove).toBeGreaterThan(0); expect(write).toBeGreaterThan(prove)
  expect(now).toContain('or (v_own and v_own_proof ? x.course_cricos))'); expect(now).toContain("jsonb_build_object('own_code', (select p.value"); expect(now).toContain("jsonb_build_object('own_code_held', v_own_held)")
})

test('the pair: one per page, the registry code of this one active course, the bound page on the own host, the signed text of the stored bytes', () => {
  const f = M.slice(M.indexOf('function security.fee_schedule_own_code_pairs_v1'), M.indexOf('comment on function security.fee_schedule_own_code_pairs_v1'))
  for (const s of ["g.status = 'bound' and g.read_status = 'read'", 'x.evidence_sha256 = e.content_hash', "= 'own' loop", 'coalesce(cardinality(v_own), 0) <> 1 or coalesce(cardinality(v_reg), 0) <> 1', 'is distinct from array[r.id]']) expect(f).toContain(s)
})

test('every refusal has its reason; nothing is matched by name', () => {
  for (const r of ['OWN_CODE_NOT_ON_A_COURSE_PAGE', 'OWN_CODE_ON_TWO_COURSES', 'OWN_CODE_OF_ANOTHER_COURSE', 'OWN_CODE_NOT_ON_ONE_LIST_ROW', 'REGISTRY_CODE_DIFFERS', 'OWN_CODE_NOT_IN_QUOTE']) expect(M).toContain(`'${r}'`)
  expect(M.replace(/^\s*--.*$/gm, '')).not.toMatch(/canonical_title|x->>'title'/)
})

test('the reader ties a core read only, before any preview or write, and refuses a list of named codes', () => {
  const at = IDX.indexOf('?.rowCode === "own_code"'); expect(at).toBeGreaterThan(IDX.indexOf('svc_fee_schedule_group_pick_v1')); expect(at).toBeLessThan(IDX.indexOf('rpc("svc_fee_schedule_source_register_v1"'))
  expect(IDX).toContain('"FEE_SCHEDULE_OWN_CODE_LIST_FORM"'); expect(IDX).toContain('rpc("svc_fee_schedule_own_code_rows_v1"')
})

test('housekeeping; no catalogue value; service role only', () => {
  const code = M.replace(/^\s*--.*$/gm, '')
  expect(code).not.toMatch(/\bdrop\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|https?:\/\/|\.edu\b|\b\d{6}[A-Z]\b/i)
  expect(M).toMatch(/from public, anon, authenticated;/); expect(M).toMatch(/^-- Replaces: public\.svc_fee_schedule_apply_verified_v1/m); expect(M).toMatch(/^-- Retires: nothing$/m)
})
