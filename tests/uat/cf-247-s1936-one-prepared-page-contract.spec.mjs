// Guards: Engine-OnePreparedPage (plan item E3, the 09:22 approval's extra b): fields_v1 returns the page prepared exactly as page_text_v1 prepares it, the D74 proof uses that same text, and the database records it once as the copy's page_text_v1 text so qualification and proof check quotes against the text of the same read; the fields reading itself is unchanged
// CF-247 s1936. cloudflare/reader-burst/container/server.ts, cloudflare/reader-burst/src/index.ts, supabase/migrations/20261216210000_cf247_s1936_one_prepared_page.sql
import { test, expect } from '@playwright/test'
import fs from 'node:fs'

const c = fs.readFileSync('cloudflare/reader-burst/container/server.ts', 'utf8')
const w = fs.readFileSync('cloudflare/reader-burst/src/index.ts', 'utf8')
const s = fs.readFileSync('supabase/migrations/20261216210000_cf247_s1936_one_prepared_page.sql', 'utf8')

test('the container prepares the page once, proves on it, and returns it with the unchanged reading', () => {
  expect(c).toContain('const prepared = j.prepared === true || (j.proof && typeof j.proof === "object") ? readPageText(page, j.url || null, j.page_text || {}) : null')
  expect(c).toContain('d74Proof(fields, prepared.text, j.url || null, j.proof)')
  // s2233: the prepared page carries the page_source note when a labelled noscript key is in use (nothing else changes)
  expect(c).toContain('...(j.prepared === true && prepared && !isPdf ? { prepared_page: { ...prepared, ...pageSourceNote(ps) } } : {})')
  expect(c).toContain('const fields = { ...readFields(text, j.mapping || {}, year, j.url || null, page) }')
})

test('the gateway asks every fields_v1 item for its prepared page with the page_text_v1 options', () => {
  expect(w).toContain('...(m.route === "fields_v1" ? { prepared: true, page_text: m.settings?.proof_page_text || {} } : {}),')
})

test('the database records it once as page_text_v1 and keeps only its hash on the reading; no D74 function', () => {
  expect(s).toContain("new.output := (new.output - 'prepared_page') || jsonb_build_object('prepared_page_sha256'")
  expect(s).toContain("'prepared:' || new.reader_version")
  expect(s).toContain('and t.evidence_sha256 is not distinct from new.evidence_sha256')
  expect(s).toContain("create or replace trigger reader_prepared_page before insert or update of output on pipeline.reader_job_results")
  expect(s).not.toMatch(/function\s+security\.d74_/i)
  expect(s).toMatch(/^-- Replaces: /m)
  expect(s).toMatch(/^-- Retires: /m)
  expect(s).not.toMatch(/\b(delete\s+from|drop\s+(table|column|function|trigger|index)|truncate\s)/i)
})
