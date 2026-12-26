// Guards: RULE 0 §5 and §7; UNTETHER-01 (phase 7 literal guard; V743-UNTETHER-PROGRAMME.md section 5 phase 7; COORD-S1 release 148 item 1).
// No provider UUID, university name or host, course code, country branch or catalogue literal in engine code (supabase/functions) or
// migrations; configuration fixtures and tests are not engine code. Report mode until the cutover (scripts/untether/guard-mode.json); in
// enforce mode any literal fails (migrations only after literals_migrations_after, so applied migrations are not re-judged). Literal values are
// never printed, only kinds, counts and file names.
import { test, expect } from '@playwright/test'
import { literalFindings, guardMode } from '../../scripts/untether-guards.mjs'
import { literalsAgainst, readBaseline } from '../../scripts/untether-guards.mjs'
import { literalCounts } from '../../scripts/untether-inventory.mjs'

const mode = guardMode()

test('the guard uses the inventory\'s literal kinds and never returns a value', () => {
  const c = literalCounts(`const u = '00000000-0000-0000-0000-000000000000'; if (country === 'AU') {}; const x = "123456A"`)
  expect(Object.keys(c).sort()).toEqual(['country_branch', 'course_code', 'uuid'])
  const f = literalFindings()
  const text = JSON.stringify(f)
  expect(text).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i)
  expect(Object.keys(f.areas)).toEqual(['edge_functions', 'migrations'])
  for (const a of Object.values(f.areas)) for (const x of a.files) {
    expect(x.file).toMatch(/^supabase\/(functions|migrations)\//)
    expect(x.file).not.toMatch(/(^|\/)tests?\//)
  }
})

test('engine code and migrations: literals found (report now, fail after the cutover)', () => {
  const f = literalFindings({ migrationsAfter: mode.literals === 'enforce' ? mode.literals_migrations_after : null })
  const line = Object.entries(f.areas).map(([k, a]) => `${k} ${a.total} in ${a.files_with_literals}/${a.files_scanned} files`).join('; ')
  test.info().annotations.push({ type: 'untether-literals', description: `${mode.literals}: ${f.total} literals (${line})` })
  console.log(`Literal guard (${mode.literals}): ${f.total} literals (${line})`)
  if (mode.literals === 'enforce') { expect(mode.literals_migrations_after).toMatch(/^\d{14}$/); expect(f.total).toBe(0) }
  // release 243 §4: at the cutover, a file with more literals than the recorded baseline, or a new file with any, fails
  else if (mode.literals === 'baseline') expect(literalsAgainst(f, readBaseline()).failures).toEqual([])
  else expect(mode.literals).toBe('report')
})
