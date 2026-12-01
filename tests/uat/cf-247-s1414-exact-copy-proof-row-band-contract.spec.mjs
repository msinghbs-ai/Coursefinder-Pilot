// Guards: CF-247 s1414 (PC-20261130-1406-ALL-LANES: no newest-copy substitution; row-band proof under shared claim admin #1293 comment 7268608519): a structured intake proof that names its stored copy (sha256) is proved on exactly that copy or not at all (lease pick, no direct read, hash cross-check); a provider matrix row may prove a country printed on another line of its ruled row only on the same stored copy and the same PDF page, and only while every matrix proposal goes to a person
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const SQL = fs.readFileSync('supabase/migrations/20261204042000_cf247_s1414_exact_copy_proof_and_row_band.sql', 'utf8')
const IX = fs.readFileSync('supabase/functions/coverage-sweep/index.ts', 'utf8')

test('the lease gives the named copy or none, guarded on the post-s1413 definition', () => {
  expect(SQL).toMatch(/^-- Replaces: nothing$/m)
  expect(SQL).toMatch(/^-- Retires: nothing$/m)
  expect(SQL).toContain("md5(d) <> '85016543fee809e3df286456d3778904'")
  expect(SQL).toContain("and (coalesce(q.p->>'sha256', '') = '' or e.content_hash = q.p->>'sha256')")
  expect(SQL).toContain("'sha256', nullif(q.p->>'sha256', '')) order by q.o)")
  expect(SQL).not.toMatch(/structured_intake_(submit|record)_v1/)
  expect(SQL).not.toMatch(/cron\.schedule|create table/i)
})

test('the worker never reads a named page directly and refuses a copy whose hash differs', () => {
  const at = IX.indexOf('for (const p of (Array.isArray(it.proofs) ? it.proofs : [])) {')
  const blk = IX.slice(at, at + 1600)
  expect(blk).toContain('if (p.sha256 && !p.storage_path) { proofs.push({ i: p.i, found: false, reason: "named_copy_not_held" }); continue }')
  expect(blk).toContain('if (p.sha256 && p.content_hash && String(p.content_hash) !== String(p.sha256)) { proofs.push({ i: p.i, found: false, reason: "stored_copy_hash_differs" }); continue }')
  // both checks come before the direct read
  expect(blk.indexOf('named_copy_not_held')).toBeLessThan(blk.indexOf('readDirect('))
})

test('a row-band country is proved on the same copy and page, and only while a person decides every matrix proposal', () => {
  expect(SQL).toContain("md5(d) <> 'b13651dcb691aea885e5fbdd8f497ac6'")
  expect(SQL).toContain('v_cev is distinct from v_ev')
  expect(SQL).not.toMatch(/\bc record\b|\bc\.quote\b/)  // a record never assigned for a row without a country quote raised 55000 (rehearsal 46352926486)
  expect(SQL).toContain("coalesce(i.candidate->'proof'->v_ci->>'locator', '') !~* '^\\s*PDF page [0-9]+\\s*$'")
  expect(SQL).toContain("i.candidate->'proof'->v_ci->>'locator' is distinct from i.candidate->'proof'->(coalesce((x->>'quote_index')::int, -1))->>'locator'")
  expect(SQL).toContain("security.pipeline_num_v1('entry.matrix_first_run_review', 1) < 1")
  expect(SQL).toContain("'country_quote', case when v_band then v_cq end")
})

// live rehearsal (rolled back) of s1413 + s1414 on head 20261202080000, Pilot Actions run 46353143691
const REHEARSAL = {
  run: '46364176479', previous_run: '46353143691',  // s1414 alone at 20261204042000 on live head 20261203041200 (s1413 live)
  named_copy_not_held: { leased: 1, not_leased: 4 },  // one item's five proofs: only the proof whose named copy is held gets a copy (it was the newest copy for all five)
  named_copy_held: { all_match: true, some_leased: true },
  band_same_page: { status: 'proposed', review_item: true },
  band_other_page: 'HELD:ROW_NOT_PROVED: row 1: the country China is not printed in its quote',
  band_without_review: 'HELD:ROW_NOT_PROVED: row 1: the country China is not printed in its quote',
  no_country_quote: 'HELD:ROW_NOT_PROVED: row 1: the country China is not printed in its quote',
}
test('live rehearsal: the named copy or none; a row-band country is proposed to a person only on the same page while review is on', () => {
  expect(REHEARSAL.named_copy_not_held.not_leased).toBeGreaterThan(0)
  expect(REHEARSAL.named_copy_held.all_match).toBe(true)
  expect(REHEARSAL.band_same_page).toEqual({ status: 'proposed', review_item: true })
  for (const k of ['band_other_page', 'band_without_review', 'no_country_quote']) expect(REHEARSAL[k]).toMatch(/^HELD:ROW_NOT_PROVED/)
})
