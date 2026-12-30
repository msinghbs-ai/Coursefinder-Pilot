// Guards: CF-247 D74-ConfirmSubmitsRequalifyReads (COORD-S1 release 255 §3, 493 §1): a confirmed reader build submits the sample re-reads once; a failure never fails the confirm.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/d74_confirm_submits_requalify_reads.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
import crypto from 'node:crypto'

const M = fs.readFileSync(`supabase/migrations/${fs.readdirSync('supabase/migrations').find((f) => f.includes('_d74_confirm_submits_requalify_reads'))}`, 'utf8')
const B = fs.readFileSync('tests/fixtures/d74-confirm-requalify/reader-build-confirm.before.sql', 'utf8'), md5 = (t) => crypto.createHash('md5').update(t).digest('hex')
const pairs = [...M.matchAll(/a := \$a\$([\s\S]*?)\$a\$;\n\s+b := \$b\$([\s\S]*?)\$b\$;/g)].map((m) => [m[1], m[2]])
const now = pairs.reduce((d, [a, b]) => { expect(d.split(a).length).toBe(2); return d.replace(a, () => b) }, B)

test('one function changes in two places and nowhere else; checked by md5 before and after', () => {
  expect(pairs).toHaveLength(2)
  expect(M.slice(M.indexOf('do $pre$'), M.indexOf('end $pre$;'))).toContain(md5(B))
  expect(M.slice(M.indexOf('do $post$'))).toContain(md5(now))
})

test('the confirm submits the existing re-read routine once, after the pin moves, only for a build, and a failure is caught and logged', () => {
  const pin = now.indexOf("key = 'cycle.intended_reader_build'"), call = now.indexOf('v_rq := security.mapping_requalify_reads_v1(null);')
  expect(pin).toBeGreaterThan(0); expect(call).toBeGreaterThan(pin)
  expect(now.split('security.mapping_requalify_reads_v1(').length).toBe(2)
  const block = now.slice(now.indexOf('if p_build is not null then\n    begin'), now.indexOf("'requalify', v_rq);"))
  expect(block).toContain('exception when others then'); expect(block).toContain("'build_confirm_requalify_failed'"); expect(block).toContain("'build_confirm_requalify_submitted'")
  expect(block).not.toMatch(/\braise\b/)
})

test('housekeeping; no job switched on; no catalogue value', () => {
  const code = M.replace(/^\s*--.*$/gm, '')
  expect(code).not.toMatch(/\bdrop\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.|https?:\/\/|\b[0-9a-f]{12}\b'/i)
  expect(M).toMatch(/^-- Replaces: security\.reader_build_confirm_v1/m); expect(M).toMatch(/^-- Retires: nothing$/m)
})
