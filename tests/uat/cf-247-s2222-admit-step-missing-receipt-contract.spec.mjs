// Guards: CF-247 s2222 AdmitNow-AdmitStepOutcomes fix (COORD-S1 release 316 §2; SS-Programme-Control R315 HOLD): the empty admit step's helper counts every item of the job, with its stored result where there is one, so an item with no stored result (a missing receipt) beside an ok item with no value is held read_<its receipt> and every scoped course has exactly one outcome.
// Source contract on the migration (no database). The rolled-back database proof is supabase/tests/s2222_admit_step_missing_receipt.sql; QA's offline proof contract is cf-247-untether-ondemand-mixed-missing-receipt-contract.spec.mjs.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const sql = fs.readFileSync('supabase/migrations/20261217228200_cf247_s2222_admit_step_missing_receipt.sql', 'utf8')
const body = sql.replace(/^\s*--.*$/gm, '')
const helper = sql.slice(sql.indexOf('create or replace function security.mdg_cycle_admit_empty_v1'), sql.indexOf('$fn$;'))
const dbt = fs.readFileSync('supabase/tests/s2222_admit_step_missing_receipt.sql', 'utf8')

test('housekeeping header, guarded body, post checks; nothing dropped, deleted or temporary; G3 untouched; reporting only', () => {
  expect(sql).toMatch(/^-- Replaces: the results-view start of security\.mdg_cycle_admit_empty_v1 \(s2220\)/m)
  expect(sql).toMatch(/^-- Retires: nothing$/m)
  expect(body).toMatch(/do \$guard\$[\s\S]*ec3104726d2a2ef6341f0ac61feb31e5[\s\S]*end \$guard\$/)
  expect(body).toMatch(/do \$post\$[\s\S]*the helper does not count every item of the job[\s\S]*the helper is open to a public role[\s\S]*the validator qualified set moved[\s\S]*the D74 build key moved[\s\S]*the active jobs moved[\s\S]*end \$post\$/)
  expect(body).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(function|table|view|trigger|column|constraint|index)\b|\btruncate\b|create\s+temp|create\s+table|\binsert\s+into\b|\bupdate\s+\w/i)
  expect(body).not.toMatch(/website_v2_|website_edge_|website_api_v2_|zoho_edge_|svc_website_settings_v1|\bapi\./)
  expect(body).not.toMatch(/cron\.schedule|platform_toolset_settings/)
  // only the helper is redefined: no writer, fence or caller
  expect(body.match(/create or replace function/gi)).toHaveLength(1)
  expect(helper).toMatch(/^stable$/m)
  expect(helper).toContain("set search_path to ''")
})

test('release 316 §2: every item of the job, its stored result where there is one; a missing item is held read_<receipt>; ok with a value is never held', () => {
  expect(helper).toContain('from pipeline.reader_job_items i')
  expect(helper).toContain('left join pipeline.reader_job_results r on r.evidence_id = i.evidence_id and r.route = i.route and r.reader_version = i.result_reader_version')
  expect(helper).not.toContain('pipeline.reader_job_item_results')
  expect(helper).toContain("when r.evidence_id is null then 'read_' || coalesce(nullif(btrim(i.receipt), ''), nullif(btrim(i.status), ''), 'missing')")
  expect(helper).toContain("when r.status <> 'ok' then 'read_' || r.status")
  // a null result never drops the row: the value test is coalesced to false
  expect(helper).toMatch(/and not coalesce\(r\.status = 'ok' and case p_domain when 'fees' then jsonb_typeof\(r\.output->'fee'\) = 'object'\s+else r\.output->>'intake_status' = 'read' end, false\)/)
  // unchanged: the scope, the writer-that-wrote null, the outcome and count shapes
  expect(helper).toContain('and (p_courses is null or g.course_id = any (p_courses))')
  expect(helper).toContain("jsonb_typeof(p_result #> '{admit,counts}') = 'object' then null")
  expect(helper).toContain("'key', 'held:' || per.k, 'n', 1")
})

test('the rolled-back test plants a missing receipt beside an ok no-value read in one scoped job and ends with the marker', () => {
  for (const k of ['(M)', '(J)', '(W)', '(C)', 'CF-DBTEST-PASSED s2222', '3e8786b1-6c2c-4f7e-a06b-9146420a2e22', "receipt = 'missing'", "result_reader_version = 'none'",
                   "'held:read_missing'", "'held:not_international_view'", '1c92e4add6b3bc266114261881856a20', '719137ef2ba5062606911eb48a9f99fa'])
    expect(dbt).toContain(k)
  expect(dbt).not.toMatch(/create\s+temp/i)
})
