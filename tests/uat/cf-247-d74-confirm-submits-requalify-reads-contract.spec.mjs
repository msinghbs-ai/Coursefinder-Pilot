// Guards: CF-247 D74-ConfirmSubmitsRequalifyReads (COORD-S1 release 255 §3, 493 §1): a confirmed reader build submits the sample re-reads of every due version; a failure or cancel never fails the confirm.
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

test('the confirm submits every due version (no batch cut, again while time-stopped and progressing), after the pin moves, only for a build; a failure or cancel is caught and logged', () => {
  const pin = now.indexOf("key = 'cycle.intended_reader_build'"), call = now.indexOf('v_one := security.mapping_requalify_reads_v1(v_cap);')
  expect(pin).toBeGreaterThan(0); expect(call).toBeGreaterThan(pin)
  expect(now.split('security.mapping_requalify_reads_v1(').length).toBe(2)
  // S1-Acceptance 14:15 §1 (a): the limit is the count of qualified and active versions, never the batch setting; the loop ends complete, stopped or without progress
  expect(now).toMatch(/v_cap := greatest\(1, \(select count\(\*\)::integer from pipeline\.uni_adapter_mapping_versions m where m\.state in \('qualified', 'active'\)\)\);/)
  expect(now).toContain("'stopped_for_time')::boolean, false) is not true then v_rq := v_rq || jsonb_build_object('complete', true); exit;")
  expect(now).toContain("jsonb_build_object('stopped', 'NO_PROGRESS_WITHIN_TIME'); exit;")
  const block = now.slice(now.indexOf('if p_build is not null then\n    v_rq :='), now.indexOf("'requalify', v_rq);"))
  // S1-Acceptance 14:15 §1 (b): a cancel or statement time-out is caught by name, beside every other error
  expect(block).toMatch(/when query_canceled then v_one := jsonb_build_object\('failed'/); expect(block).toMatch(/when others then v_one := jsonb_build_object\('failed'/)
  for (const a of ['build_confirm_requalify_failed', 'build_confirm_requalify_submitted', 'build_confirm_requalify_incomplete']) expect(block).toContain(`'${a}'`)
  expect(block).not.toMatch(/\braise\b/)
})

test('housekeeping; no job switched on; no catalogue value', () => {
  const code = M.replace(/^\s*--.*$/gm, '')
  expect(code).not.toMatch(/\bdrop\b|\bdelete\s+from\b|\btruncate\b|create\s+temp|cron\.|https?:\/\/|\b[0-9a-f]{12}\b'/i)
  expect(M).toMatch(/^-- Replaces: security\.reader_build_confirm_v1/m); expect(M).toMatch(/^-- Retires: nothing$/m)
})
