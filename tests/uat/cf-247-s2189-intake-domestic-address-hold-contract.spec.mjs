// Guards: CF-247 s2189 Untether-Core (COORD-S1 release 495 §4): a start read from an address the university's domestic page patterns name is held by name, never written.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2189_intake_domestic_address_hold.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'

const M = fs.readFileSync(`supabase/migrations/${fs.readdirSync('supabase/migrations').find((f) => f.includes('_s2189_intake_writer_domestic_address_hold'))}`, 'utf8')
const B = (n) => fs.readFileSync(`tests/fixtures/s2189-domestic/${n}.before.sql`, 'utf8'), md5 = (t) => crypto.createHash('md5').update(t).digest('hex')
const pairs = [...M.matchAll(/a := \$a\$([\s\S]*?)\$a\$;\n\s+b := \$b\$([\s\S]*?)\$b\$;/g)].map((m) => [m[1], m[2]])
const apply = (t, ps) => ps.reduce((d, [a, b]) => { expect(d.split(a).length).toBe(2); return d.replace(a, () => b) }, t)

test('two functions change in three places and nowhere else; checked by md5 before and after', () => {
  expect(pairs).toHaveLength(3)
  const now = [apply(B('reader-job-intakes'), pairs.slice(0, 2)), apply(B('admit-now-intakes'), pairs.slice(2))]
  const pre = M.slice(M.indexOf('do $pre$'), M.indexOf('end $pre$;')), post = M.slice(M.indexOf('do $post$'))
  for (const n of ['reader-job-intakes', 'admit-now-intakes']) expect(pre).toContain(md5(B(n)))
  for (const t of now) expect(post).toContain(md5(t))
  for (const [a, b] of pairs) expect(b.startsWith(a)).toBe(true)  // each change only adds lines after an unchanged one
})

test('the start writer asks the read copy\'s own address, by the configured rule, before the view and the typed check', () => {
  const w = apply(B('reader-job-intakes'), pairs.slice(0, 2))
  expect(pairs[0][1]).toContain('security.d74_domestic_course_url_v2(c.provider_id, (select ea.source_url from pipeline.evidence_artifacts ea where ea.id = res.evidence_id)) dom_view')
  const hold = w.indexOf("elsif r.dom_view then v_res := jsonb_build_object('outcome', 'held', 'reason', 'audience_domestic_view');")
  expect(hold).toBeGreaterThan(0)
  for (const later of ["'typed_held'", "'dated_audience_not_proved'", "'month_only_audience_not_proved'", "'outcome', 'admitted'"]) expect(w.indexOf(later)).toBeGreaterThan(hold)
})

test('Admit now: a row from a domestic address never replaces or fills another; its insert path is the same writer', () => {
  const w = apply(B('admit-now-intakes'), pairs.slice(2))
  const hold = w.indexOf("v := security.admit_now_hold_v1(v, 'AUDIENCE_DOMESTIC_VIEW'); continue;")
  expect(hold).toBeGreaterThan(0)
  expect(w.indexOf("update catalogue.course_intakes o set status = 'inactive'")).toBeGreaterThan(hold)
  expect(w).toContain('security.reader_job_admit_intakes_v1(nj.job_id,')
})

test('housekeeping; no catalogue value', () => {
  const code = M.replace(/^\s*--.*$/gm, '')
  expect(code).not.toMatch(/\bdrop\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|https?:\/\/|\.edu\b|\b\d{5,6}[A-Z]\b/i)
  expect(M).toMatch(/^-- Replaces: security\.reader_job_admit_intakes_v1, security\.admit_now_intakes_v1/m); expect(M).toMatch(/^-- Retires: nothing$/m)
  expect(M).not.toMatch(/insert into|update pipeline|update catalogue\.course_intakes set/i)
})
