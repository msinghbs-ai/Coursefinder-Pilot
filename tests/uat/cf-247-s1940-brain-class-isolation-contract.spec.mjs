// Guards: P0 scheduler recovery, lane A: the brain classes run as their own targets with their own batch and time budget settings, each record in its own subtransaction, and the moved-page proof reads the stored CRICOS index once, with no write to pending records (Platform Admin approval by name 13 Dec 2026 11:43; COORD-S1 review 13 Dec 12:28)
// CF-247 s1940. supabase/migrations/20261216225000_cf247_s1940_brain_class_isolation.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const s = fs.readFileSync('supabase/migrations/20261216225000_cf247_s1940_brain_class_isolation.sql', 'utf8')

test('the three live bodies are md5-checked before anything is replaced', () => {
  expect(s).toContain("is distinct from 'b5a998da13b393f66aba6a83c5f45534'")
  expect(s).toContain("is distinct from '316f30b2ff7c14929800d9d6f0da3de0'")
  expect(s).toContain("is distinct from '82d520b415a252415891a530124afbb6'")
})

test('each class is its own target, starting with a batch size of 0 (switched on step by step)', () => {
  for (const c of ['calendar_missing', 'mapping_incomplete', 'page_moved']) {
    expect(s).toContain(`'brain.${c}.batch_size'`)
    expect(s).toContain(`'brain.${c}.budget_seconds'`)
    expect(s).toContain(`security.pipeline_num_v1(''brain.${c}.batch_size'',0)::int,array[''${c}'']`)
  }
  for (const t of ['brain-calendar-missing', 'brain-mapping-incomplete', 'brain-page-moved', 'page-cricos-index']) {
    expect(s).toContain(`('${t}',`)
  }
  expect(s).toContain('insert into pipeline.automation_catalogue')
  expect(s).not.toMatch(/rollup_target_controls/)
  expect(s).not.toMatch(/update\s+pipeline\.rollup_targets/i)
  expect(s).not.toMatch(/'brain\.batch_size',\s*to_jsonb/)
})

test('the brain takes a time budget and keeps each record in its own subtransaction', () => {
  expect(s).toContain('CREATE OR REPLACE FUNCTION security.brain_governed_classes_v2(p_limit integer, p_classes text[], p_budget_seconds integer)')
  expect(s).toContain('exit when p_budget_seconds is not null and handled>0 and clock_timestamp()-tick_started>make_interval(secs=>p_budget_seconds);')
  expect(s).toContain("exception when query_canceled then")
  expect(s).toContain("'ITEM_TIME_CAP'")
  expect(s).toContain('exit when capped;')
  expect(s).toContain("and (a.class_key<>'page_moved' or index_fresh)")
  expect(s).toContain('select security.brain_governed_classes_v2(p_limit, p_classes, null)')
})

test('the moved-page step calls the index proof once', () => {
  const step = s.slice(s.indexOf('CREATE OR REPLACE FUNCTION security.page_moved_step_v1'))
  expect((step.match(/page_moved_proof_v2\(/g) || []).length).toBe(1)
  expect(step).not.toContain('page_moved_proof_v1(')
})

test('the index uses the proof\'s own CRICOS expression and is a commented, locked table', () => {
  const rx = "'\\mCRICOS(?: course)?(?: code)?[^[:alnum:]\\n]{1,18}([0-9]{6}[a-z0-9])\\M'"
  expect(s.split(rx).length - 1).toBeGreaterThanOrEqual(2)
  expect(s).toContain('comment on table pipeline.page_cricos_index ')
  expect(s).toContain('comment on table pipeline.page_cricos_index_cursor ')
  expect(s).toContain("'page_index.batch_readings'")
  expect(s).toContain("'page_index.max_lag_minutes'")
})

test('no pending record is written, nothing is dropped, no D74 function or JSON format is touched', () => {
  // statements the migration itself runs (function bodies, which run later on the schedule, are left out)
  const outside = s.replace(/\$function\$[\s\S]*?\$function\$/g, '').replace(/\$f\$[\s\S]*?\$f\$/g, '').replace(/\$guard\$[\s\S]*?\$guard\$/g, '')
  expect(outside).not.toMatch(/(insert\s+into|update|delete\s+from)\s+pipeline\.(brain_gap_progress|recovery_actions)/i)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger|index)|truncate\s)/i)
  expect(s).not.toMatch(/function\s+security\.d74_/i)
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).toContain("('job', 'university-evidence-steps'")
})
