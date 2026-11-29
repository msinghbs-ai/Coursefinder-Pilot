// Guards: CF-247 s1402 (PC-20261130-0858-GDAM-PARALLEL item 4): the daily AER validation renewal runs in the database through two targets of the existing rollup scheduler, on exactly the standing rule of 18 Nov 2026 20:53 AEDT (S1-AER s674): due by aer.validation_renew_after_days, unchanged thresholds (0.8 / 0.9 confidence, 8-character quote), the validator md5 the rule was given for, mode 2, not suspended; an uncovered change writes nothing and fails with its reason; no new cron job, queue or engine; the GitHub workflow loses its schedule
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const m = fs.readFileSync('supabase/migrations/20261202010000_cf247_s1402_aer_validation_renew_runtime.sql', 'utf8')
const code = m.split('\n').filter((l) => !/^\s*--/.test(l)).join('\n')
const W = fs.readFileSync('.github/workflows/aer-validation-renew.yml', 'utf8')
const S = fs.readFileSync('scripts/aer-validation-renew.mjs', 'utf8')

test('the renewal keeps the standing rule\'s checks, validators and control event, the same as the manual script', () => {
  for (const md5 of ['945077fe5dc291cc0893976f8fe65aef', '162cfa24e35bfcc9100c1bea81c61b6a']) { expect(code).toContain(`'${md5}'`); expect(S).toContain(`md5: '${md5}'`) }
  expect(code).toContain("v_conf numeric := case p_rule when 'course' then 0.8 else 0.9 end;")
  expect(code).toContain("security.pipeline_num_v1('aer.machine_min_quote_chars', -1) <> 8")
  expect(code).toContain("security.pipeline_num_v1(v_mode_key, -1) <> 2")
  expect(code).toContain("security.pipeline_num_v1('aer.machine_suspended', 0) >= 1")
  expect(code).toContain("security.pipeline_num_v1('aer.validation_renew_after_days', -1)")
  expect(code).toContain("return jsonb_build_object('rule', p_rule, 'renewed', false, 'reason', 'not due'")
  expect(code).toContain('NOT renewed, the standing rule does not cover it')
  expect(code).toContain("'Platform Admin standing rule 18 Nov 2026 20:53 AEDT (S1-AER s674): automatic 7-day renewal on unchanged thresholds'")
  expect(S).toContain("'Platform Admin standing rule 18 Nov 2026 20:53 AEDT (S1-AER s674): automatic 7-day renewal on unchanged thresholds'")
  expect(code).toContain("(v - 'history_disagreements' - 'history')")
  // a validation that does not pass fails the rollup run (Admin shows it as failed), never a success or a warning
  expect(code).toContain("raise exception 'AER validation (%) did not pass: passed %, regressions on recheck %")
  expect(code).not.toMatch(/raise warning/i)
  // never changes a setting, mode or threshold
  expect(code).not.toMatch(/update pipeline\.platform_toolset_settings|set value/i)
  expect(code).toContain('revoke all on function security.aer_validation_renew_v1(text) from public, anon, authenticated;')
})

test('two live rollup targets, no new cron job, numbers only as settings or fixed rule values', () => {
  expect(code).toContain("('aer-validation-renew-course', null, $c$select security.aer_validation_renew_v1('course')$c$")
  expect(code).toContain("('aer-validation-renew-matrix', null, $c$select security.aer_validation_renew_v1('matrix')$c$")
  expect((code.match(/'live'/g) || []).length).toBe(2)
  expect(code).not.toMatch(/cron\.schedule|insert into cron\.|create table|create sequence/i)
  expect(m).toMatch(/^-- Replaces: the schedule of \.github\/workflows\/aer-validation-renew\.yml/m)
  expect(m).toMatch(/^-- Retires: nothing/m)
})

test('the workflow has no schedule and stays for status and a renewal by hand', () => {
  expect(W).not.toMatch(/^\s*schedule:/m)
  expect(W).toContain('workflow_dispatch:')
  expect(W).toContain('MODE: ${{ inputs.mode }}')
})
