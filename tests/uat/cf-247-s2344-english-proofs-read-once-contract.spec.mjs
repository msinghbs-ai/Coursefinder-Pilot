// Guards: CF-247 s2344 EnglishProofs-ReadPageOnce (COORD-S1 release 586 section 3): one word in each of the two English checks, nothing else; old and new are compared row for row in the database test
import { test, expect } from '@playwright/test'
import { readFileSync, readdirSync } from 'node:fs'

const sql = readFileSync(`supabase/migrations/${readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2344_english_proofs_read_once.sql'))}`, 'utf8')
const edits = [...sql.matchAll(/\('(security\.[a-z0-9_]+)\([^']*\)', \$x\$([\s\S]*?)\$x\$, \$x\$([\s\S]*?)\$x\$\)/g)]

test('each check changes by the word materialized and a comment, and by nothing else', () => {
  expect(edits.map((e) => e[1])).toEqual(['security.d74_english_proofs_v2', 'security.d74_english_test_proofs_v1'])
  for (const e of edits) expect(e[3].replace(/ {2}-- CF-247 s2344[^\n]*/, '').replace('materialized ', '')).toBe(e[2])
})

test('the definitions are checked before and after, and the test compares every row of old and new', () => {
  expect(sql.match(/'[0-9a-f]{32}'/g)?.length).toBe(4)
  const t = readFileSync('supabase/tests/s2344_english_proofs_read_once.sql', 'utf8')
  expect(t.match(/create or replace function security\.t2344_old_/gi)?.length).toBe(2)
  expect(t).toContain('if o is distinct from n then raise exception')
})
