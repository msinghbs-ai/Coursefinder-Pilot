// Guards: CF-247 s2320 Evidence-SourceUrlIndex (COORD-S1 release 517 section 3): one index on the stored copies' address and nothing else; it never waits long for the table, and it is not
// taken away or doubled by a later migration. Database half: supabase/tests/s2320_evidence_source_url_index.sql.
import { test, expect } from '@playwright/test'
import fs from 'node:fs'
const DIR = 'supabase/migrations', FILE = fs.readdirSync(DIR).find((f) => f.includes('_s2320_')), M = fs.readFileSync(`${DIR}/${FILE}`, 'utf8'), code = M.replace(/^\s*--.*$/gm, '')
const outside = code.replace(/\$(pre|post)\$[\s\S]*?\$\1\$/g, '').replace(/^comment on [^;]*;/gm, '').replace(/--.*$/gm, ''), NAME = 'evidence_artifacts_by_source_url_idx'

test('one index is made, on the address alone; no other object, value or access changes', () => {
  expect(outside.match(/create\s+(?:unique\s+)?index[^;]*;/gi)).toEqual([`create index ${NAME} on pipeline.evidence_artifacts using btree (source_url);`])
  expect(outside).not.toMatch(/\b(function|table|insert|update|delete|drop|alter|grant|revoke|cron)\b/i)
})
test('it gives up rather than keep writers waiting, and says what it checked', () => {
  expect(M).toMatch(/set local lock_timeout = '3s';/); expect(M).toMatch(/set local statement_timeout = '30s';/)
  expect(outside).not.toMatch(/concurrently|if not exists/i)  // inside the deploy's transaction; a second run stops at the pre-flight
  expect(M).toContain('s2320 pre-flight: the index already exists'); expect(M).toContain('s2320 read-back: the index is not as written')
})
test('no later migration drops it or adds a second one that begins with the address', () => {
  for (const f of fs.readdirSync(DIR).filter((x) => x.endsWith('.sql') && x > FILE)) {
    const t = fs.readFileSync(`${DIR}/${f}`, 'utf8').replace(/^\s*--.*$/gm, '')
    expect(t, f).not.toMatch(new RegExp(`drop\\s+index[^;]*${NAME}`, 'i')); expect(t, f).not.toMatch(/create\s+(?:unique\s+)?index[^;]*evidence_artifacts[^;(]*\(\s*source_url\s*\)\s*;/i)
  }
})
