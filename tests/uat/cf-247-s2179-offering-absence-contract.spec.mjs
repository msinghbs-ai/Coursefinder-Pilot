// Guards: CF-247 s2179 Untether-Core (COORD-S1 releases 174 §2 and 175, release 162 item 2): the offering reading writes each copy's page_cricos_index row from the reader container's result and reads the set back from it (fresh only when the row's digest equals the copy's), and each item's outcome is a course-level absence row of a registered class that the coverage build reads
import fs from 'node:fs'
import { test, expect } from '@playwright/test'

const MIG = fs.readFileSync('supabase/migrations/20261217217000_cf247_s2179_offering_absence_classes.sql', 'utf8')
const code = MIG.replace(/^\s*--.*$/gm, '')
const DBT = fs.readFileSync('supabase/tests/s2179_offering_absence.sql', 'utf8')

test('the four live definitions are pinned before they are replaced', () => {
  for (const m of ['3bd0837d12c3f22437e0f30eda3b33a2', '8374480d7622f520d8fdf5a00016d132', '805ad1776e941226aef6f933b29167fe', 'aff9af5bc20028cce6ad241205bc3cfd']) expect(code).toContain(`'${m}'`)
})

test('index rows: written from the container result, read back, fresh only by digest; no database text parsing, no schedule', () => {
  expect(code).toContain('insert into pipeline.page_cricos_index as k (evidence_id, reader_version, evidence_sha256, status, recorded_at, codes, single_code, not_truncated, index_version, indexed_at)')
  expect(code).toContain("select k.* into ix from pipeline.page_cricos_index k where k.evidence_id = cp.eid and k.reader_version = cp.reader_version;")
  expect(code).toContain("if ix.evidence_sha256 is distinct from cp.copy_sha then")
  expect(code).toContain("elsif ix.not_truncated is not true then")
  expect(code).toContain("v_codes := v_codes || coalesce(ix.codes, '{}');")
  expect(code).not.toMatch(/regexp_matches|output\s*->>\s*'text'/)
  expect(code).not.toMatch(/cron\.schedule|automation_catalogue/)
})

test('two registered classes; one writer of the course-level absence row; the course stays active', () => {
  expect(code).toContain("('not_offered_pending', 'Not offered, awaiting Layer 4',")
  expect(code).toContain("('not_offered_year', 'Not offered for the reporting year (international)',")
  expect(code).toContain("v_class := case i.status when 'open' then 'not_offered_pending' when 'accepted' then 'not_offered_year' end;")
  expect(code).toContain("values (i.course_id, 'offering', v_class, i.copy_ids[1], null, null, null,")
  expect(code).toContain("update pipeline.course_field_absence set resolved_at = now()")
  expect(code).toContain('revoke all on function security.course_offering_absence_sync_v1(bigint) from public, anon, authenticated, service_role;')
  expect(code.match(/perform security\.course_offering_absence_sync_v1\(/g)?.length).toBe(4)
  expect(code).not.toContain('course_offering_hold_v1(')
  expect(code).not.toMatch(/lifecycle_status\s*=\s*'suspended'/)
})

test('coverage reads the absence class, not the item table', () => {
  expect(code).toContain("left join lateral (select k.coverage_state state from pipeline.course_field_absence x join pipeline.field_absence_classes k on k.code = x.absence_class")
  expect(code).toContain("if position('pipeline.course_offering_items' in d) > 0 or position('x.field = ''offering'' and x.resolved_at is null' in d) = 0 then")
})

test('housekeeping, no catalogue value, nothing dropped or deleted, and the rolled-back test covers every case', () => {
  expect(MIG).toMatch(/^-- Replaces: .+/m)
  expect(MIG).toMatch(/^-- Retires: .+/m)
  expect(code).not.toMatch(/https?:\/\//)
  expect(code).not.toMatch(/\.edu\.au|\.ac\.nz/)
  expect(code).not.toMatch(/\b[0-9]{6}[0-9A-Z]\b/)
  expect(code).not.toMatch(/\b20[2-3][0-9]\b/)
  expect(code).not.toMatch(/\bdelete\s+from\b|\bdrop\s+(table|function|view|column|constraint|index)\b|\btruncate\b/i)
  expect(code).not.toMatch(/\bcreate\s+(temp|temporary)\b/i)
  expect(DBT).toContain("raise exception 'CF-DBTEST-PASSED s2179_offering_absence")
  expect(DBT).not.toMatch(/\bcreate\s+(temp|temporary)\b/i)
  for (const c of ["'p proof on live rows: '", "'c a complete reading opens one item per absent course", "'e a course with a value of the year missing from the set",
    "'h coverage shows not_offered_year (accepted) and not_offered_pending (open)", "'j each item keeps one absence row of a registered class",
    "'k an index row whose digest differs from the stored copy marks the reading incomplete'"]) expect(DBT).toContain(c)
})
