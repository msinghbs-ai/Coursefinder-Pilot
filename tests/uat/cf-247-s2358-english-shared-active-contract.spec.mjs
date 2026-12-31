// Guards: CF-247 s2358 English-SharedPageActiveOnly (COORD-S1 release 638): only active courses count when the English proofs ask whether a page is shared; the identity check behind it stays.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const MIG = fs.readFileSync('supabase/migrations/' + fs.readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2358_english_shared_active.sql')), 'utf8')

test('one condition changes, found once, checked before and after', () => {
  const edits = [...MIG.slice(MIG.indexOf('do $edit$'), MIG.indexOf('end $edit$')).matchAll(/\('(security\.[^']+)', \$x\$([\s\S]*?)\$x\$,\s*\$x\$([\s\S]*?)\$x\$\)/g)]
  expect(edits.length).toBe(1)
  expect(edits[0][3].replace(/^ +-- .*\n/, '').replace(" join catalogue.courses sc on sc.id = s.course_id and sc.lifecycle_status = 'active'", '')).toBe(edits[0][2])
  expect(MIG).toContain('is not found exactly once')
  expect((MIG.match(/is distinct from '[0-9a-f]{32}'/g) || []).length).toBe(2)
})

test('no binding and no course status is written', () => {
  expect(MIG.replace(/--.*$/gm, '')).not.toMatch(/\b(update|insert into|delete from)\b/i)
})
