// Guards: CF-247 s2398 Retire-NamedUniversityParts (engine test 5): the scholarship limit holds for all universities alike, two unused reads are gone, five functions that name a university are marked and none is dropped
import { test, expect } from '@playwright/test'
import { readFileSync } from 'node:fs'

const raw = readFileSync('supabase/migrations/20261217231115_cf247_s2398_retire_named_university_parts.sql', 'utf8')
const sql = raw.replace(/^\s*--.*$/gm, '')

test('both definitions are checked before and after, and each cut is found once', () => {
  for (const m of ['7c74b911a6b30e148e28bebc1ea29765', '1b9bbe30b3570d321b036a75c868683a', 'f766cc78184384b3707067c54fdfbd80']) expect(sql).toContain(m)
  expect(sql.match(/not found exactly once|are not found exactly once/g)).toHaveLength(2)
})

test('no id of an institution is written, nothing is dropped, and five functions are marked as retiring', () => {
  expect(raw).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/)
  expect(sql).not.toMatch(/\b(drop|truncate|delete from|cron\.)\b/i)
  expect(sql.match(/CF-247 s2398: /g)).toHaveLength(5)
  expect(sql).toContain("'hygiene.retire_after_days'")
})

test('no screen asks for the two reads', () => {
  for (const f of ['src/ui-v1/Layer23OperationsView.jsx', 'src/mature-main.jsx']) expect(readFileSync(f, 'utf8')).not.toMatch(/layer2_ops_(overview|run_detail)/)
})
