// Guards: CF-247 s2353 PageCodes-LabelByPrintedText (COORD-S1 release 621): a course is called absent from its university's index only when neither of the container's two readings of a page has its code
import { test, expect } from '@playwright/test'
import { readFileSync, readdirSync } from 'node:fs'

const sql = readFileSync(`supabase/migrations/${readdirSync('supabase/migrations').find((f) => f.endsWith('_cf247_s2353_offering_field_codes.sql'))}`, 'utf8')
const code = sql.replace(/^\s*--.*$/gm, '')

test('the codes are the container\'s, of the same stored bytes; no page text is parsed in the database', () => {
  for (const w of ["r1.route = 'fields_v1' and r1.status = 'ok' and r1.evidence_sha256 = e.content_hash", "r1.output->'cricos_codes'", "r1.output->'cricos_label_list'", "r1.output->>'cricos'"]) expect(code).toContain(w)
  expect(code).not.toMatch(/regexp_matches|output\s*->>\s*'text'/)
})

test('both readings count, and a code is only ever added', () => {
  expect(code).toContain("v_codes := v_codes || coalesce(ix.codes, '{}') || cp.field_codes;")
})

test('a page without a field reading holds the reading and is named', () => {
  expect(code).toContain('elsif cp.field_codes is null then')
  expect(code).toContain('has no field reading (fields_v1) of these bytes')
  expect(code).toContain("'copies_without_field_reading', to_jsonb(v_no_fields)")
})

test('an address is read in its newest copy and in the copy a course is bound to there, no other', () => {
  expect(code).toContain('v_copy_ids := v_copy_ids || array(')
  expect(code).toContain("where b.status = 'bound' and not (e.id = any (v_copy_ids))")
  expect(code).toContain("e.id = b.evidence_id and e.valid_to is null")
})

test('one function, edited in place and checked before and after; nothing is dropped, granted, scheduled or written', () => {
  expect(code).toContain('is not found exactly once in the live definition')
  expect(sql.match(/raise exception 's2353 (pre-flight|read-back)/g)?.length).toBe(3)
  expect(code).not.toMatch(/\b(drop|truncate|delete from|insert into|update |grant|create temp|cron\.schedule|reader_rule_set_v1)\b/i)
})

test('where the text reading misses a code on the line under its label, the field reading has it', async () => {
  const { pathToFileURL } = await import('node:url')
  const load = (f) => import(pathToFileURL(`supabase/functions/coverage-sweep/${f}`).href)
  const pm = await load('page-meta.ts'), od = await load('ondemand.ts')
  const raw = `<html><body><h1>A course</h1><div class="${'x'.repeat(60)}"><span>CRICOS code</span></div><div class="${'y'.repeat(60)}"><span>0123456</span></div></body></html>`
  expect(pm.readPageMeta(raw, 'https://example.invalid/a').codes).toEqual([])
  expect(od.readCricosCodes(raw, od.prepareText(raw), {})).toEqual(['0123456'])
})
